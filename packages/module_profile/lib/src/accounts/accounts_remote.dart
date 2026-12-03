import 'package:flutter/foundation.dart';

/// An account as the NOMAD sync server knows it.
@immutable
class RemoteAccount {
  const RemoteAccount({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
    this.phone,
    this.homeCity,
  });

  final String id;
  final String email;
  final String displayName;

  /// `traveller`, `staff` or `admin`.
  final String role;
  final String? phone;
  final String? homeCity;
}

/// A signed-in account on the server, with the token the phone syncs with.
@immutable
class RemoteSession {
  const RemoteSession({required this.account, required this.token, this.recoveryCode});
  final RemoteAccount account;
  final String token;

  /// Only after sign-up: shown once.
  final String? recoveryCode;
}

/// The server refused (wrong password, email taken…). [code] is the server's
/// error code: `invalid_credentials`, `email_in_use`, `too_many_attempts`,
/// `account_disabled`, `weak_password`, `invalid_email`, `id_in_use`.
class RemoteAuthException implements Exception {
  const RemoteAuthException(this.code, [this.message = '']);
  final String code;
  final String message;
  @override
  String toString() => message.isEmpty ? code : message;
}

/// No connection, or the server is down: the phone carries on offline.
class RemoteUnavailable implements Exception {
  const RemoteUnavailable();
}

/// The accounts part of the NOMAD sync server (HTTP in the app).
abstract interface class AccountsRemote {
  /// [id]: keep this phone's account id, so its records stay linked.
  Future<RemoteSession> signUp({String? id, required String name, required String email, required String password});

  Future<RemoteSession> signIn({required String email, required String password});

  /// Returns the new recovery code.
  Future<String> resetPassword({required String email, required String recoveryCode, required String newPassword});

  Future<RemoteAccount> updateProfile(String token, {required String name, String? phone, String? homeCity});

  Future<void> changePassword(String token, {required String current, required String next});

  /// Returns the new recovery code.
  Future<String> renewRecoveryCode(String token, {required String password});

  Future<void> deleteAccount(String token, {required String password});
}
