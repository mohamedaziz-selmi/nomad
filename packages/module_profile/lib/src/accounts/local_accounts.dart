import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite/sqflite.dart';

import 'password_hasher.dart';
import 'accounts_remote.dart';
import 'user_account.dart';

/// The accounts on this phone, kept in the shared SQLite database
/// (`profile_users`, `profile_account_events`). It is the app's
/// [AuthGateway]: there is no server, so sign-in checks the password hash here.
///
/// - Passwords and recovery codes are stored only as salted PBKDF2 hashes.
/// - Five wrong tries in a row lock the account for a minute.
/// - The first account created on the phone is its admin; an admin can change
///   roles, turn accounts off and on, set a temporary password and delete
///   accounts, but the phone always keeps at least one active admin.
/// - Every record a module stores for a person is keyed by [UserAccount.id]
///   (the session's `userId`); deleting an account announces it on
///   [deletedAccounts] so each module erases its own rows.
///
/// All accounts are held in memory (a phone has a handful), so reads are
/// synchronous; writes go to SQLite first, then memory.
class LocalAccounts extends ChangeNotifier implements AuthGateway, AccountEvents {
  LocalAccounts._(
    this._db,
    this._kv,
    this._hasher,
    this._clock, {
    required this.maxAttempts,
    required this.lockFor,
    this.remote,
  });

  /// Opens the account tables in the app's database and restores the session.
  static Future<LocalAccounts> open(
    Database db,
    KeyValueStore kv, {
    PasswordHasher hasher = const PasswordHasher(),
    DateTime Function() clock = DateTime.now,
    int maxAttempts = 5,
    Duration lockFor = const Duration(minutes: 1),
    AccountsRemote? remote,
  }) async {
    await createTables(db);
    final store = LocalAccounts._(db, kv, hasher, clock, maxAttempts: maxAttempts, lockFor: lockFor, remote: remote);
    for (final row in await db.query(usersTable)) {
      store._load(row);
    }
    for (final row in await db.query(photosTable)) {
      store._photos[row['user_id']! as String] = row['bytes']! as Uint8List;
    }
    store._restoreSession();
    return store;
  }

  /// No database: for widget tests and previews.
  factory LocalAccounts.inMemory(
    KeyValueStore kv, {
    PasswordHasher hasher = const PasswordHasher.fast(),
    DateTime Function() clock = DateTime.now,
    int maxAttempts = 5,
    Duration lockFor = const Duration(minutes: 1),
    AccountsRemote? remote,
  }) =>
      LocalAccounts._(null, kv, hasher, clock, maxAttempts: maxAttempts, lockFor: lockFor, remote: remote)
        .._restoreSession();

  static const usersTable = 'profile_users';
  static const eventsTable = 'profile_account_events';
  static const photosTable = 'profile_photos';
  static const _sessionKey = 'core.auth.session';
  static const offlineId = 'offline';

