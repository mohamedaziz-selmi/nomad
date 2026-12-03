import 'package:flutter/widgets.dart';
import 'package:nomad_core/nomad_core.dart';

/// An account on this phone, as the UI sees it. Secrets (password and
/// recovery-code hashes, lockout counters) never leave [LocalAccounts].
@immutable
class UserAccount {
  const UserAccount({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
    required this.createdAt,
    required this.updatedAt,
    this.phone,
    this.homeCity,
    this.disabled = false,
    this.lastSignInAt,
  });

  final String id;
  final String email;
  final String displayName;
  final String? phone;

  /// Where they usually live. A plan detail, never a location.
  final String? homeCity;
  final UserRole role;

  /// Turned off by an admin: can't sign in, data kept.
  final bool disabled;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? lastSignInAt;

  /// "AB" from "Amina Ben Salah"; one letter for one word.
  String get initials {
    final words = displayName.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    final first = words.first.characters.first;
    return (words.length == 1 ? first : first + words.last.characters.first).toUpperCase();
  }

  NomadSession toSession() => NomadSession(userId: id, displayName: displayName, email: email, role: role);

  UserAccount copyWith({
    String? displayName,
    String? Function()? phone,
    String? Function()? homeCity,
    UserRole? role,
    bool? disabled,
    DateTime? updatedAt,
    DateTime? lastSignInAt,
  }) => UserAccount(
    id: id,
    email: email,
    displayName: displayName ?? this.displayName,
    phone: phone == null ? this.phone : phone(),
    homeCity: homeCity == null ? this.homeCity : homeCity(),
    role: role ?? this.role,
    disabled: disabled ?? this.disabled,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    lastSignInAt: lastSignInAt ?? this.lastSignInAt,
  );
}

enum AccountEventType {
  created('Account created'),
  signedIn('Signed in'),
  signInFailed('Wrong password'),
  locked('Locked for a minute after repeated tries'),
  profileUpdated('Profile updated'),
  passwordChanged('Password changed'),
  passwordReset('Password reset with recovery code'),
  recoveryCodeRenewed('New recovery code'),
  temporaryPassword('Temporary password set by an admin'),
  roleChanged('Role changed'),
  disabled('Turned off by an admin'),
  enabled('Turned back on by an admin');

  const AccountEventType(this.label);
  final String label;

  static AccountEventType? parse(Object? name) => values.where((t) => t.name == name).firstOrNull;
}

/// One line of an account's history (admin → person → Activity).
@immutable
class AccountEvent {
  const AccountEvent({required this.userId, required this.type, required this.at, this.actorId, this.detail});

  final String userId;
  final AccountEventType type;
  final DateTime at;

  /// Who did it, when it wasn't the account itself (an admin).
  final String? actorId;
  final String? detail;
}

/// Why an account action was refused.
enum AccountProblem {
  wrongPassword('That password is not right.'),
  weakPassword('Use at least 8 characters.'),
  invalidName('Enter a name.'),
  invalidPhone('Enter a phone number like +216 55 000 418.'),
  tooManyAttempts('Too many tries in a row. Wait a minute, then try again.'),
  lastAdmin('This is the only admin. Make someone else an admin first.'),
  notAllowed('Only an admin can do that.'),
  notFound('That account no longer exists.'),
  offline('This needs a connection to the NOMAD server. Try again when you’re online.');

  const AccountProblem(this.message);

  /// Copy shown in the form.
  final String message;
}

/// Result of an account action: a [value] on success, or a [problem].
@immutable
class AccountOutcome<T> {
  const AccountOutcome.ok([this.value]) : problem = null;
  const AccountOutcome.fail(AccountProblem this.problem) : value = null;

  final T? value;
  final AccountProblem? problem;

  bool get ok => problem == null;
}
