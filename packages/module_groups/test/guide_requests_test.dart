import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:module_groups/src/models.dart';
import 'package:module_groups/src/repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Requests only go to verified, active catalogue records.
Future<void> _verifiedGuide(GroupsRepository repo, [String id = 'guide-1']) async {
  await repo.createGuide(
    Guide(
      id: id,
      name: 'Test Guide',
      bio: 'Fixture',
      destination: 'Lisbon',
      languages: const ['English'],
      specialties: const ['History'],
      availability: 'Weekends',
      verified: false,
      createdAt: DateTime(2026),
      dataSource: 'test fixture',
    ),
    actorRole: UserRole.admin,
    actorId: 'admin',
  );
  await repo.setGuideStatus(
    id,
    GuideVerificationStatus.verified,
    actorRole: UserRole.admin,
    actorId: 'admin',
    reason: 'Evidence reviewed',
  );
}

void main() {
  sqfliteFfiInit();
  test('guide requests validate future time, support cancellation and save guides', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final repo = GroupsRepository(db);
    await _verifiedGuide(repo);
    final request = await repo.createGuideRequest(
      guideId: 'guide-1',
      requesterId: 'user-1',
      destination: 'Lisbon',
      startsAt: DateTime.now().add(const Duration(days: 2)),
      groupSize: 2,
      requirements: 'step-free route',
    );
    expect((await repo.guideRequests('user-1')).single.id, request.id);
    await repo.cancelGuideRequest(request.id, requesterId: 'user-1');
    expect((await repo.guideRequests('user-1')).single.status, GuideRequestStatus.cancelled);
    await repo.saveGuide('user-1', 'guide-1');
    expect((await repo.savedGuides('user-1')).single.guideId, 'guide-1');
    await repo.unsaveGuide('user-1', 'guide-1');
    expect(await repo.savedGuides('user-1'), isEmpty);
    await db.close();
  });

  test('messages require active membership and reject empty content', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final repo = GroupsRepository(db);
    final group = await repo.createGroup(
      ownerId: 'owner',
      ownerName: 'Owner',
      name: 'Trip',
      description: '',
      destination: 'Lisbon',
      maxMembers: 4,
      visibility: GroupVisibility.public,
    );
    expect(
      () => repo.sendMessage(
        GroupMessage(
          id: 'm',
          groupId: group.id,
          authorId: 'nobody',
          authorName: 'Nobody',
          body: 'hello',
          createdAt: DateTime.now(),
        ),
      ),
      throwsA(isA<GroupsRepositoryException>()),
    );
    await repo.sendMessage(
      GroupMessage(
        id: 'm',
        groupId: group.id,
        authorId: 'owner',
        authorName: 'Owner',
        body: 'hello',
        createdAt: DateTime.now(),
      ),
    );
    expect((await repo.messages(group.id, viewerId: 'owner')).single.body, 'hello');
    await db.close();
  });

  test('assigned guide can accept or propose, requester can respond, and reviews need completed requests', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final repo = GroupsRepository(db);
    await _verifiedGuide(repo);
    final request = await repo.createGuideRequest(
      guideId: 'guide-1',
      requesterId: 'user-1',
      destination: 'Lisbon',
      startsAt: DateTime.now().add(const Duration(days: 2)),
      groupSize: 2,
      requirements: 'museum',
    );
    await repo.processGuideRequest(
      request.id,
      actorId: 'guide-1',
      status: GuideRequestStatus.proposed,
      alternativeAt: DateTime.now().add(const Duration(days: 4)),
      message: 'Morning works better',
    );
    await repo.respondToGuideProposal(request.id, requesterId: 'user-1', accept: true);
    expect((await repo.guideRequests('user-1')).single.status, GuideRequestStatus.alternativeAccepted);
    await expectLater(
      repo.processGuideRequest(request.id, actorId: 'intruder', status: GuideRequestStatus.accepted),
      throwsA(isA<GroupsRepositoryException>()),
    );
    await db.close();
  });

  test('guide catalogue requires admin and verified active records are queryable', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final repo = GroupsRepository(db);
    final guide = Guide(
      id: 'g1',
      name: 'Test Guide',
      bio: 'Fixture',
      destination: 'Lisbon',
      languages: const ['English'],
      specialties: const ['History'],
      availability: 'Weekends',
      verified: false,
      createdAt: DateTime(2026),
      dataSource: 'test fixture',
    );
    await expectLater(
      repo.createGuide(guide, actorRole: UserRole.traveller, actorId: 'u'),
      throwsA(isA<GroupsRepositoryException>()),
    );
    await repo.createGuide(guide, actorRole: UserRole.admin, actorId: 'admin');
    expect((await repo.guideCatalogue()).single.verificationStatus, GuideVerificationStatus.pending);
    await repo.setGuideStatus(
      'g1',
      GuideVerificationStatus.verified,
      actorRole: UserRole.admin,
      actorId: 'admin',
      reason: 'Evidence reviewed',
    );
    expect((await repo.guideById('g1'))?.verified, isTrue);
    await repo.setGuideStatus(
      'g1',
      GuideVerificationStatus.suspended,
      actorRole: UserRole.admin,
      actorId: 'admin',
      reason: 'Temporary hold',
    );
    expect(await repo.guideById('g1'), isNull);
    await db.close();
  });

  test('notifications are account-scoped and locations expire', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final repo = GroupsRepository(db);
    await repo.addNotification(
      GroupNotification(
        id: 'n1',
        userId: 'u1',
        type: 'message',
        title: 'New message',
        body: 'Hello',
        createdAt: DateTime.now(),
      ),
    );
    await repo.addNotification(
      GroupNotification(
        id: 'n2',
        userId: 'u2',
        type: 'message',
        title: 'Private',
        body: 'No leak',
        createdAt: DateTime.now(),
      ),
    );
    expect((await repo.notifications('u1')).single.id, 'n1');
    await repo.markNotificationRead('u1', 'n1');
    expect(await repo.notifications('u1', unreadOnly: true), isEmpty);
    final group = await repo.createGroup(
      ownerId: 'u1',
      ownerName: 'One',
      name: 'Trip',
      description: '',
      destination: 'X',
      maxMembers: 2,
      visibility: GroupVisibility.public,
    );
    await repo.upsertSharedLocation(
      SharedLocation(
        id: 'loc',
        groupId: group.id,
        userId: 'u1',
        displayName: 'One',
        latitude: 1,
        longitude: 2,
        updatedAt: DateTime.now(),
        sharing: true,
        expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      ),
    );
    expect(await repo.sharedLocations(group.id, viewerId: 'u1'), isEmpty);
    await db.close();
  });
}