  static Future<void> createTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $usersTable (
        id TEXT PRIMARY KEY,
        email TEXT NOT NULL UNIQUE COLLATE NOCASE,
        display_name TEXT NOT NULL,
        phone TEXT,
        home_city TEXT,
        role TEXT NOT NULL CHECK (role IN ('traveller', 'staff', 'admin')),
        disabled INTEGER NOT NULL DEFAULT 0 CHECK (disabled IN (0, 1)),
        password_hash TEXT NOT NULL,
        recovery_hash TEXT NOT NULL,
        failed_attempts INTEGER NOT NULL DEFAULT 0,
        locked_until INTEGER,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        last_sign_in_at INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $eventsTable (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        actor_id TEXT,
        type TEXT NOT NULL,
        detail TEXT,
        at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS ${eventsTable}_user ON $eventsTable(user_id, at)');
    // The person's own picture (a JPEG, at most a few hundred kB). Kept on
    // this phone only: it is never sent to the server.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $photosTable (
        user_id TEXT PRIMARY KEY,
        bytes BLOB NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  final Map<String, Uint8List> _photos = {};

  /// The picture this account chose, or null (their initials show).
  Uint8List? photoOf(String userId) => _photos[userId];

  /// Sets the account's picture; null removes it.
  Future<void> setPhoto(String userId, Uint8List? bytes) async {
    if (bytes == null) {
      await _db?.delete(photosTable, where: 'user_id = ?', whereArgs: [userId]);
      _photos.remove(userId);
    } else {
      await _db?.insert(photosTable, {
        'user_id': userId,
        'bytes': bytes,
        'updated_at': _clock().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      _photos[userId] = bytes;
    }
    notifyListeners();
  }

  final Database? _db;
  final KeyValueStore _kv;
  final PasswordHasher _hasher;
  final DateTime Function() _clock;

  /// Wrong passwords / codes in a row before the account locks for [lockFor].
  final int maxAttempts;
  final Duration lockFor;

  /// The NOMAD sync server. With it, accounts live online (one account on
  /// every phone, groups and events shared) and this phone keeps a copy so
  /// signing in works offline. Null: accounts stay on this phone only.
  final AccountsRemote? remote;

  static String _tokenKey(String id) => 'sync.token.$id';
  static String _onlineKey(String id) => 'sync.registered.$id';
  static String _newCodeKey(String id) => 'sync.newRecoveryCode.$id';

  /// The token this account syncs with; null until it signed in online.
  String? tokenFor(String userId) => _kv.read(_tokenKey(userId));

  /// True once the server knows this account.
  bool isOnline(String userId) => _kv.read(_onlineKey(userId)) == '1';

  /// The recovery code the server gave when this phone's account first went
  /// online (sign-in can't show it); Me shows it once.
  String? newRecoveryCode(String userId) => _kv.read(_newCodeKey(userId));

  void forgetNewRecoveryCode(String userId) => persist(_kv.write(_newCodeKey(userId), null));

  final Map<String, UserAccount> _accounts = {};
  final Map<String, _Secrets> _secrets = {};
  final List<AccountEvent> _memoryEvents = [];
  final ValueNotifier<NomadSession?> _session = ValueNotifier(null);
  final StreamController<String> _deleted = StreamController.broadcast();
  String? _dummyHash;

  static final emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final phonePattern = RegExp(r'^\+?[0-9][0-9 ().-]{5,19}$');
  static final _random = Random.secure();

  // Reads -------------------------------------------------------------------

  /// Everyone on this phone, oldest first.
  List<UserAccount> get all => _accounts.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  UserAccount? byId(String id) => _accounts[id];

  /// The signed-in account (null when signed out or offline).
  UserAccount? get current => _accounts[_session.value?.userId];

  int get activeAdmins => _accounts.values.where((a) => a.role == UserRole.admin && !a.disabled).length;

  bool isLocked(String id) {
    final until = _secrets[id]?.lockedUntil;
    return until != null && until.isAfter(_clock());
  }

  @override
  ValueListenable<NomadSession?> get session => _session;

  @override
  Stream<String> get deletedAccounts => _deleted.stream;

  // AuthGateway ---------------------------------------------------------------

  @override
  Future<AuthResult> signIn({required String email, required String password}) async {
    final e = _normalEmail(email);
    if (!emailPattern.hasMatch(e)) return const AuthFailure(AuthError.invalidEmail);
    if (remote case final server?) {
      try {
        final online = await server.signIn(email: e, password: password);
        final account = await _adopt(online, password);
        _log(account.id, AccountEventType.signedIn);
        _publish(account);
        return AuthSuccess(_session.value);
      } on RemoteAuthException catch (err) {
        switch (err.code) {
          case 'too_many_attempts':
            return const AuthFailure(AuthError.tooManyAttempts);
          case 'account_disabled':
            return const AuthFailure(AuthError.accountDisabled);
          case 'invalid_credentials':
            final local = _byEmail(e);
            // Known online: the server's answer stands (the password may have changed elsewhere).
            if (local == null || isOnline(local.id)) return const AuthFailure(AuthError.invalidCredentials);
          // Made on this phone before it went online: checked below, then registered.
        }
      } on RemoteUnavailable {
        // Offline: signed in on this phone; sync starts when the server is back.
      }
    }
    final account = _byEmail(e);
    if (account == null) {
      // Same work as a real check, so timing doesn't reveal which emails exist.
      await _hasher.verify(password, await _dummy());
      return const AuthFailure(AuthError.invalidCredentials);
    }
    if (isLocked(account.id)) return const AuthFailure(AuthError.tooManyAttempts);
    final secrets = _secrets[account.id]!;
    if (!await _hasher.verify(password, secrets.passwordHash)) {
      return await _failedAttempt(account)
          ? const AuthFailure(AuthError.tooManyAttempts)
          : const AuthFailure(AuthError.invalidCredentials);
    }
    // Checked after the password, so a wrong guess learns nothing about the account.
    if (account.disabled) return const AuthFailure(AuthError.accountDisabled);
    final now = _clock();
    final signedIn = account.copyWith(lastSignInAt: now);
    var next = secrets.copyWith(failedAttempts: 0, lockedUntil: () => null);
    if (_hasher.needsRehash(secrets.passwordHash)) next = next.copyWith(passwordHash: await _hasher.hash(password));
    await _save(signedIn, next);
    _log(account.id, AccountEventType.signedIn);
    _publish(signedIn);
    await _goOnline(signedIn, password);
    return AuthSuccess(_session.value);
  }

  /// A phone account the server doesn't know yet: registered with its own id,
  /// so everything already linked to it stays linked. Quiet when offline, or
  /// when the email is already used online by someone else (it then stays on
  /// this phone).
  Future<void> _goOnline(UserAccount account, String password) async {
    final server = remote;
    if (server == null || isOnline(account.id)) return;
    try {
      final online = await server.signUp(
        id: account.id,
        name: account.displayName,
        email: account.email,
        password: password,
      );
      await _kv.write(_tokenKey(account.id), online.token);
      await _kv.write(_onlineKey(account.id), '1');
      if (online.recoveryCode case final code?) {
        // The server's code is the one that works from now on: kept for Me to show once.
        await _save(
          account,
          _secrets[account.id]!.copyWith(recoveryHash: await _hasher.hash(RecoveryCodes.normalize(code))),
        );
        await _kv.write(_newCodeKey(account.id), code);
      }
    } on RemoteAuthException catch (err) {
      debugPrint('NOMAD accounts: stays on this phone (${err.code}).');
    } on RemoteUnavailable {
      // Tried again at the next sign-in.
    }
  }

  /// The server's account on this phone: created or updated, with the typed
  /// password for offline sign-in and the token for sync.
  Future<UserAccount> _adopt(RemoteSession online, String password) async {
    final a = online.account;
    final e = _normalEmail(a.email);
    final existing = _accounts[a.id];
    final sameEmail = _byEmail(e);
    if (existing == null && sameEmail != null) {
      // This email was made on this phone under another id: the online account wins.
      await _db?.delete(usersTable, where: 'id = ?', whereArgs: [sameEmail.id]);
      _accounts.remove(sameEmail.id);
      _secrets.remove(sameEmail.id);
    }
    final now = _clock();
    final localRole = existing?.role ?? (activeAdmins == 0 ? UserRole.admin : UserRole.traveller);
    final role = switch (a.role) {
      'admin' => UserRole.admin,
      'staff' when localRole != UserRole.admin => UserRole.staff,
      _ => localRole,
    };
    final account = UserAccount(
      id: a.id,
      email: e,
      displayName: a.displayName,
      phone: a.phone,
      homeCity: a.homeCity,
      role: role,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      lastSignInAt: now,
    );
    final old = _secrets[a.id];
    final passwordHash = old != null && await _hasher.verify(password, old.passwordHash)
        ? old.passwordHash
        : await _hasher.hash(password);
    final secrets = old == null
        ? _Secrets(
            passwordHash: passwordHash,
            // The real code is the server's; this one only fills the column.
            recoveryHash: await _hasher.hash(RecoveryCodes.normalize(online.recoveryCode ?? RecoveryCodes.generate())),
          )
        : old.copyWith(passwordHash: passwordHash, failedAttempts: 0, lockedUntil: () => null);
    await _save(account, secrets, insert: existing == null);
    await _kv.write(_tokenKey(a.id), online.token);
    await _kv.write(_onlineKey(a.id), '1');
    return account;
  }

  @override
  Future<AuthResult> signUp({required String name, required String email, required String password}) async {
    final e = _normalEmail(email);
    if (!emailPattern.hasMatch(e)) return const AuthFailure(AuthError.invalidEmail);
    if (password.length < 8) return const AuthFailure(AuthError.weakPassword);
    if (_byEmail(e) != null) return const AuthFailure(AuthError.emailInUse);
    if (remote case final server?) {
      try {
        final online = await server.signUp(id: _newId(), name: name.trim(), email: e, password: password);
        final account = await _adopt(online, password);
        _log(account.id, AccountEventType.created, detail: account.role.label);
        return AuthSuccess(null, recoveryCode: online.recoveryCode);
      } on RemoteAuthException catch (err) {
        return AuthFailure(switch (err.code) {
          'email_in_use' => AuthError.emailInUse,
          'weak_password' => AuthError.weakPassword,
          'invalid_email' => AuthError.invalidEmail,
          _ => AuthError.invalidCredentials,
        });
      } on RemoteUnavailable {
        // Offline: made on this phone, registered online at a later sign-in.
      }
    }
    final code = RecoveryCodes.generate();
    final [passwordHash, recoveryHash] = await Future.wait([
      _hasher.hash(password),
      _hasher.hash(RecoveryCodes.normalize(code)),
    ]);
    // Checked again: another sign-up may have finished while this one hashed.
    if (_byEmail(e) != null) return const AuthFailure(AuthError.emailInUse);
    final now = _clock();
    final n = name.trim();
    final account = UserAccount(
      id: _newId(),
      email: e,
      displayName: n.isEmpty ? _nameFrom(e) : _clip(n, 60),
      role: activeAdmins == 0 ? UserRole.admin : UserRole.traveller,
      createdAt: now,
      updatedAt: now,
    );
    try {
      await _save(account, _Secrets(passwordHash: passwordHash, recoveryHash: recoveryHash), insert: true);
    } on DatabaseException catch (err) {
      if (err.isUniqueConstraintError()) return const AuthFailure(AuthError.emailInUse);
      rethrow;
    }
    _log(account.id, AccountEventType.created, detail: account.role.label);
    return AuthSuccess(null, recoveryCode: code);
  }

  @override
  Future<AuthResult> resetPassword({
    required String email,
    required String recoveryCode,
    required String newPassword,
  }) async {
    final e = _normalEmail(email);
    if (!emailPattern.hasMatch(e)) return const AuthFailure(AuthError.invalidEmail);
    if (newPassword.length < 8) return const AuthFailure(AuthError.weakPassword);
    final known = _byEmail(e);
    if (remote case final server? when known == null || isOnline(known.id)) {
      try {
        final code = await server.resetPassword(email: e, recoveryCode: recoveryCode, newPassword: newPassword);
        if (known != null) {
          await _save(
            known.copyWith(updatedAt: _clock()),
            _Secrets(
              passwordHash: await _hasher.hash(newPassword),
              recoveryHash: await _hasher.hash(RecoveryCodes.normalize(code)),
            ),
          );
          _log(known.id, AccountEventType.passwordReset);
        }
        return AuthSuccess(null, recoveryCode: code);
      } on RemoteAuthException catch (err) {
        return AuthFailure(err.code == 'too_many_attempts' ? AuthError.tooManyAttempts : AuthError.invalidCredentials);
      } on RemoteUnavailable {
        if (known == null) return const AuthFailure(AuthError.invalidCredentials);
      }
    }
    final account = _byEmail(e);
    final typed = RecoveryCodes.normalize(recoveryCode);
    if (account == null) {
      await _hasher.verify(typed, await _dummy());
      return const AuthFailure(AuthError.invalidCredentials);
    }
    if (isLocked(account.id)) return const AuthFailure(AuthError.tooManyAttempts);
    final secrets = _secrets[account.id]!;
    if (!await _hasher.verify(typed, secrets.recoveryHash)) {
      return await _failedAttempt(account)
          ? const AuthFailure(AuthError.tooManyAttempts)
          : const AuthFailure(AuthError.invalidCredentials);
    }
    final code = RecoveryCodes.generate();
    final [passwordHash, recoveryHash] = await Future.wait([
      _hasher.hash(newPassword),
      _hasher.hash(RecoveryCodes.normalize(code)),
    ]);
    await _save(
      account.copyWith(updatedAt: _clock()),
      _Secrets(passwordHash: passwordHash, recoveryHash: recoveryHash),
    );
    _log(account.id, AccountEventType.passwordReset);
    return AuthSuccess(null, recoveryCode: code);
  }

  @override
  Future<AuthResult> continueOffline() async {
    const s = NomadSession(userId: offlineId, displayName: 'Traveller', offline: true);
    _session.value = s;
    persist(_kv.write(_sessionKey, jsonEncode(s.toJson())));
    notifyListeners();
    return const AuthSuccess(s);
  }

  @override
  Future<void> signOut() async {
    _session.value = null;
    persist(_kv.write(_sessionKey, null));
    notifyListeners();
  }

  // Me ------------------------------------------------------------------------

  Future<AccountOutcome<void>> updateProfile({required String name, String? phone, String? homeCity}) async {
    final me = current;
    if (me == null) return const AccountOutcome.fail(AccountProblem.notFound);
    final n = name.trim();
    if (n.isEmpty) return const AccountOutcome.fail(AccountProblem.invalidName);
    final p = _blankToNull(phone);
    if (p != null && !phonePattern.hasMatch(p)) return const AccountOutcome.fail(AccountProblem.invalidPhone);
    final updated = me.copyWith(
      displayName: _clip(n, 60),
      phone: () => p,
      homeCity: () => _blankToNull(homeCity),
      updatedAt: _clock(),
    );
    await _save(updated, _secrets[me.id]!);
    _log(me.id, AccountEventType.profileUpdated);
    _publish(updated);
    _online(
      me.id,
      (server, token) => server.updateProfile(token, name: updated.displayName, phone: p, homeCity: updated.homeCity),
    );
    return const AccountOutcome.ok();
  }

  /// Mirrors a change to the server when this account is online; a failure
  /// (offline) leaves the phone's copy as it is.
  void _online(String id, Future<Object?> Function(AccountsRemote server, String token) send) {
    final server = remote;
    final token = tokenFor(id);
    if (server == null || token == null) return;
    persist(() async {
      try {
        await send(server, token);
      } catch (e) {
        debugPrint('NOMAD accounts: not updated online ($e).');
      }
    }());
  }

  Future<AccountOutcome<void>> changePassword({required String current, required String next}) async {
    final me = this.current;
    if (me == null) return const AccountOutcome.fail(AccountProblem.notFound);
    if (next.length < 8) return const AccountOutcome.fail(AccountProblem.weakPassword);
    final problem = await _confirm(me, current);
    if (problem != null) return AccountOutcome.fail(problem);
    await _save(me.copyWith(updatedAt: _clock()), _secrets[me.id]!.copyWith(passwordHash: await _hasher.hash(next)));
    _log(me.id, AccountEventType.passwordChanged);
    _online(me.id, (server, token) => server.changePassword(token, current: current, next: next));
    return const AccountOutcome.ok();
  }

  /// Replaces the recovery code (e.g. the old one was lost). Returns the new code.
  Future<AccountOutcome<String>> renewRecoveryCode({required String password}) async {
    final me = current;
    if (me == null) return const AccountOutcome.fail(AccountProblem.notFound);
    final problem = await _confirm(me, password);
    if (problem != null) return AccountOutcome.fail(problem);
    var code = RecoveryCodes.generate();
    // Online, the server's code is the one that resets the password everywhere.
    if ((remote, tokenFor(me.id)) case (final server?, final token?)) {
      try {
        code = await server.renewRecoveryCode(token, password: password);
      } catch (_) {
        return const AccountOutcome.fail(AccountProblem.offline);
      }
    }
    forgetNewRecoveryCode(me.id);
    await _save(me, _secrets[me.id]!.copyWith(recoveryHash: await _hasher.hash(RecoveryCodes.normalize(code))));
    _log(me.id, AccountEventType.recoveryCodeRenewed);
    return AccountOutcome.ok(code);
  }

  /// Deletes the signed-in account and everything stored under it, then signs out.
  Future<AccountOutcome<void>> deleteOwnAccount({required String password}) async {
    final me = current;
    if (me == null) return const AccountOutcome.fail(AccountProblem.notFound);
    if (_isLastAdmin(me) && _accounts.length > 1) return const AccountOutcome.fail(AccountProblem.lastAdmin);
    final problem = await _confirm(me, password);
    if (problem != null) return AccountOutcome.fail(problem);
    if ((remote, tokenFor(me.id)) case (final server?, final token?)) {
      try {
        await server.deleteAccount(token, password: password);
      } on RemoteUnavailable {
        return const AccountOutcome.fail(AccountProblem.offline);
      } on RemoteAuthException catch (err) {
        if (err.code != 'invalid_token') return const AccountOutcome.fail(AccountProblem.wrongPassword);
      }
    }
    await _delete(me.id);
    await signOut();
    return const AccountOutcome.ok();
  }

  // Admin ---------------------------------------------------------------------

  Future<AccountOutcome<void>> setRole(String id, UserRole role) async {
    final (target, refused) = _adminTarget(id);
    if (refused != null) return AccountOutcome.fail(refused);
    if (target!.role == role) return const AccountOutcome.ok();
    if (_isLastAdmin(target) && role != UserRole.admin) return const AccountOutcome.fail(AccountProblem.lastAdmin);
    await _save(target.copyWith(role: role, updatedAt: _clock()), _secrets[id]!);
    _log(id, AccountEventType.roleChanged, actor: current!.id, detail: '${target.role.label} to ${role.label}');
    return const AccountOutcome.ok();
  }

  Future<AccountOutcome<void>> setDisabled(String id, {required bool disabled}) async {
    final (target, refused) = _adminTarget(id);
    if (refused != null) return AccountOutcome.fail(refused);
    if (target!.disabled == disabled) return const AccountOutcome.ok();
    if (disabled && _isLastAdmin(target)) return const AccountOutcome.fail(AccountProblem.lastAdmin);
    await _save(target.copyWith(disabled: disabled, updatedAt: _clock()), _secrets[id]!);
    _log(id, disabled ? AccountEventType.disabled : AccountEventType.enabled, actor: current!.id);
    return const AccountOutcome.ok();
  }

  /// For someone who lost both password and recovery code. Returns the
  /// temporary password, shown once to the admin; it also lifts a lockout.
  Future<AccountOutcome<String>> setTemporaryPassword(String id) async {
    final (target, refused) = _adminTarget(id);
    if (refused != null) return AccountOutcome.fail(refused);
    final temp = RecoveryCodes.generate().toLowerCase();
    await _save(
      target!.copyWith(updatedAt: _clock()),
      _secrets[id]!.copyWith(passwordHash: await _hasher.hash(temp), failedAttempts: 0, lockedUntil: () => null),
    );
    _log(id, AccountEventType.temporaryPassword, actor: current!.id);
    return AccountOutcome.ok(temp);
  }

  Future<AccountOutcome<void>> deleteAccount(String id) async {
    final (target, refused) = _adminTarget(id);
    if (refused != null) return AccountOutcome.fail(refused);
    if (_isLastAdmin(target!)) return const AccountOutcome.fail(AccountProblem.lastAdmin);
    await _delete(id);
    return const AccountOutcome.ok();
  }

  /// Newest first.
  Future<List<AccountEvent>> activity(String id, {int limit = 30}) async {
    final db = _db;
    if (db == null) {
      return _memoryEvents.where((e) => e.userId == id).toList().reversed.take(limit).toList();
    }
    final rows = await db.query(
      eventsTable,
      where: 'user_id = ?',
      whereArgs: [id],
      orderBy: 'at DESC, id DESC',
      limit: limit,
    );
    return [
      for (final r in rows)
        if (AccountEventType.parse(r['type']) case final type?)
          AccountEvent(
            userId: id,
            type: type,
            at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
            actorId: r['actor_id'] as String?,
            detail: r['detail'] as String?,
          ),
    ];
  }

  // Internals -----------------------------------------------------------------

  (UserAccount?, AccountProblem?) _adminTarget(String id) {
    final me = current;
    if (me == null || me.role != UserRole.admin || me.disabled) return (null, AccountProblem.notAllowed);
    // Your own account is managed from Me (password confirmed), not the admin list.
    if (id == me.id) return (null, AccountProblem.notAllowed);
    final target = _accounts[id];
    return target == null ? (null, AccountProblem.notFound) : (target, null);
  }

  bool _isLastAdmin(UserAccount a) => a.role == UserRole.admin && !a.disabled && activeAdmins <= 1;

  /// Re-checks the password before a sensitive change. Counts toward lockout.
  Future<AccountProblem?> _confirm(UserAccount me, String password) async {
    if (isLocked(me.id)) return AccountProblem.tooManyAttempts;
    if (await _hasher.verify(password, _secrets[me.id]!.passwordHash)) {
      final s = _secrets[me.id]!;
      if (s.failedAttempts > 0) await _save(me, s.copyWith(failedAttempts: 0));
      return null;
    }
    return await _failedAttempt(me) ? AccountProblem.tooManyAttempts : AccountProblem.wrongPassword;
  }

  /// Records a wrong try. True when it locked the account.
  Future<bool> _failedAttempt(UserAccount account) async {
    final s = _secrets[account.id]!;
    final tries = s.failedAttempts + 1;
    final lock = tries >= maxAttempts;
    await _save(
      account,
      lock
          ? s.copyWith(failedAttempts: 0, lockedUntil: () => _clock().add(lockFor))
          : s.copyWith(failedAttempts: tries),
    );
    _log(account.id, lock ? AccountEventType.locked : AccountEventType.signInFailed);
    return lock;
  }

  Future<void> _save(UserAccount a, _Secrets s, {bool insert = false}) async {
    final db = _db;
    if (db != null) {
      final row = _row(a, s);
      if (insert) {
        await db.insert(usersTable, row, conflictAlgorithm: ConflictAlgorithm.abort);
      } else {
        await db.update(usersTable, row, where: 'id = ?', whereArgs: [a.id]);
      }
    }
    _accounts[a.id] = a;
    _secrets[a.id] = s;
    // The session mirrors the account (name, role).
    if (_session.value?.userId == a.id) _publish(a);
    notifyListeners();
  }

  Future<void> _delete(String id) async {
    final db = _db;
    if (db != null) {
      await db.transaction((tx) async {
        await tx.delete(usersTable, where: 'id = ?', whereArgs: [id]);
        await tx.delete(eventsTable, where: 'user_id = ?', whereArgs: [id]);
        await tx.delete(photosTable, where: 'user_id = ?', whereArgs: [id]);
      });
    }
    _photos.remove(id);
    _memoryEvents.removeWhere((e) => e.userId == id);
    _accounts.remove(id);
    _secrets.remove(id);
    for (final key in [_tokenKey(id), _onlineKey(id), _newCodeKey(id)]) {
      persist(_kv.write(key, null));
    }
    _deleted.add(id);
    notifyListeners();
  }

  void _log(String userId, AccountEventType type, {String? actor, String? detail}) {
    final at = _clock();
    final db = _db;
    if (db == null) {
      _memoryEvents.add(AccountEvent(userId: userId, type: type, at: at, actorId: actor, detail: detail));
      return;
    }
    persist(
      db.insert(eventsTable, {
        'user_id': userId,
        'actor_id': actor,
        'type': type.name,
        'detail': detail,
        'at': at.millisecondsSinceEpoch,
      }),
    );
  }

  void _publish(UserAccount a) {
    final s = a.toSession();
    if (_session.value == s) return;
    _session.value = s;
    persist(_kv.write(_sessionKey, jsonEncode(s.toJson())));
  }

  /// A stored session survives restarts only while its account does.
  void _restoreSession() {
    final raw = _kv.read(_sessionKey);
    if (raw == null) return;
    NomadSession? s;
    try {
      s = NomadSession.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
    } catch (_) {}
    if (s != null && s.offline) {
      _session.value = s;
      return;
    }
    final account = _accounts[s?.userId];
    if (account == null || account.disabled) {
      persist(_kv.write(_sessionKey, null));
      return;
    }
    _publish(account);
  }

  void _load(Map<String, Object?> r) {
    DateTime? at(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
    final a = UserAccount(
      id: r['id']! as String,
      email: r['email']! as String,
      displayName: r['display_name']! as String,
      phone: r['phone'] as String?,
      homeCity: r['home_city'] as String?,
      role: UserRole.parse(r['role']),
      disabled: r['disabled'] == 1,
      createdAt: at(r['created_at'])!,
      updatedAt: at(r['updated_at'])!,
      lastSignInAt: at(r['last_sign_in_at']),
    );
    _accounts[a.id] = a;
    _secrets[a.id] = _Secrets(
      passwordHash: r['password_hash']! as String,
      recoveryHash: r['recovery_hash']! as String,
      failedAttempts: r['failed_attempts'] as int? ?? 0,
      lockedUntil: at(r['locked_until']),
    );
  }

  static Map<String, Object?> _row(UserAccount a, _Secrets s) => {
    'id': a.id,
    'email': a.email,
    'display_name': a.displayName,
    'phone': a.phone,
    'home_city': a.homeCity,
    'role': a.role.name,
    'disabled': a.disabled ? 1 : 0,
    'password_hash': s.passwordHash,
    'recovery_hash': s.recoveryHash,
    'failed_attempts': s.failedAttempts,
    'locked_until': s.lockedUntil?.millisecondsSinceEpoch,
    'created_at': a.createdAt.millisecondsSinceEpoch,
    'updated_at': a.updatedAt.millisecondsSinceEpoch,
    'last_sign_in_at': a.lastSignInAt?.millisecondsSinceEpoch,
  };

  UserAccount? _byEmail(String e) => _accounts.values.where((a) => a.email == e).firstOrNull;

  Future<String> _dummy() async => _dummyHash ??= await _hasher.hash('nomad-no-such-account');

  static String _normalEmail(String e) => e.trim().toLowerCase();

  static String? _blankToNull(String? v) => v == null || v.trim().isEmpty ? null : v.trim();

  static String _clip(String v, int max) => v.length <= max ? v : v.substring(0, max);

  static String _newId() => 'u_${List.generate(16, (_) => _random.nextInt(16).toRadixString(16)).join()}';

  static String _nameFrom(String email) {
    final local = email.split('@').first.split(RegExp(r'[._-]')).first;
    return local.isEmpty ? 'Traveller' : local[0].toUpperCase() + local.substring(1);
  }

  @override
  void dispose() {
    unawaited(_deleted.close());
    _session.dispose();
    super.dispose();
  }
}

@immutable
class _Secrets {
  const _Secrets({required this.passwordHash, required this.recoveryHash, this.failedAttempts = 0, this.lockedUntil});

  final String passwordHash;
  final String recoveryHash;
  final int failedAttempts;
  final DateTime? lockedUntil;

  _Secrets copyWith({
    String? passwordHash,
    String? recoveryHash,
    int? failedAttempts,
    DateTime? Function()? lockedUntil,
  }) => _Secrets(
    passwordHash: passwordHash ?? this.passwordHash,
    recoveryHash: recoveryHash ?? this.recoveryHash,
    failedAttempts: failedAttempts ?? this.failedAttempts,
    lockedUntil: lockedUntil == null ? this.lockedUntil : lockedUntil(),
  );
}
