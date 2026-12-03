import 'package:flutter_test/flutter_test.dart';
import 'package:module_groups/module_groups.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late GroupsRepository repository;

  setUp(() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    repository = GroupsRepository(db);
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() {
    repository.dispose();
  });

  test('creates groups with an owner and scopes membership', () async {
    final group = await repository.createGroup(
      ownerId: 'u1',
      ownerName: 'Amina',
      name: 'Lisbon walkers',
      description: 'Slow streets and good coffee',
      destination: 'Lisbon',
    );
    expect((await repository.member(group.id, 'u1'))?.role, GroupMemberRole.owner);
    expect((await repository.groupsFor('u2')).map((g) => g.id), contains(group.id));
    await repository.join(group.id, userId: 'u2', displayName: 'Musa');
    expect((await repository.members(group.id)).map((m) => m.userId), containsAll(<String>['u1', 'u2']));
  });

  test('private groups request membership and invitations are token validated', () async {
    final group = await repository.createGroup(
      ownerId: 'u1',
      ownerName: 'Amina',
      name: 'Private hike',
      description: '',
      destination: 'Sintra',
      visibility: GroupVisibility.private,
    );
    await repository.join(group.id, userId: 'u2', displayName: 'Musa');
    expect((await repository.member(group.id, 'u2'))?.status, MembershipStatus.requested);
    final invite = await repository.createInvitation(group.id, creatorId: 'u1');
    await repository.joinWithToken(invite.token, userId: 'u3', displayName: 'Zara');
    expect((await repository.member(group.id, 'u3'))?.status, MembershipStatus.active);
  });

  test('polls only accept votes from active members', () async {
    final group = await repository.createGroup(
      ownerId: 'u1',
      ownerName: 'Amina',
      name: 'Food',
      description: '',
      destination: 'Porto',
    );
    final poll = await repository.createPoll(
      groupId: group.id,
      creatorId: 'u1',
      question: 'Dinner?',
      options: const ['Francesinha', 'Bacalhau'],
    );
    await expectLater(
      repository.vote(poll.id, [poll.options.first.id], userId: 'u9'),
      throwsA(isA<GroupsRepositoryException>()),
    );
    await repository.join(group.id, userId: 'u2', displayName: 'Musa');
    await repository.vote(poll.id, [poll.options.first.id], userId: 'u2');
    expect((await repository.polls(group.id, viewerId: 'u1')).single.votes[poll.options.first.id], 1);
  });
}
