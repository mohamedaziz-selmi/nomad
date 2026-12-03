import 'package:flutter/widgets.dart';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory dir;
  late Database db;
  late MemoryKeyValueStore kv;
  var now = DateTime(2026, 10, 30, 9);

  Future<LocalAccounts> open() => LocalAccounts.open(db, kv, hasher: const PasswordHasher.fast(), clock: () => now);

  setUp(() async {
    now = DateTime(2026, 10, 30, 9);
    dir = await Directory.systemTemp.createTemp('nomad-accounts-');
    db = await databaseFactoryFfi.openDatabase('${dir.path}${Platform.pathSeparator}nomad.db');
    kv = MemoryKeyValueStore();
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<String> signUp(LocalAccounts a, String email, {String name = 'Amina', String password = 'lisbon-2026'}) async {
    final r = await a.signUp(name: name, email: email, password: password);
    return (r as AuthSuccess).recoveryCode!;
  }

  test('sign-up stores a hash, never the password; the first account is the admin', () async {
    final accounts = await open();
    final code = await signUp(accounts, 'Amina@Example.com ');
    expect(code, matches(RegExp(r'^[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}$')));
    expect(accounts.session.value, isNull, reason: 'the shell shows the code first, then signs in');

    final row = (await db.query(LocalAccounts.usersTable)).single;
    expect(row['email'], 'amina@example.com');
    expect(row['role'], 'admin');
    expect(row['password_hash'], startsWith(r'pbkdf2_sha256$1000$'));
    expect(row.values.whereType<String>().any((v) => v.contains('lisbon-2026')), isFalse);
    expect(row['recovery_hash'], isNot(contains(code)));

    await signUp(accounts, 'sami@example.com', name: 'Sami');
    expect(accounts.all.last.role, UserRole.traveller);
  });

  test('sign-in checks the hash; email is case-insensitive; duplicates refused', () async {
    final accounts = await open();
    await signUp(accounts, 'amina@example.com');
    expect(
      (await accounts.signUp(name: 'X', email: 'AMINA@example.com', password: 'whatever-1')) as AuthFailure,
      isA<AuthFailure>().having((f) => f.error, 'error', AuthError.emailInUse),
    );
    expect(
      await accounts.signIn(email: 'amina@example.com', password: 'nope-nope'),
      isA<AuthFailure>().having((f) => f.error, 'error', AuthError.invalidCredentials),
    );
    expect(
      await accounts.signIn(email: 'nobody@example.com', password: 'lisbon-2026'),
      isA<AuthFailure>().having((f) => f.error, 'error', AuthError.invalidCredentials),
    );
    final ok = await accounts.signIn(email: ' AMINA@example.com', password: 'lisbon-2026');
    expect(ok, isA<AuthSuccess>());
    expect(accounts.session.value!.displayName, 'Amina');
    expect(accounts.session.value!.role, UserRole.admin);
    expect(accounts.current!.lastSignInAt, now);
  });

  test('five wrong passwords lock the account for a minute', () async {
    final accounts = await open();
    await signUp(accounts, 'amina@example.com');
    for (var i = 0; i < 4; i++) {
      final r = await accounts.signIn(email: 'amina@example.com', password: 'wrong-$i-xx');
      expect((r as AuthFailure).error, AuthError.invalidCredentials);
    }
    final fifth = await accounts.signIn(email: 'amina@example.com', password: 'wrong-5-xx');
    expect((fifth as AuthFailure).error, AuthError.tooManyAttempts);
    // Even the right password waits.
    final locked = await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026');
    expect((locked as AuthFailure).error, AuthError.tooManyAttempts);

    now = now.add(const Duration(minutes: 1, seconds: 1));
    expect(await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026'), isA<AuthSuccess>());
    final history = await accounts.activity(accounts.current!.id);
    expect(history.first.type, AccountEventType.signedIn);
    expect(history.map((e) => e.type), contains(AccountEventType.locked));
  });

  test('recovery code resets the password once, then a new code replaces it', () async {
    final accounts = await open();
    final code = await signUp(accounts, 'amina@example.com');
    final typed = code.toLowerCase().replaceAll('-', ' ').replaceAll('0', 'o');

    final reset = await accounts.resetPassword(
      email: 'amina@example.com',
      recoveryCode: typed,
      newPassword: 'porto-2026',
    );
    final next = (reset as AuthSuccess).recoveryCode!;
    expect(next, isNot(code));
    expect(await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026'), isA<AuthFailure>());
    expect(await accounts.signIn(email: 'amina@example.com', password: 'porto-2026'), isA<AuthSuccess>());

    final reused = await accounts.resetPassword(
      email: 'amina@example.com',
      recoveryCode: code,
      newPassword: 'faro-20266',
    );
    expect((reused as AuthFailure).error, AuthError.invalidCredentials, reason: 'each code works once');
  });

  test('session survives a restart only while its account exists and is on', () async {
    var accounts = await open();
    await signUp(accounts, 'amina@example.com');
    await signUp(accounts, 'sami@example.com', name: 'Sami');
    await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026');
    final sami = accounts.all.last.id;

    accounts = await open();
    expect(accounts.session.value?.email, 'amina@example.com');
    expect((await accounts.setDisabled(sami, disabled: true)).ok, isTrue);
    await accounts.signOut();
    expect(
      await accounts.signIn(email: 'sami@example.com', password: 'lisbon-2026'),
      isA<AuthFailure>().having((f) => f.error, 'error', AuthError.accountDisabled),
    );
  });

  test('admin rules: roles, last admin protected, own account only from Me', () async {
    final accounts = await open();
    await signUp(accounts, 'amina@example.com');
    await signUp(accounts, 'sami@example.com', name: 'Sami');
    final [amina, sami] = accounts.all;

    // A traveller can't manage anyone.
    await accounts.signIn(email: 'sami@example.com', password: 'lisbon-2026');
    expect((await accounts.setRole(amina.id, UserRole.traveller)).problem, AccountProblem.notAllowed);

    await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026');
    expect((await accounts.setRole(amina.id, UserRole.traveller)).problem, AccountProblem.notAllowed);
    expect((await accounts.deleteOwnAccount(password: 'lisbon-2026')).problem, AccountProblem.lastAdmin);

    expect((await accounts.setRole(sami.id, UserRole.staff)).ok, isTrue);
    expect(accounts.byId(sami.id)!.role, UserRole.staff);
    final staff = await accounts.activity(sami.id);
    expect(staff.first.detail, 'Traveller to Staff');
    expect(staff.first.actorId, amina.id);

    final temp = await accounts.setTemporaryPassword(sami.id);
    await accounts.signOut();
    final signedIn = await accounts.signIn(email: 'sami@example.com', password: temp.value!);
    expect((signedIn as AuthSuccess).session!.isStaff, isTrue);
  });

  test('deleting an account removes its rows and announces it to modules', () async {
    final accounts = await open();
    await signUp(accounts, 'amina@example.com');
    await signUp(accounts, 'sami@example.com', name: 'Sami');
    final sami = accounts.all.last.id;
    final announced = <String>[];
    accounts.deletedAccounts.listen(announced.add);

    await accounts.signIn(email: 'sami@example.com', password: 'lisbon-2026');
    expect((await accounts.deleteOwnAccount(password: 'wrong-pass')).problem, AccountProblem.wrongPassword);
    expect((await accounts.deleteOwnAccount(password: 'lisbon-2026')).ok, isTrue);
    await Future<void>.delayed(Duration.zero);

    expect(announced, [sami]);
    expect(accounts.session.value, isNull);
    expect(await db.query(LocalAccounts.usersTable, where: 'id = ?', whereArgs: [sami]), isEmpty);
    expect(await db.query(LocalAccounts.eventsTable, where: 'user_id = ?', whereArgs: [sami]), isEmpty);
  });

  test('profile edits update the session; bad phone refused', () async {
    final accounts = await open();
    await signUp(accounts, 'amina@example.com');
    await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026');
    expect((await accounts.updateProfile(name: ' ', phone: null)).problem, AccountProblem.invalidName);
    expect((await accounts.updateProfile(name: 'Amina', phone: 'call me')).problem, AccountProblem.invalidPhone);
    final ok = await accounts.updateProfile(name: 'Amina Ben Salah', phone: '+216 55 000 418', homeCity: 'Tunis');
    expect(ok.ok, isTrue);
    expect(accounts.session.value!.displayName, 'Amina Ben Salah');
    expect(accounts.current!.initials, 'AS');
    final reopened = await open();
    expect(reopened.current!.homeCity, 'Tunis');
  });

  test('hasher: PBKDF2 verifies, rejects tampering, flags old costs', () async {
    const hasher = PasswordHasher.fast();
    final h = await hasher.hash('secret-123');
    expect(await hasher.verify('secret-123', h), isTrue);
    expect(await hasher.verify('secret-124', h), isFalse);
    expect(await hasher.verify('secret-123', 'md5\$x'), isFalse);
    expect(const PasswordHasher().needsRehash(h), isTrue);
    expect(RecoveryCodes.normalize('ab1o-il'), 'AB1011');
  });

  test('assistant tools: read and edit only your own profile, with a confirmation', () async {
    final accounts = await open();
    await signUp(accounts, 'amina@example.com');
    await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026');
    final tools = {for (final t in profileAssistantTools(accounts)) t.name: t};
    expect(tools.keys, [
      'profile_get',
      'profile_update',
      'account_sign_out',
    ], reason: 'no passwords, roles or deleting');
    final update = tools['profile_update']!;
    expect(update.confirm!({'home_city': 'Tunis'}), 'Change your home city to Tunis?');
    expect((await update.run({'home_city': 'Tunis'}, _ctx)).ok, isTrue);
    expect(accounts.current!.homeCity, 'Tunis');
    expect((await tools['profile_get']!.run({}, _ctx)).summary, contains('Home city: Tunis'));
  });
}

final _ctx = AssistantContext(
  session: const NomadSession(userId: 'x', displayName: 'X'),
  buildContext: _NoContext(),
  now: DateTime(2026, 10, 30),
);

class _NoContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
