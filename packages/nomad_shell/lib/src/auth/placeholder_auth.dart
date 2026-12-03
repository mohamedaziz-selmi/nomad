import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

/// Stand-in [AuthGateway] for shell tests and module-less builds. The real
/// accounts (SQLite, hashed passwords, roles) live in the user module
/// (`module_profile`'s `LocalAccounts`).
///
/// No checks: sign-in accepts any well-formed email with a non-empty password.
/// Nothing but the session (id, name, email) is stored — never a password.
///
/// QA hooks for the error states: password `wrong-password` → invalid
/// credentials; email `taken@nomad.test` → email in use; email
/// `offline@nomad.test` → no connection; recovery code `WRONG` → invalid.
class PlaceholderAuthGateway implements AuthGateway {
  PlaceholderAuthGateway(this._kv, {this.latency = const Duration(milliseconds: 700)})
    : _session = ValueNotifier(_load(_kv));

  static const _key = 'core.auth.session';

  /// What sign-up and reset hand back (there's nothing to recover).
  static const recoveryCode = 'TEST-CODE-0000';

  final KeyValueStore _kv;
  final Duration latency;
  final ValueNotifier<NomadSession?> _session;

  /// Names given at sign-up in this run, so the following sign-in keeps them.
  final Map<String, String> _names = {};

  static NomadSession? _load(KeyValueStore kv) {
    final raw = kv.read(_key);
    if (raw == null) return null;
    try {
      return NomadSession.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
    } catch (_) {
      return null;
    }
  }

  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  @override
  ValueListenable<NomadSession?> get session => _session;

  Future<AuthResult> _start(NomadSession s) async {
    _session.value = s;
    persist(_kv.write(_key, jsonEncode(s.toJson())));
    return AuthSuccess(s);
  }

  static String _nameFrom(String email) {
    final local = email.split('@').first.split(RegExp(r'[._-]')).first;
    return local.isEmpty ? 'Traveller' : local[0].toUpperCase() + local.substring(1);
  }

  @override
  Future<AuthResult> signIn({required String email, required String password}) async {
    await Future<void>.delayed(latency);
    final e = email.trim().toLowerCase();
    if (!_email.hasMatch(e)) return const AuthFailure(AuthError.invalidEmail);
    if (e == 'offline@nomad.test') return const AuthFailure(AuthError.network);
    if (password.isEmpty || password == 'wrong-password') return const AuthFailure(AuthError.invalidCredentials);
    return _start(NomadSession(userId: 'local:$e', displayName: _names[e] ?? _nameFrom(e), email: e));
  }

  @override
  Future<AuthResult> signUp({required String name, required String email, required String password}) async {
    await Future<void>.delayed(latency);
    final e = email.trim().toLowerCase();
    if (!_email.hasMatch(e)) return const AuthFailure(AuthError.invalidEmail);
    if (e == 'taken@nomad.test') return const AuthFailure(AuthError.emailInUse);
    if (e == 'offline@nomad.test') return const AuthFailure(AuthError.network);
    if (password.length < 8) return const AuthFailure(AuthError.weakPassword);
    if (name.trim().isNotEmpty) _names[e] = name.trim();
    return const AuthSuccess(null, recoveryCode: recoveryCode);
  }

  @override
  Future<AuthResult> resetPassword({
    required String email,
    required String recoveryCode,
    required String newPassword,
  }) async {
    await Future<void>.delayed(latency);
    final e = email.trim().toLowerCase();
    if (!_email.hasMatch(e)) return const AuthFailure(AuthError.invalidEmail);
    if (e == 'offline@nomad.test') return const AuthFailure(AuthError.network);
    if (recoveryCode.trim().toUpperCase() == 'WRONG') return const AuthFailure(AuthError.invalidCredentials);
    if (newPassword.length < 8) return const AuthFailure(AuthError.weakPassword);
    return const AuthSuccess(null, recoveryCode: PlaceholderAuthGateway.recoveryCode);
  }

  @override
  Future<AuthResult> continueOffline() =>
      _start(const NomadSession(userId: 'offline', displayName: 'Traveller', offline: true));

  @override
  Future<void> signOut() async {
    _session.value = null;
    persist(_kv.write(_key, null));
  }
}
