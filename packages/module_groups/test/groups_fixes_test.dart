import 'package:flutter_test/flutter_test.dart';
import 'package:module_groups/module_groups.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _verifiedGuide(GroupsRepository repo, String id) async {
  await repo.createGuide(
    Guide(
      id: id,
      name: 'Guide $id',
      bio: '',
      destination: 'Lisbon',
      languages: const ['English'],
      specialties: const [],
      availability: '',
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
    reason: 'ok',
  );
}

void main() {
  sqfliteFfiInit();
  late Database db;
  late GroupsRepository repo;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    repo = GroupsRepository(db);
  });
  tearDown(() async => db.close());

  test('votes must use options of the same poll, and expired polls refuse votes', () async {
    final group = await repo.createGroup(
      ownerId: 'u1',
      ownerName: 'A',
      name: 'Food',
      description: '',
      destination: 'Porto',
    );
    final a = await repo.createPoll(groupId: group.id, creatorId: 'u1', question: 'Q1', options: const ['x', 'y']);
    final b = await repo.createPoll(groupId: group.id, creatorId: 'u1', question: 'Q2', options: const ['m', 'n']);
    await expectLater(repo.vote(a.id, [b.options.first.id], userId: 'u1'), throwsA(isA<GroupsRepositoryException>()));
    await repo.vote(a.id, [a.options.first.id], userId: 'u1');
    expect(await repo.myVotes(a.id, userId: 'u1'), {a.options.first.id});
    await repo.closePoll(a.id, actorId: 'u1');
    await expectLater(repo.vote(a.id, [a.options.last.id], userId: 'u1'), throwsA(isA<GroupsRepositoryException>()));
  });

  test('private join requests are approved by a manager and notify both sides', () async {
    final group = await repo.createGroup(
      ownerId: 'u1',
      ownerName: 'A',
      name: 'Hike',
      description: '',
      destination: 'Sintra',
      visibility: GroupVisibility.private,
    );
    await repo.join(group.id, userId: 'u2', displayName: 'B');
    await repo.join(group.id, userId: 'u2', displayName: 'B'); // not duplicated
    expect((await repo.pendingRequests(group.id, actorId: 'u1')).map((m) => m.userId), ['u2']);
    await expectLater(repo.pendingRequests(group.id, actorId: 'u2'), throwsA(isA<GroupsRepositoryException>()));
    expect((await repo.notifications('u1')).single.type, 'membership_request');
    await repo.decideMembership(group.id, 'u2', actorId: 'u1', accept: true);
    expect((await repo.member(group.id, 'u2'))?.status, MembershipStatus.active);
    expect((await repo.notifications('u2')).single.type, 'membership_decision');
    await expectLater(
      repo.decideMembership(group.id, 'u2', actorId: 'u1', accept: true),
      throwsA(isA<GroupsRepositoryException>()),
    );
  });

  test('edits keep the owner and deleting a group removes polls, options and votes', () async {
    final group = await repo.createGroup(
      ownerId: 'u1',
      ownerName: 'A',
      name: 'Trip',
      description: '',
      destination: 'X',
    );
    final hijack = TravelGroup(
      id: group.id,
      ownerId: 'intruder',
      name: 'Renamed',
      description: '',
      destination: 'Y',
      startDate: null,
      endDate: null,
      maxMembers: 10,
      visibility: GroupVisibility.public,
      status: GroupStatus.planning,
      createdAt: DateTime(2000),
    );
    await repo.updateGroup(hijack, actorId: 'u1');
    final stored = await repo.groupById(group.id);
    expect(stored?.ownerId, 'u1');
    expect(stored?.name, 'Renamed');
    final poll = await repo.createPoll(groupId: group.id, creatorId: 'u1', question: 'Q', options: const ['a', 'b']);
    await repo.vote(poll.id, [poll.options.first.id], userId: 'u1');
    await repo.deleteGroup(group.id, actorId: 'u1');
    expect(await db.query('groups_poll_options'), isEmpty);
    expect(await db.query('groups_poll_votes'), isEmpty);
    expect(await db.query('groups_members'), isEmpty);
  });

  test('erasing an account removes the groups it owned and their members', () async {
    final group = await repo.createGroup(
      ownerId: 'u1',
      ownerName: 'A',
      name: 'Trip',
      description: '',
      destination: 'X',
    );
    await repo.join(group.id, userId: 'u2', displayName: 'B');
    await repo.eraseUserData('u1');
    expect(await repo.groupById(group.id), isNull);
    expect(await db.query('groups_members'), isEmpty);
  });

  test('meeting points need real coordinates', () async {
    final group = await repo.createGroup(
      ownerId: 'u1',
      ownerName: 'A',
      name: 'Trip',
      description: '',
      destination: 'X',
    );
    MeetingPoint point(double lat, double lon) => MeetingPoint(
      id: 'p$lat',
      groupId: group.id,
      creatorId: 'u1',
      name: 'Gate',
      description: '',
      latitude: lat,
      longitude: lon,
      address: '',
      at: null,
      status: 'planned',
    );
    await expectLater(
      repo.createMeetingPoint(point(120, 10), actorId: 'u1'),
      throwsA(isA<GroupsRepositoryException>()),
    );
    await expectLater(repo.createMeetingPoint(point(0, 0), actorId: 'u1'), throwsA(isA<GroupsRepositoryException>()));
    await repo.createMeetingPoint(point(38.71, -9.14), actorId: 'u1');
    expect(await repo.meetingPoints(group.id, viewerId: 'u1'), hasLength(1));
  });

  test(
    'guide requests: only verified guides, no duplicates, editable while pending, completion enables reviews',
    () async {
      await expectLater(
        repo.createGuideRequest(
          guideId: 'ghost',
          requesterId: 'u1',
          destination: 'Lisbon',
          startsAt: DateTime.now().add(const Duration(days: 2)),
          groupSize: 2,
          requirements: '',
        ),
        throwsA(isA<GroupsRepositoryException>()),
      );
      await _verifiedGuide(repo, 'g1');
      final r = await repo.createGuideRequest(
        guideId: 'g1',
        requesterId: 'u1',
        destination: 'Lisbon',
        startsAt: DateTime.now().add(const Duration(days: 2)),
        groupSize: 2,
        requirements: '',
      );
      await expectLater(
        repo.createGuideRequest(
          guideId: 'g1',
          requesterId: 'u1',
          destination: 'Lisbon',
          startsAt: DateTime.now().add(const Duration(days: 3)),
          groupSize: 2,
          requirements: '',
        ),
        throwsA(isA<GroupsRepositoryException>()),
      );
      await repo.updateGuideRequest(
        r.id,
        requesterId: 'u1',
        startsAt: DateTime.now().add(const Duration(days: 5)),
        groupSize: 4,
        requirements: 'step-free',
      );
      expect((await repo.guideRequests('u1')).single.groupSize, 4);
      await repo.processGuideRequest(r.id, actorId: 'admin', status: GuideRequestStatus.accepted, administrator: true);
      await repo.completeGuideRequest(r.id, actorId: 'admin', administrator: true);
      await repo.addGuideFeedback(
        GuideFeedback(
          id: 'f1',
          guideId: 'g1',
          requestId: r.id,
          userId: 'u1',
          category: 'Overall',
          review: 'Very good',
          relevant: true,
          createdAt: DateTime.now(),
        ),
      );
      expect(await repo.guideFeedback('g1'), isEmpty, reason: 'unpublished until moderated');
      await expectLater(
        repo.moderateGuideFeedback(
          'f1',
          moderatorId: 'u1',
          status: GuideReviewStatus.published,
          reason: '',
          actorRole: UserRole.traveller,
        ),
        throwsA(isA<GroupsRepositoryException>()),
      );
      await repo.moderateGuideFeedback(
        'f1',
        moderatorId: 'admin',
        status: GuideReviewStatus.published,
        reason: 'ok',
        actorRole: UserRole.admin,
      );
      expect((await repo.guideFeedback('g1')).single.review, 'Very good');
    },
  );

  test('the public catalogue lists only verified, active guides with a source', () async {
    await _verifiedGuide(repo, 'g1');
    await repo.createGuide(
      Guide(
        id: 'g2',
        name: 'Pending',
        bio: '',
        destination: 'Porto',
        languages: const [],
        specialties: const [],
        availability: '',
        verified: false,
        createdAt: DateTime(2026),
        dataSource: 'source',
      ),
      actorRole: UserRole.admin,
      actorId: 'admin',
    );
    expect((await repo.verifiedGuides()).map((g) => g.id), ['g1']);
    await repo.setGuideStatus(
      'g1',
      GuideVerificationStatus.suspended,
      actorRole: UserRole.admin,
      actorId: 'admin',
      reason: 'hold',
    );
    expect(await repo.verifiedGuides(), isEmpty);
  });

  test('translation failures are typed, never a fake success', () async {
    // An unreachable local port: the client reports the problem instead of a translation.
    final service = GroupTranslationService(
      endpoint: Uri.parse('http://127.0.0.1:9/v1/translate'),
      sessionToken: 't',
      timeout: const Duration(seconds: 3),
    );
    await expectLater(service.translate('Hello', 'fr'), throwsA(isA<TranslationUnavailable>()));
  });
}
