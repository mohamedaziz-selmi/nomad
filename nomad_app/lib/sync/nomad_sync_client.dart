import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';

/// The NOMAD sync server (Render + MongoDB): accounts, and the text rows of
/// groups and events. Built from `NOMAD_SYNC_URL`; no URL, no sync.
///
/// Render's free plan sleeps after 15 minutes without traffic and takes up to
/// a minute to wake, so requests wait long enough for that.
class NomadSyncClient implements AccountsRemote {
  NomadSyncClient(this.base, {http.Client? client}) : _client = client ?? http.Client();

  final Uri base;
  final http.Client _client;
  static const _timeout = Duration(seconds: 70);

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
    String? token,
  }) async {
    final request = http.Request(method, base.resolve(path).replace(queryParameters: query))
      ..headers['content-type'] = 'application/json'
      ..headers['accept'] = 'application/json';
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (body != null) request.body = jsonEncode(body);
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(_timeout));
    } on TimeoutException {
      throw const RemoteUnavailable();
    } on SocketException {
      throw const RemoteUnavailable();
    } on http.ClientException {
      throw const RemoteUnavailable();
    }
    if (response.statusCode >= 500 || response.statusCode == 0) throw const RemoteUnavailable();
    Map<String, Object?> json;
    try {
      json = (jsonDecode(utf8.decode(response.bodyBytes)) as Map).cast<String, Object?>();
    } catch (_) {
      throw const RemoteUnavailable();
    }
    if (response.statusCode >= 400) {
      throw RemoteAuthException('${json['error'] ?? 'refused'}', '${json['message'] ?? ''}');
    }
    return json;
  }

  static RemoteAccount _account(Object? raw) {
    final u = (raw! as Map).cast<String, Object?>();
    return RemoteAccount(
      id: u['id']! as String,
      email: u['email']! as String,
      displayName: u['displayName'] as String? ?? 'Traveller',
      role: u['role'] as String? ?? 'traveller',
      phone: u['phone'] as String?,
      homeCity: u['homeCity'] as String?,
    );
  }

  static RemoteSession _session(Map<String, Object?> json) => RemoteSession(
    account: _account(json['user']),
    token: json['token']! as String,
    recoveryCode: json['recoveryCode'] as String?,
  );

  @override
  Future<RemoteSession> signUp({
    String? id,
    required String name,
    required String email,
    required String password,
  }) async => _session(
    await _send('POST', 'auth/signup', body: {'id': ?id, 'name': name, 'email': email, 'password': password}),
  );

  @override
  Future<RemoteSession> signIn({required String email, required String password}) async =>
      _session(await _send('POST', 'auth/signin', body: {'email': email, 'password': password}));

  @override
  Future<String> resetPassword({
    required String email,
    required String recoveryCode,
    required String newPassword,
  }) async =>
      (await _send(
            'POST',
            'auth/reset',
            body: {'email': email, 'recoveryCode': recoveryCode, 'newPassword': newPassword},
          ))['recoveryCode']!
          as String;

  @override
  Future<RemoteAccount> updateProfile(String token, {required String name, String? phone, String? homeCity}) async =>
      _account(
        (await _send('PATCH', 'me', token: token, body: {'name': name, 'phone': phone, 'homeCity': homeCity}))['user'],
      );

  @override
  Future<void> changePassword(String token, {required String current, required String next}) =>
      _send('POST', 'me/password', token: token, body: {'currentPassword': current, 'newPassword': next});

  @override
  Future<String> renewRecoveryCode(String token, {required String password}) async =>
      (await _send('POST', 'me/recovery', token: token, body: {'password': password}))['recoveryCode']! as String;

  @override
  Future<void> deleteAccount(String token, {required String password}) =>
      _send('DELETE', 'me', token: token, body: {'password': password});

  /// Joins a group with the code from its QR code; returns the group's id.
  Future<String> joinGroup(String token, {required String code, required String displayName}) async =>
      (await _send('POST', 'groups/join', token: token, body: {'token': code, 'displayName': displayName}))['groupId']!
          as String;

  /// This phone's push address (Firebase Cloud Messaging), for chat alerts while the app is closed.
  Future<void> registerDevice(String token, String pushToken) =>
      _send('POST', 'me/device', token: token, body: {'token': pushToken});

  Future<void> unregisterDevice(String token, String pushToken) =>
      _send('DELETE', 'me/device', token: token, body: {'token': pushToken});

  /// Row sync for the account whose token [token] returns.
  SyncTransport transport(String? Function() token) => _Transport(this, token);
}

class _Transport implements SyncTransport {
  _Transport(this._server, this._token);
  final NomadSyncClient _server;
  final String? Function() _token;

  Future<Map<String, Object?>> _call(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
  }) async {
    final token = _token();
    if (token == null) throw const SyncSignInNeeded();
    try {
      return await _server._send(method, path, body: body, query: query, token: token);
    } on RemoteUnavailable {
      throw const SyncUnavailable();
    } on RemoteAuthException catch (e) {
      if (e.code == 'invalid_token' || e.code == 'missing_token' || e.code == 'account_disabled') {
        throw const SyncSignInNeeded();
      }
      rethrow;
    }
  }

  static SyncRow _row(Object? raw) {
    final r = (raw! as Map).cast<String, Object?>();
    return SyncRow(
      table: r['table']! as String,
      id: r['id']! as String,
      row: (r['row'] as Map?)?.cast<String, Object?>(),
      deleted: r['deleted'] == true,
    );
  }

  @override
  Future<SyncPull> pull({required int since, required List<String> known}) async {
    final json = await _call('GET', 'sync', query: {'since': '$since', 'known': known.join(',')});
    return SyncPull(
      seq: (json['seq'] as num?)?.toInt() ?? since,
      more: json['more'] == true,
      groups: [for (final g in json['groups'] as List? ?? const []) '$g'],
      rows: [for (final r in json['rows'] as List? ?? const []) _row(r)],
    );
  }

  @override
  Future<List<SyncPushResult>> push(List<SyncChange> changes) async {
    final json = await _call(
      'POST',
      'sync',
      body: {
        'changes': [for (final c in changes) c.toJson()],
      },
    );
    return [
      for (final raw in json['results'] as List? ?? const [])
        () {
          final r = (raw as Map).cast<String, Object?>();
          final current = (r['current'] as Map?)?.cast<String, Object?>();
          return SyncPushResult(
            table: r['table']! as String,
            id: r['id']! as String,
            ok: r['ok'] == true,
            message: r['message'] as String?,
            code: r['error'] as String?,
            current: current == null
                ? null
                : SyncRow(
                    table: r['table']! as String,
                    id: r['id']! as String,
                    row: (current['row'] as Map?)?.cast<String, Object?>(),
                    deleted: current['deleted'] == true,
                  ),
          );
        }(),
    ];
  }
}
