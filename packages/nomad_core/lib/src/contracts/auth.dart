import 'package:flutter/foundation.dart';

/// What an account may do. Stored with the account; carried in the session so
/// modules can gate features (e.g. Feedback's quality management for staff).
enum UserRole {
  /// Everyone who signs up.
  traveller('Traveller'),

  /// Handles complaints and reviews (Feedback & Support).
  staff('Staff'),

  /// Manages the accounts on this phone. The first account created here.
  admin('Admin');

  const UserRole(this.label);
  final String label;

  static UserRole parse(Object? name) => values.where((r) => r.name == name).firstOrNull ?? traveller;
}

/// Who is using the app. Contract addition: the handoff has no accounts.
///
/// [userId] is the key every module stores personal records under (Care's
/// medical card, Feedback's reviews…). It never changes for an account.
@immutable
class NomadSession {
  const NomadSession({
    required this.userId,
    required this.displayName,
    this.email,
    this.offline = false,
    this.role = UserRole.traveller,
  });

  final String userId;
  final String displayName;
  final String? email;

  /// "Continue offline": no account; everything stays on this phone.
  final bool offline;

  final UserRole role;

  bool get isStaff => role == UserRole.staff || role == UserRole.admin;
  bool get isAdmin => role == UserRole.admin;

  Map<String, Object?> toJson() => {
    'id': userId,
    'name': displayName,
    'email': email,
    'offline': offline,
    'role': role.name,
  };

  static NomadSession fromJson(Map<String, Object?> j) => NomadSession(
    userId: j['id']! as String,
    displayName: j['name']! as String,
    email: j['email'] as String?,
    offline: j['offline'] == true,
    role: UserRole.parse(j['role']),
  );

  @override
  bool operator ==(Object other) =>
      other is NomadSession &&
      other.userId == userId &&
      other.displayName == displayName &&
      other.email == email &&
      other.offline == offline &&
      other.role == role;

  @override
  int get hashCode => Object.hash(userId, displayName, email, offline, role);
}

enum AuthError {
  invalidEmail,
  invalidCredentials,
  emailInUse,
  weakPassword,

  /// Too many wrong passwords or recovery codes in a row; try again later.
  tooManyAttempts,

  /// An admin turned this account off.
  accountDisabled,
  network,
  unknown,
}

sealed class AuthResult {
  const AuthResult();
}

class AuthSuccess extends AuthResult {
  const AuthSuccess(this.session, {this.recoveryCode});

  final NomadSession? session;

  /// Set after sign-up and after a reset: the one-time code that resets the
  /// password without a server. Shown once; only its hash is stored.
  final String? recoveryCode;
}

class AuthFailure extends AuthResult {
  const AuthFailure(this.error, [this.message]);

  final AuthError error;

  /// Optional detail; the UI has its own copy per [error].
  final String? message;
}

/// Sign-in for whoever owns accounts (the user module). The shell owns the
/// screens; this is the seam. Implementations must keep the session on the
/// phone so the app opens offline, and must never block the SOS key: emergency
/// is reachable before sign-in.
abstract interface class AuthGateway {
  /// Null = signed out (the shell shows the welcome / sign-in flow).
  ValueListenable<NomadSession?> get session;

  Future<AuthResult> signIn({required String email, required String password});

  /// Creates the account and returns its recovery code. Does **not** sign in:
  /// the shell shows the code first, then calls [signIn].
  Future<AuthResult> signUp({required String name, required String email, required String password});

  /// No email server: a forgotten password is reset with the recovery code
  /// shown at sign-up. Succeeds with a fresh recovery code (the old one is used up).
  Future<AuthResult> resetPassword({required String email, required String recoveryCode, required String newPassword});

  /// Use NOMAD without an account. Data stays on this phone.
  Future<AuthResult> continueOffline();

  Future<void> signOut();
}

/// Optional for gateways that can delete accounts. The shell listens and asks
/// every module to erase that user's records ([NomadModule.eraseUserData]).
abstract interface class AccountEvents {
  /// The id of each account deleted on this phone.
  Stream<String> get deletedAccounts;
}
