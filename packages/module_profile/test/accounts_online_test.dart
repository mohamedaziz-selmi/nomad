import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The sync server's accounts, in memory.
class _FakeServer implements AccountsRemote {
  final accounts = <String, ({RemoteAccount account, String password, String code})>{};
  bool down = false;
  var tokens = 0;
  final calls = <String>[];

  void _up() {
    if (down) throw const RemoteUnavailable();
  }

  RemoteSession _session(RemoteAccount a, {String? code}) =>
      RemoteSession(account: a, token: 'token-${tokens++}', recoveryCode: code);

  @override
  Future<RemoteSession> signUp({
    String? id,
    required String name,
    required String email,
    required String password,
  }) async {
    _up();
    calls.add('signUp:$id');
    if (accounts.containsKey(email)) throw const RemoteAuthException('email_in_use');
    final a = RemoteAccount(
      id: id ?? 'srv-$email',
      email: email,
      displayName: name.isEmpty ? 'QA' : name,
      role: 'traveller',
    );
    accounts[email] = (account: a, password: password, code: 'SRV0-CODE-${accounts.length}');
    return _session(a, code: accounts[email]!.code);
  }

  @override
  Future<RemoteSession> signIn({required String email, required String password}) async {
    _up();
    calls.add('signIn');
    final known = accounts[email];
    if (known == null || known.password != password) throw const RemoteAuthException('invalid_credentials');
    return _session(known.account);
  }

  @override
  Future<String> resetPassword({
    required String email,
    required String recoveryCode,
    required String newPassword,
  }) async {
    _up();
    final known = accounts[email];
    if (known == null || known.code != recoveryCode) throw const RemoteAuthException('invalid_credentials');
    accounts[email] = (account: known.account, password: newPassword, code: 'NEW0-CODE-0000');
    return 'NEW0-CODE-0000';
  }

  @override
  Future<RemoteAccount> updateProfile(String token, {required String name, String? phone, String? homeCity}) async {
    _up();
    calls.add('profile:$name');
    return accounts.values.first.account;
  }

  @override
  Future<void> changePassword(String token, {required String current, required String next}) async => _up();

  @override
  Future<String> renewRecoveryCode(String token, {required String password}) async {
    _up();
    return 'RNW0-CODE-0000';
  }

  @override
  Future<void> deleteAccount(String token, {required String password}) async {
    _up();
    calls.add('delete');
  }
}

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 9, 12);
  late Database db;
  late MemoryKeyValueStore kv;
  late _FakeServer server;

  Future<LocalAccounts> open() =>
      LocalAccounts.open(db, kv, hasher: const PasswordHasher.fast(), clock: () => now, remote: server);

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    kv = MemoryKeyValueStore();
    server = _FakeServer();
  });
  tearDown(() => db.close());

  test('sign-up goes online: the server code is shown, the token kept, offline sign-in still works', () async {
    final accounts = await open();
    final made = await accounts.signUp(name: 'QA Amira', email: 'amira@nomad.test', password: 'synthetic-1');
    expect((made as AuthSuccess).recoveryCode, 'SRV0-CODE-0');
    final id = accounts.all.single.id;
    expect(server.accounts['amira@nomad.test']!.account.id, id, reason: 'same id online and on the phone');
    expect(accounts.tokenFor(id), isNotNull);
    expect(accounts.isOnline(id), isTrue);

    server.down = true;
    expect(await accounts.signIn(email: 'amira@nomad.test', password: 'synthetic-1'), isA<AuthSuccess>());
    expect(accounts.session.value?.userId, id);
  });

  test('a new phone: signing in brings the online account down', () async {
    await server.signUp(id: 'u_online1', name: 'QA Sam', email: 'sam@nomad.test', password: 'synthetic-2');
    final accounts = await open();
    expect(await accounts.signIn(email: 'sam@nomad.test', password: 'synthetic-2'), isA<AuthSuccess>());
    expect(accounts.session.value?.userId, 'u_online1');
    expect(accounts.all.single.displayName, 'QA Sam');
    // A wrong password is refused online even though nothing is stored locally to compare.
    expect(await accounts.signIn(email: 'sam@nomad.test', password: 'wrong-pass'), isA<AuthFailure>());
  });

  test('an account made offline goes online at its next sign-in, keeping its id; the new code waits for Me', () async {
    server.down = true;
    final accounts = await open();
    final made = await accounts.signUp(name: 'QA Lina', email: 'lina@nomad.test', password: 'synthetic-3');
    final localCode = (made as AuthSuccess).recoveryCode;
    expect(localCode, isNot(startsWith('SRV')));
    final id = accounts.all.single.id;
    expect(accounts.isOnline(id), isFalse);

    server.down = false;
    expect(await accounts.signIn(email: 'lina@nomad.test', password: 'synthetic-3'), isA<AuthSuccess>());
    expect(server.calls, contains('signUp:$id'));
    expect(accounts.isOnline(id), isTrue);
    expect(accounts.newRecoveryCode(id), startsWith('SRV0-CODE'));
    accounts.forgetNewRecoveryCode(id);
    expect(accounts.newRecoveryCode(id), isNull);
  });

  test('online accounts: the server decides the password; reset and profile go through it', () async {
    final accounts = await open();
    await accounts.signUp(name: 'QA Omar', email: 'omar@nomad.test', password: 'synthetic-4');
    // Changed on another phone: the old password no longer works here.
    final entry = server.accounts['omar@nomad.test']!;
    server.accounts['omar@nomad.test'] = (account: entry.account, password: 'changed-elsewhere', code: entry.code);
    expect(await accounts.signIn(email: 'omar@nomad.test', password: 'synthetic-4'), isA<AuthFailure>());
    expect(await accounts.signIn(email: 'omar@nomad.test', password: 'changed-elsewhere'), isA<AuthSuccess>());

    await accounts.updateProfile(name: 'QA Omar B');
    await pumpEventQueue();
    expect(server.calls, contains('profile:QA Omar B'));

    final reset = await accounts.resetPassword(
      email: 'omar@nomad.test',
      recoveryCode: entry.code,
      newPassword: 'after-reset-5',
    );
    expect((reset as AuthSuccess).recoveryCode, 'NEW0-CODE-0000');
    server.down = true;
    expect(
      await accounts.signIn(email: 'omar@nomad.test', password: 'after-reset-5'),
      isA<AuthSuccess>(),
      reason: 'offline copy updated',
    );
  });
}
