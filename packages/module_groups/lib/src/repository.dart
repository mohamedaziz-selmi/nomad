import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// True for a real position on Earth. (0, 0) is rejected: it is almost always
/// an unset value rather than a meeting point in the Gulf of Guinea.
bool isValidCoordinate(double? latitude, double? longitude) =>
    latitude != null &&
    longitude != null &&
    latitude.isFinite &&
    longitude.isFinite &&
    latitude >= -90 &&
    latitude <= 90 &&
    longitude >= -180 &&
    longitude <= 180 &&
    !(latitude == 0 && longitude == 0);

class GroupsRepositoryException implements Exception {
  const GroupsRepositoryException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Module-owned SQLite repository. Every personal row is scoped by user id;
/// public catalogue rows are readable without exposing private memberships.
class GroupsRepository extends ChangeNotifier {
  GroupsRepository(this._db) : _ready = _createTables(_db);

  final Database _db;
  final Future<void> _ready;

  /// Joins with an invitation code through the sync server, when this phone
  /// doesn't have the invitation (it was made on another phone). Returns the
  /// group's id once its rows are on this phone. Null: codes work only here.
  Future<String> Function(String code, String displayName)? remoteJoin;

  /// Rows changed on the phone by sync: screens reload.
  void refresh() => notifyListeners();

  /// True while this account syncs with the server (set by the app): chat,
  /// locations and the rest reach the other members' phones.
  bool Function() isOnline = _never;
  static bool _never() => false;

  /// True while the server's live notes arrive (set by the app): changes from
  /// others then come within a second, and screens need not poll often.
  bool Function() isLive = _never;

  /// Asks for a sync now (the chat, while open); a no-op without a server.
  Future<void> Function() syncNow = _nothing;
  static Future<void> _nothing() async {}

  /// The tables that sync (text only), parents before children. `ownedBy`
  /// picks a person's rows for their first upload.
  static const syncTables = [
    SyncTable('groups_groups', ownedBy: 'owner_id = ?'),
    SyncTable(
      'groups_members',
      ownedBy: 'user_id = ? OR group_id IN (SELECT id FROM groups_groups WHERE owner_id = ?)',
    ),
    SyncTable('groups_meeting_points', ownedBy: 'creator_id = ?'),
    SyncTable('groups_polls', ownedBy: 'creator_id = ?'),
    SyncTable('groups_poll_options', ownedBy: 'poll_id IN (SELECT id FROM groups_polls WHERE creator_id = ?)'),
    SyncTable('groups_poll_votes', ownedBy: 'user_id = ?'),
    SyncTable('groups_invitations', ownedBy: 'creator_id = ?'),
    SyncTable('groups_messages', ownedBy: 'author_id = ?'),
    SyncTable('groups_shared_locations', ownedBy: 'user_id = ?'),
    SyncTable('groups_notifications', ownedBy: 'user_id = ?'),
    SyncTable('groups_saved_attractions', ownedBy: 'user_id = ?'),
    SyncTable('groups_saved_guides', ownedBy: 'user_id = ?'),
    SyncTable('groups_guides', ownedBy: '0 = 1 AND id = ?'),
    SyncTable('groups_guide_verification_history', ownedBy: '0 = 1 AND id = ?'),
    SyncTable('groups_guide_requests', ownedBy: 'requester_id = ?'),
    SyncTable('groups_guide_feedback', ownedBy: 'user_id = ?'),
  ];

  /// Groups this person left, was removed from, or that were deleted: their
  /// members, meeting points, polls, messages… leave the phone. The group's
  /// own row stays when it is public (the server removes it otherwise).
  static Future<void> purgeGroups(DatabaseExecutor db, List<String> groupIds) async {
    if (groupIds.isEmpty) return;
    final marks = List.filled(groupIds.length, '?').join(', ');
    await db.delete(
      'groups_poll_votes',
      where: 'poll_id IN (SELECT id FROM groups_polls WHERE group_id IN ($marks))',
      whereArgs: groupIds,
    );
    await db.delete(
      'groups_poll_options',
      where: 'poll_id IN (SELECT id FROM groups_polls WHERE group_id IN ($marks))',
      whereArgs: groupIds,
    );
    for (final table in [
      'groups_polls',
      'groups_meeting_points',
      'groups_invitations',
      'groups_messages',
      'groups_shared_locations',
    ]) {
      await db.delete(table, where: 'group_id IN ($marks)', whereArgs: groupIds);
    }
  }

  int _counter = 0;

  String _id(String prefix) => '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_counter++}';
  int _stamp(DateTime value) => value.microsecondsSinceEpoch;
  DateTime? _date(Object? value) => value == null ? null : DateTime.fromMicrosecondsSinceEpoch(value as int);
  DateTime _requiredDate(Object? value) => DateTime.fromMicrosecondsSinceEpoch(value! as int);

  static Future<void> _createTables(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_groups (
      id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, name TEXT NOT NULL,
      description TEXT NOT NULL, destination TEXT NOT NULL, start_at INTEGER,
      end_at INTEGER, max_members INTEGER NOT NULL, visibility TEXT NOT NULL,
      status TEXT NOT NULL, cover_image TEXT, created_at INTEGER NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_members (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL, user_id TEXT NOT NULL,
      display_name TEXT NOT NULL, role TEXT NOT NULL, status TEXT NOT NULL,
      joined_at INTEGER NOT NULL, UNIQUE(group_id, user_id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_meeting_points (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL, creator_id TEXT NOT NULL,
      name TEXT NOT NULL, description TEXT NOT NULL, latitude REAL NOT NULL,
      longitude REAL NOT NULL, address TEXT NOT NULL, at INTEGER, status TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_polls (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL, creator_id TEXT NOT NULL,
      question TEXT NOT NULL, multiple_choice INTEGER NOT NULL, expires_at INTEGER,
      closed_at INTEGER, created_at INTEGER NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_poll_options (
      id TEXT PRIMARY KEY, poll_id TEXT NOT NULL, label TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_poll_votes (
      id TEXT PRIMARY KEY, poll_id TEXT NOT NULL, option_id TEXT NOT NULL,
      user_id TEXT NOT NULL, created_at INTEGER NOT NULL,
      UNIQUE(poll_id, option_id, user_id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_invitations (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL, creator_id TEXT NOT NULL,
      token TEXT NOT NULL UNIQUE, expires_at INTEGER NOT NULL, revoked_at INTEGER)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_saved_attractions (
      id TEXT PRIMARY KEY, user_id TEXT NOT NULL, name TEXT NOT NULL,
      description TEXT NOT NULL, address TEXT NOT NULL, category TEXT NOT NULL,
      latitude REAL NOT NULL, longitude REAL NOT NULL, rating REAL,
      source TEXT NOT NULL, created_at INTEGER NOT NULL,
      UNIQUE(user_id, source, latitude, longitude))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_shared_locations (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL, user_id TEXT NOT NULL,
      display_name TEXT NOT NULL, latitude REAL NOT NULL, longitude REAL NOT NULL,
      updated_at INTEGER NOT NULL, sharing INTEGER NOT NULL,
      UNIQUE(group_id, user_id))''');
    final locationColumns = (await db.rawQuery('PRAGMA table_info(groups_shared_locations)'))
        .map((row) => row['name'])
        .toSet();
    if (!locationColumns.contains('expires_at'))
      await db.execute('ALTER TABLE groups_shared_locations ADD COLUMN expires_at INTEGER');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_messages (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL, author_id TEXT NOT NULL,
      author_name TEXT NOT NULL, body TEXT NOT NULL, translation TEXT,
      created_at INTEGER NOT NULL, synced INTEGER NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_guide_requests (
      id TEXT PRIMARY KEY, guide_id TEXT NOT NULL, requester_id TEXT NOT NULL,
      destination TEXT NOT NULL, starts_at INTEGER NOT NULL, group_size INTEGER NOT NULL,
      requirements TEXT NOT NULL, status TEXT NOT NULL, proposed_at INTEGER,
      decision_message TEXT NOT NULL DEFAULT '', updated_at INTEGER, created_at INTEGER NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_guide_feedback (
      id TEXT PRIMARY KEY, guide_id TEXT NOT NULL, request_id TEXT NOT NULL,
      user_id TEXT NOT NULL, category TEXT NOT NULL, review TEXT NOT NULL,
      relevant INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'pending', moderator_id TEXT,
      moderation_reason TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL, UNIQUE(request_id, user_id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_saved_guides (
      id TEXT PRIMARY KEY, user_id TEXT NOT NULL, guide_id TEXT NOT NULL,
      created_at INTEGER NOT NULL, UNIQUE(user_id, guide_id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_notifications (
      id TEXT PRIMARY KEY, user_id TEXT NOT NULL, type TEXT NOT NULL,
      title TEXT NOT NULL, body TEXT NOT NULL, group_id TEXT, read INTEGER NOT NULL,
      created_at INTEGER NOT NULL, UNIQUE(user_id, id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_guides (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, bio TEXT NOT NULL, destination TEXT NOT NULL,
      languages TEXT NOT NULL, specialties TEXT NOT NULL, qualifications TEXT NOT NULL,
      availability TEXT NOT NULL, experience_years INTEGER, accessibility TEXT NOT NULL,
      travel_styles TEXT NOT NULL, verified INTEGER NOT NULL, status TEXT NOT NULL,
      active INTEGER NOT NULL, data_source TEXT NOT NULL, verification_reason TEXT NOT NULL,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS groups_guide_verification_history (
      id TEXT PRIMARY KEY, guide_id TEXT NOT NULL, actor_id TEXT NOT NULL,
      status TEXT NOT NULL, reason TEXT NOT NULL, created_at INTEGER NOT NULL)''');
    final requestColumns = (await db.rawQuery('PRAGMA table_info(groups_guide_requests)'))
        .map((row) => row['name'])
        .toSet();
    if (!requestColumns.contains('decision_message'))
      await db.execute("ALTER TABLE groups_guide_requests ADD COLUMN decision_message TEXT NOT NULL DEFAULT ''");
    if (!requestColumns.contains('updated_at'))
      await db.execute('ALTER TABLE groups_guide_requests ADD COLUMN updated_at INTEGER');
    final feedbackColumns = (await db.rawQuery('PRAGMA table_info(groups_guide_feedback)'))
        .map((row) => row['name'])
        .toSet();
    if (!feedbackColumns.contains('status'))
      await db.execute("ALTER TABLE groups_guide_feedback ADD COLUMN status TEXT NOT NULL DEFAULT 'pending'");
    if (!feedbackColumns.contains('moderator_id'))
      await db.execute('ALTER TABLE groups_guide_feedback ADD COLUMN moderator_id TEXT');
    if (!feedbackColumns.contains('moderation_reason'))
      await db.execute("ALTER TABLE groups_guide_feedback ADD COLUMN moderation_reason TEXT NOT NULL DEFAULT ''");
    for (final statement in [
      'CREATE INDEX IF NOT EXISTS groups_members_user ON groups_members(user_id, status)',
      'CREATE INDEX IF NOT EXISTS groups_members_group ON groups_members(group_id, status)',
      'CREATE INDEX IF NOT EXISTS groups_points_group ON groups_meeting_points(group_id)',
      'CREATE INDEX IF NOT EXISTS groups_polls_group ON groups_polls(group_id, created_at)',
      'CREATE INDEX IF NOT EXISTS groups_locations_group ON groups_shared_locations(group_id, sharing)',
      'CREATE INDEX IF NOT EXISTS groups_messages_group ON groups_messages(group_id, created_at)',
    ]) {
      await db.execute(statement);
    }
  }

  TravelGroup _group(Map<String, Object?> r) => TravelGroup(
    id: r['id']! as String,
    ownerId: r['owner_id']! as String,
    name: r['name']! as String,
    description: r['description']! as String,
    destination: r['destination']! as String,
    startDate: _date(r['start_at']),
    endDate: _date(r['end_at']),
    maxMembers: r['max_members']! as int,
    visibility: GroupVisibility.values.byName(r['visibility']! as String),
    status: GroupStatus.values.byName(r['status']! as String),
    coverImage: r['cover_image'] as String?,
    createdAt: _requiredDate(r['created_at']),
  );

  GroupMember _member(Map<String, Object?> r) => GroupMember(
    id: r['id']! as String,
    groupId: r['group_id']! as String,
    userId: r['user_id']! as String,
    displayName: r['display_name']! as String,
    role: GroupMemberRole.values.byName(r['role']! as String),
    status: MembershipStatus.values.byName(r['status']! as String),
    joinedAt: _requiredDate(r['joined_at']),
  );

  MeetingPoint _point(Map<String, Object?> r) => MeetingPoint(
    id: r['id']! as String,
    groupId: r['group_id']! as String,
    creatorId: r['creator_id']! as String,
    name: r['name']! as String,
    description: r['description']! as String,
    latitude: (r['latitude']! as num).toDouble(),
    longitude: (r['longitude']! as num).toDouble(),
    address: r['address']! as String,
    at: _date(r['at']),
    status: r['status']! as String,
  );

  Future<List<TravelGroup>> groupsFor(String userId) async {
    await _ready;
    final rows = await _db.rawQuery(
      '''SELECT DISTINCT g.* FROM groups_groups g
      LEFT JOIN groups_members m ON m.group_id = g.id
      WHERE g.visibility = ? OR g.owner_id = ? OR (m.user_id = ? AND m.status IN (?, ?))
      ORDER BY g.created_at DESC''',
      ['public', userId, userId, 'active', 'requested'],
    );
    return rows.map(_group).toList(growable: false);
  }

  Future<List<TravelGroup>> publicGroups({String query = ''}) async {
    await _ready;
    final q = query.trim().toLowerCase();
    final rows = await _db.query(
      'groups_groups',
      where: q.isEmpty ? 'visibility = ?' : 'visibility = ? AND (lower(name) LIKE ? OR lower(destination) LIKE ?)',
      whereArgs: q.isEmpty ? ['public'] : ['public', '%$q%', '%$q%'],
      orderBy: 'created_at DESC',
    );
    return rows.map(_group).toList(growable: false);
  }

  Future<TravelGroup?> groupById(String id) async {
    await _ready;
    final rows = await _db.query('groups_groups', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : _group(rows.single);
  }

  Future<GroupMember?> member(String groupId, String userId) async {
    await _ready;
    final rows = await _db.query(
      'groups_members',
      where: 'group_id = ? AND user_id = ?',
      whereArgs: [groupId, userId],
      limit: 1,
    );
    return rows.isEmpty ? null : _member(rows.single);
  }

  Future<List<GroupMember>> members(String groupId) async {
    await _ready;
    final rows = await _db.query(
      'groups_members',
      where: 'group_id = ? AND status = ?',
      whereArgs: [groupId, 'active'],
      orderBy: 'role, joined_at',
    );
    return rows.map(_member).toList(growable: false);
  }

  Future<bool> _canManage(String groupId, String userId) async {
    final m = await member(groupId, userId);
    return m != null &&
        m.status == MembershipStatus.active &&
        (m.role == GroupMemberRole.owner || m.role == GroupMemberRole.admin);
  }

  Future<TravelGroup> createGroup({
    required String ownerId,
    required String ownerName,
    required String name,
    required String description,
    required String destination,
    DateTime? startDate,
    DateTime? endDate,
    int maxMembers = 20,
    GroupVisibility visibility = GroupVisibility.public,
  }) async {
    await _ready;
    final clean = name.trim();
    if (clean.length < 2) throw const GroupsRepositoryException('Give your group a name.');
    if (maxMembers < 2 || maxMembers > 500)
      throw const GroupsRepositoryException('Member limit must be between 2 and 500.');
    final now = DateTime.now();
    final group = TravelGroup(
      id: _id('group'),
      ownerId: ownerId,
      name: clean,
      description: description.trim(),
      destination: destination.trim(),
      startDate: startDate,
      endDate: endDate,
      maxMembers: maxMembers,
      visibility: visibility,
      status: GroupStatus.planning,
      createdAt: now,
    );
    await _db.transaction((tx) async {
      await tx.insert('groups_groups', _groupValues(group));
      await tx.insert('groups_members', {
        'id': _id('member'),
        'group_id': group.id,
        'user_id': ownerId,
        'display_name': ownerName,
        'role': 'owner',
        'status': 'active',
        'joined_at': _stamp(now),
      });
    });
    notifyListeners();
    return group;
  }

  Map<String, Object?> _groupValues(TravelGroup g) => {
    'id': g.id,
    'owner_id': g.ownerId,
    'name': g.name,
    'description': g.description,
    'destination': g.destination,
    'start_at': g.startDate == null ? null : _stamp(g.startDate!),
    'end_at': g.endDate == null ? null : _stamp(g.endDate!),
    'max_members': g.maxMembers,
    'visibility': g.visibility.name,
    'status': g.status.name,
    'cover_image': g.coverImage,
    'created_at': _stamp(g.createdAt),
  };

  Future<void> updateGroup(TravelGroup group, {required String actorId}) async {
    await _ready;
    final stored = await groupById(group.id);
    if (stored == null) throw const GroupsRepositoryException('This group no longer exists.');
    if (!await _canManage(group.id, actorId))
      throw const GroupsRepositoryException('Only a group admin can edit this group.');
    if (group.name.trim().length < 2) throw const GroupsRepositoryException('Give your group a name.');
    if (group.maxMembers < 2 || group.maxMembers > 500)
      throw const GroupsRepositoryException('Member limit must be between 2 and 500.');
    final active = await _activeCount(group.id);
    if (group.maxMembers < active)
      throw GroupsRepositoryException('The group already has $active members; the limit cannot be lower.');
    if (group.startDate != null && group.endDate != null && group.endDate!.isBefore(group.startDate!))
      throw const GroupsRepositoryException('The end date must be after the start date.');
    // Owner and creation time are never changed by an edit.
    final values = _groupValues(group)
      ..['owner_id'] = stored.ownerId
      ..['created_at'] = _stamp(stored.createdAt)
      ..['name'] = group.name.trim()
      ..['description'] = group.description.trim()
      ..['destination'] = group.destination.trim();
    await _db.update('groups_groups', values, where: 'id = ?', whereArgs: [group.id]);
    notifyListeners();
  }

  Future<int> _activeCount(String groupId, [DatabaseExecutor? executor]) async =>
      Sqflite.firstIntValue(
        await (executor ?? _db).rawQuery('SELECT COUNT(*) FROM groups_members WHERE group_id = ? AND status = ?', [
          groupId,
          'active',
        ]),
      ) ??
      0;

  /// Removes a group and every row that belongs to it (polls with their
  /// options and votes, invitations, points, locations, messages, notifications).
  static Future<void> _deleteGroupRows(DatabaseExecutor tx, String groupId) async {
    final polls = await tx.query('groups_polls', columns: ['id'], where: 'group_id = ?', whereArgs: [groupId]);
    for (final poll in polls) {
      await tx.delete('groups_poll_votes', where: 'poll_id = ?', whereArgs: [poll['id']]);
      await tx.delete('groups_poll_options', where: 'poll_id = ?', whereArgs: [poll['id']]);
    }
    for (final table in [
      'groups_members',
      'groups_meeting_points',
      'groups_polls',
      'groups_invitations',
      'groups_shared_locations',
      'groups_messages',
      'groups_notifications',
    ]) {
      await tx.delete(table, where: 'group_id = ?', whereArgs: [groupId]);
    }
    await tx.delete('groups_groups', where: 'id = ?', whereArgs: [groupId]);
  }

  Future<void> deleteGroup(String groupId, {required String actorId}) async {
    await _ready;
    final g = await groupById(groupId);
    if (g == null) return;
    if (g.ownerId != actorId) throw const GroupsRepositoryException('Only the group owner can delete it.');
    await _db.transaction((tx) => _deleteGroupRows(tx, groupId));
    notifyListeners();
  }

  Future<void> _notify(
    DatabaseExecutor executor, {
    required String userId,
    required String type,
    required String title,
    required String body,
    String? groupId,
  }) => executor.insert('groups_notifications', {
    'id': _id('notification'),
    'user_id': userId,
    'type': type,
    'title': title,
    'body': body,
    'group_id': groupId,
    'read': 0,
    'created_at': _stamp(DateTime.now()),
  }, conflictAlgorithm: ConflictAlgorithm.ignore);

  /// Owners and admins of a group (active), for notifications.
  Future<List<String>> _managers(String groupId) async => [
    for (final r in await _db.query(
      'groups_members',
      columns: ['user_id'],
      where: 'group_id = ? AND status = ? AND role IN (?, ?)',
      whereArgs: [groupId, 'active', 'owner', 'admin'],
    ))
      r['user_id']! as String,
  ];

  /// Membership requests waiting for a decision (managers only).
  Future<List<GroupMember>> pendingRequests(String groupId, {required String actorId}) async {
    await _ready;
    if (!await _canManage(groupId, actorId))
      throw const GroupsRepositoryException('Only a group admin can see membership requests.');
    final rows = await _db.query(
      'groups_members',
      where: 'group_id = ? AND status = ?',
      whereArgs: [groupId, MembershipStatus.requested.name],
      orderBy: 'joined_at',
    );
    return rows.map(_member).toList(growable: false);
  }

  Future<void> join(
    String groupId, {
    required String userId,
    required String displayName,
    bool viaInvitation = false,
  }) async {
    await _ready;
    final group = await groupById(groupId);
    if (group == null) throw const GroupsRepositoryException('This group no longer exists.');
    final existing = await member(groupId, userId);
    if (existing?.status == MembershipStatus.active) return;
    final status = group.visibility == GroupVisibility.public || viaInvitation
        ? MembershipStatus.active
        : MembershipStatus.requested;
    // A request already waiting is not sent twice.
    if (existing?.status == MembershipStatus.requested && status == MembershipStatus.requested) return;
    if (status == MembershipStatus.active && await _activeCount(groupId) >= group.maxMembers) {
      throw const GroupsRepositoryException('This group has reached its member limit.');
    }
    final name = displayName.trim().isEmpty ? 'Traveller' : displayName.trim();
    // Read before the transaction: sqflite deadlocks on `_db` calls inside one.
    final managers = await _managers(groupId);
    await _db.transaction((tx) async {
      await tx.insert('groups_members', {
        'id': existing?.id ?? _id('member'),
        'group_id': groupId,
        'user_id': userId,
        'display_name': name,
        'role': 'member',
        'status': status.name,
        'joined_at': _stamp(DateTime.now()),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      for (final manager in managers) {
        if (manager == userId) continue;
        await _notify(
          tx,
          userId: manager,
          type: status == MembershipStatus.requested ? 'membership_request' : 'member_joined',
          title: status == MembershipStatus.requested ? 'Request to join ${group.name}' : 'New member in ${group.name}',
          body: status == MembershipStatus.requested ? '$name asked to join.' : '$name joined the group.',
          groupId: groupId,
        );
      }
    });
    notifyListeners();
  }

  Future<void> leave(String groupId, {required String userId}) async {
    await _ready;
    final m = await member(groupId, userId);
    if (m?.role == GroupMemberRole.owner)
      throw const GroupsRepositoryException('Transfer ownership before leaving the group.');
    await _db.delete('groups_members', where: 'group_id = ? AND user_id = ?', whereArgs: [groupId, userId]);
    notifyListeners();
  }

  Future<void> decideMembership(String groupId, String userId, {required String actorId, required bool accept}) async {
    await _ready;
    if (!await _canManage(groupId, actorId))
      throw const GroupsRepositoryException('Only a group admin can manage requests.');
    final request = await member(groupId, userId);
    if (request == null || request.status != MembershipStatus.requested)
      throw const GroupsRepositoryException('There is no pending request from this traveller.');
    final group = await groupById(groupId);
    if (group == null) throw const GroupsRepositoryException('This group no longer exists.');
    if (accept && await _activeCount(groupId) >= group.maxMembers)
      throw const GroupsRepositoryException('This group has reached its member limit.');
    await _db.transaction((tx) async {
      await tx.update(
        'groups_members',
        {'status': accept ? 'active' : 'declined'},
        where: 'group_id = ? AND user_id = ?',
        whereArgs: [groupId, userId],
      );
      await _notify(
        tx,
        userId: userId,
        type: 'membership_decision',
        title: accept ? 'Welcome to ${group.name}' : 'Request to ${group.name}',
        body: accept ? 'Your request to join was accepted.' : 'Your request to join was declined.',
        groupId: groupId,
      );
    });
    notifyListeners();
  }

  Future<void> setRole(String groupId, String userId, GroupMemberRole role, {required String actorId}) async {
    await _ready;
    if (!await _canManage(groupId, actorId))
      throw const GroupsRepositoryException('Only a group admin can assign roles.');
    if (role == GroupMemberRole.owner)
      throw const GroupsRepositoryException('Ownership transfer is not available here.');
    final target = await member(groupId, userId);
    if (target == null || target.status != MembershipStatus.active)
      throw const GroupsRepositoryException('Only active members can be given a role.');
    if (target.role == GroupMemberRole.owner) throw const GroupsRepositoryException('The owner keeps the owner role.');
    await _db.update(
      'groups_members',
      {'role': role.name},
      where: 'group_id = ? AND user_id = ?',
      whereArgs: [groupId, userId],
    );
    notifyListeners();
  }

  Future<void> removeMember(String groupId, String userId, {required String actorId}) async {
    await _ready;
    if (!await _canManage(groupId, actorId))
      throw const GroupsRepositoryException('Only a group admin can remove members.');
    await _db.delete(
      'groups_members',
      where: 'group_id = ? AND user_id = ? AND role != ?',
      whereArgs: [groupId, userId, 'owner'],
    );
    notifyListeners();
  }

  Future<List<MeetingPoint>> meetingPoints(String groupId, {required String viewerId}) async {
    await _ready;
    if (await member(groupId, viewerId) case final m? when m.status == MembershipStatus.active) {
      final rows = await _db.query(
        'groups_meeting_points',
        where: 'group_id = ?',
        whereArgs: [groupId],
        orderBy: 'at IS NULL, at',
      );
      return rows.map(_point).toList(growable: false);
    }
    throw const GroupsRepositoryException('Join this group to see its meeting points.');
  }

  Future<MeetingPoint> createMeetingPoint(MeetingPoint point, {required String actorId}) async {
    await _ready;
    if (!await _canManage(point.groupId, actorId))
      throw const GroupsRepositoryException('Only a group admin can add meeting points.');
    if (point.name.trim().isEmpty) throw const GroupsRepositoryException('Give the meeting point a name.');
    if (!isValidCoordinate(point.latitude, point.longitude))
      throw const GroupsRepositoryException('Enter a real latitude (−90 to 90) and longitude (−180 to 180).');
    await _db.insert('groups_meeting_points', _pointValues(point));
    notifyListeners();
    return point;
  }

  Map<String, Object?> _pointValues(MeetingPoint p) => {
    'id': p.id,
    'group_id': p.groupId,
    'creator_id': p.creatorId,
    'name': p.name,
    'description': p.description,
    'latitude': p.latitude,
    'longitude': p.longitude,
    'address': p.address,
    'at': p.at == null ? null : _stamp(p.at!),
    'status': p.status,
  };

  Future<void> deleteMeetingPoint(String id, {required String actorId}) async {
    await _ready;
    final rows = await _db.query('groups_meeting_points', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return;
    final p = _point(rows.single);
    if (p.creatorId != actorId && !await _canManage(p.groupId, actorId))
      throw const GroupsRepositoryException('You cannot delete this meeting point.');
    await _db.delete('groups_meeting_points', where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  Future<List<GroupPoll>> polls(String groupId, {required String viewerId}) async {
    await _ready;
    if ((await member(groupId, viewerId))?.status != MembershipStatus.active)
      throw const GroupsRepositoryException('Join this group to see its polls.');
    final rows = await _db.query(
      'groups_polls',
      where: 'group_id = ?',
      whereArgs: [groupId],
      orderBy: 'created_at DESC',
    );
    final result = <GroupPoll>[];
    for (final row in rows) {
      final id = row['id']! as String;
      final options = (await _db.query('groups_poll_options', where: 'poll_id = ?', whereArgs: [id]))
          .map((r) => PollOption(id: r['id']! as String, pollId: id, label: r['label']! as String))
          .toList(growable: false);
      final voteRows = await _db.rawQuery(
        'SELECT option_id, COUNT(*) AS count FROM groups_poll_votes WHERE poll_id = ? GROUP BY option_id',
        [id],
      );
      result.add(
        GroupPoll(
          id: id,
          groupId: groupId,
          creatorId: row['creator_id']! as String,
          question: row['question']! as String,
          multipleChoice: row['multiple_choice'] == 1,
          expiresAt: _date(row['expires_at']),
          closedAt: _date(row['closed_at']),
          createdAt: _requiredDate(row['created_at']),
          options: options,
          votes: {for (final r in voteRows) r['option_id']! as String: r['count']! as int},
        ),
      );
    }
    return result;
  }

  Future<GroupPoll> createPoll({
    required String groupId,
    required String creatorId,
    required String question,
    required List<String> options,
    bool multipleChoice = false,
    DateTime? expiresAt,
  }) async {
    await _ready;
    if (!await _canManage(groupId, creatorId))
      throw const GroupsRepositoryException('Only a group admin can create polls.');
    final labels = options.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (question.trim().isEmpty || labels.length < 2)
      throw const GroupsRepositoryException('Add a question and at least two options.');
    if (labels.map((l) => l.toLowerCase()).toSet().length != labels.length)
      throw const GroupsRepositoryException('Each option must be different.');
    if (expiresAt != null && !expiresAt.isAfter(DateTime.now()))
      throw const GroupsRepositoryException('The poll must end in the future.');
    final recipients = [
      for (final m in await members(groupId))
        if (m.userId != creatorId) m.userId,
    ];
    final groupName = (await groupById(groupId))?.name ?? 'your group';
    final now = DateTime.now();
    final poll = GroupPoll(
      id: _id('poll'),
      groupId: groupId,
      creatorId: creatorId,
      question: question.trim(),
      multipleChoice: multipleChoice,
      expiresAt: expiresAt,
      closedAt: null,
      createdAt: now,
      options: [for (final label in labels) PollOption(id: _id('option'), pollId: '', label: label)],
      votes: const {},
    );
    await _db.transaction((tx) async {
      await tx.insert('groups_polls', {
        'id': poll.id,
        'group_id': groupId,
        'creator_id': creatorId,
        'question': poll.question,
        'multiple_choice': multipleChoice ? 1 : 0,
        'expires_at': expiresAt == null ? null : _stamp(expiresAt),
        'created_at': _stamp(now),
      });
      for (final option in poll.options)
        await tx.insert('groups_poll_options', {'id': option.id, 'poll_id': poll.id, 'label': option.label});
      for (final userId in recipients) {
        await _notify(
          tx,
          userId: userId,
          type: 'poll',
          title: 'New poll in $groupName',
          body: poll.question,
          groupId: groupId,
        );
      }
    });
    notifyListeners();
    return poll;
  }

  Future<void> vote(String pollId, List<String> optionIds, {required String userId}) async {
    await _ready;
    final rows = await _db.query('groups_polls', where: 'id = ?', whereArgs: [pollId], limit: 1);
    if (rows.isEmpty) throw const GroupsRepositoryException('This poll no longer exists.');
    if (rows.single['closed_at'] != null) throw const GroupsRepositoryException('This poll is closed.');
    final expiresAt = _date(rows.single['expires_at']);
    if (expiresAt != null && !expiresAt.isAfter(DateTime.now()))
      throw const GroupsRepositoryException('This poll has ended.');
    final groupId = rows.single['group_id']! as String;
    if ((await member(groupId, userId))?.status != MembershipStatus.active)
      throw const GroupsRepositoryException('Only group members can vote.');
    final multiple = rows.single['multiple_choice'] == 1;
    final selected = optionIds.toSet().toList();
    if (selected.isEmpty || (!multiple && selected.length > 1))
      throw const GroupsRepositoryException('Choose a valid poll option.');
    // Every chosen option must belong to this poll.
    final valid = {
      for (final r in await _db.query(
        'groups_poll_options',
        columns: ['id'],
        where: 'poll_id = ?',
        whereArgs: [pollId],
      ))
        r['id']! as String,
    };
    if (!selected.every(valid.contains)) throw const GroupsRepositoryException('Choose a valid poll option.');
    await _db.transaction((tx) async {
      await tx.delete('groups_poll_votes', where: 'poll_id = ? AND user_id = ?', whereArgs: [pollId, userId]);
      for (final optionId in selected)
        await tx.insert('groups_poll_votes', {
          'id': _id('vote'),
          'poll_id': pollId,
          'option_id': optionId,
          'user_id': userId,
          'created_at': _stamp(DateTime.now()),
        });
    });
    notifyListeners();
  }

  /// The options this traveller chose in a poll (empty when they haven't voted).
  Future<Set<String>> myVotes(String pollId, {required String userId}) async {
    await _ready;
    final rows = await _db.query(
      'groups_poll_votes',
      columns: ['option_id'],
      where: 'poll_id = ? AND user_id = ?',
      whereArgs: [pollId, userId],
    );
    return {for (final r in rows) r['option_id']! as String};
  }

  /// Closes a poll early (its creator or a group admin).
  Future<void> closePoll(String pollId, {required String actorId}) async {
    await _ready;
    final rows = await _db.query('groups_polls', where: 'id = ?', whereArgs: [pollId], limit: 1);
    if (rows.isEmpty) throw const GroupsRepositoryException('This poll no longer exists.');
    final groupId = rows.single['group_id']! as String;
    if (rows.single['creator_id'] != actorId && !await _canManage(groupId, actorId))
      throw const GroupsRepositoryException('Only the poll creator or a group admin can close it.');
    if (rows.single['closed_at'] != null) return;
    await _db.update('groups_polls', {'closed_at': _stamp(DateTime.now())}, where: 'id = ?', whereArgs: [pollId]);
    notifyListeners();
  }

  Future<GroupInvitation> createInvitation(
    String groupId, {
    required String creatorId,
    Duration validFor = const Duration(days: 7),
  }) async {
    await _ready;
    if (!await _canManage(groupId, creatorId))
      throw const GroupsRepositoryException('Only a group admin can create invitations.');
    final random = Random.secure();
    final token = List.generate(24, (_) => 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[random.nextInt(32)]).join();
    final invitation = GroupInvitation(
      id: _id('invite'),
      groupId: groupId,
      creatorId: creatorId,
      token: token,
      expiresAt: DateTime.now().add(validFor),
      revokedAt: null,
    );
    await _db.insert('groups_invitations', {
      'id': invitation.id,
      'group_id': groupId,
      'creator_id': creatorId,
      'token': token,
      'expires_at': _stamp(invitation.expiresAt),
    });
    notifyListeners();
    return invitation;
  }

  Future<TravelGroup> joinWithToken(String token, {required String userId, required String displayName}) async {
    await _ready;
    final rows = await _db.query(
      'groups_invitations',
      where: 'token = ? AND revoked_at IS NULL',
      whereArgs: [token.trim().toUpperCase()],
      limit: 1,
    );
    if (rows.isEmpty && remoteJoin != null) {
      // Made on another phone: the server checks the code and adds this person.
      final groupId = await remoteJoin!(token.trim().toUpperCase(), displayName);
      final joined = await groupById(groupId);
      if (joined == null) throw const GroupsRepositoryException('Joined. The group appears after the next sync.');
      notifyListeners();
      return joined;
    }
    if (rows.isEmpty || _requiredDate(rows.single['expires_at']).isBefore(DateTime.now()))
      throw const GroupsRepositoryException('This invitation is expired or revoked.');
    final group = await groupById(rows.single['group_id']! as String);
    if (group == null) throw const GroupsRepositoryException('This group no longer exists.');
    await join(group.id, userId: userId, displayName: displayName, viaInvitation: true);
    return group;
  }

  Future<void> revokeInvitation(String invitationId, {required String actorId}) async {
    await _ready;
    final rows = await _db.query('groups_invitations', where: 'id = ?', whereArgs: [invitationId], limit: 1);
    if (rows.isEmpty) return;
    if (!await _canManage(rows.single['group_id']! as String, actorId))
      throw const GroupsRepositoryException('Only a group admin can revoke invitations.');
    await _db.update(
      'groups_invitations',
      {'revoked_at': _stamp(DateTime.now())},
      where: 'id = ?',
      whereArgs: [invitationId],
    );
    notifyListeners();
  }

  Future<List<GroupInvitation>> invitations(String groupId, {required String actorId}) async {
    await _ready;
    if (!await _canManage(groupId, actorId))
      throw const GroupsRepositoryException('Only a group admin can view invitations.');
    final rows = await _db.query(
      'groups_invitations',
      where: 'group_id = ?',
      whereArgs: [groupId],
      orderBy: 'expires_at DESC',
    );
    return [
      for (final r in rows)
        GroupInvitation(
          id: r['id']! as String,
          groupId: groupId,
          creatorId: r['creator_id']! as String,
          token: r['token']! as String,
          expiresAt: _requiredDate(r['expires_at']),
          revokedAt: _date(r['revoked_at']),
        ),
    ];
  }

  Future<List<SharedLocation>> sharedLocations(String groupId, {required String viewerId}) async {
    await _ready;
    if ((await member(groupId, viewerId))?.status != MembershipStatus.active)
      throw const GroupsRepositoryException('Only group members can see shared locations.');
    final rows = await _db.query(
      'groups_shared_locations',
      where: 'group_id = ? AND sharing = 1 AND (expires_at IS NULL OR expires_at > ?)',
      whereArgs: [groupId, _stamp(DateTime.now())],
      orderBy: 'updated_at DESC',
    );
    return [
      for (final r in rows)
        SharedLocation(
          id: r['id']! as String,
          groupId: groupId,
          userId: r['user_id']! as String,
          displayName: r['display_name']! as String,
          latitude: (r['latitude']! as num).toDouble(),
          longitude: (r['longitude']! as num).toDouble(),
          updatedAt: _requiredDate(r['updated_at']),
          sharing: true,
          expiresAt: _date(r['expires_at']),
        ),
    ];
  }

  Future<void> upsertSharedLocation(SharedLocation location) async {
    await _ready;
    if ((await member(location.groupId, location.userId))?.status != MembershipStatus.active)
      throw const GroupsRepositoryException('Join the group before sharing your location.');
    await _db.insert('groups_shared_locations', {
      'id': location.id,
      'group_id': location.groupId,
      'user_id': location.userId,
      'display_name': location.displayName,
      'latitude': location.latitude,
      'longitude': location.longitude,
      'updated_at': _stamp(location.updatedAt),
      'sharing': location.sharing ? 1 : 0,
      'expires_at': location.expiresAt == null ? null : _stamp(location.expiresAt!),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    notifyListeners();
  }

  /// Meeting points with a time still ahead, in groups this person is an
  /// active member of (for reminders): the point, its group's name.
  Future<List<(MeetingPoint, String)>> upcomingMeetings(String userId) async {
    await _ready;
    final rows = await _db.rawQuery(
      '''SELECT p.*, g.name AS group_name FROM groups_meeting_points p
         JOIN groups_members m ON m.group_id = p.group_id AND m.user_id = ? AND m.status = 'active'
         JOIN groups_groups g ON g.id = p.group_id
         WHERE p.at IS NOT NULL AND p.at > ? ORDER BY p.at LIMIT 40''',
      [userId, _stamp(DateTime.now())],
    );
    return [
      for (final r in rows)
        (
          MeetingPoint(
            id: r['id']! as String,
            groupId: r['group_id']! as String,
            creatorId: r['creator_id']! as String,
            name: r['name']! as String,
            description: r['description']! as String,
            latitude: (r['latitude']! as num).toDouble(),
            longitude: (r['longitude']! as num).toDouble(),
            address: r['address']! as String,
            at: _date(r['at']),
            status: r['status']! as String,
          ),
          r['group_name']! as String,
        ),
    ];
  }

  /// This person's positions still being shared (for automatic updates).
  Future<List<SharedLocation>> mySharing(String userId) async {
    await _ready;
    final rows = await _db.query(
      'groups_shared_locations',
      where: 'user_id = ? AND sharing = 1 AND (expires_at IS NULL OR expires_at > ?)',
      whereArgs: [userId, _stamp(DateTime.now())],
    );
    return [
      for (final r in rows)
        SharedLocation(
          id: r['id']! as String,
          groupId: r['group_id']! as String,
          userId: userId,
          displayName: r['display_name']! as String,
          latitude: (r['latitude']! as num).toDouble(),
          longitude: (r['longitude']! as num).toDouble(),
          updatedAt: _requiredDate(r['updated_at']),
          sharing: true,
          expiresAt: _date(r['expires_at']),
        ),
    ];
  }

  Future<void> stopSharing(String groupId, String userId) async {
    await _ready;
    await _db.update(
      'groups_shared_locations',
      {'sharing': 0, 'updated_at': _stamp(DateTime.now())},
      where: 'group_id = ? AND user_id = ?',
      whereArgs: [groupId, userId],
    );
    notifyListeners();
  }

  Future<List<GroupNotification>> notifications(String userId, {bool unreadOnly = false}) async {
    await _ready;
    final rows = await _db.query(
      'groups_notifications',
      where: unreadOnly ? 'user_id = ? AND read = 0' : 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC',
    );
    return rows
        .map(
          (r) => GroupNotification(
            id: r['id']! as String,
            userId: r['user_id']! as String,
            type: r['type']! as String,
            title: r['title']! as String,
            body: r['body']! as String,
            groupId: r['group_id'] as String?,
            read: r['read']! as int == 1,
            createdAt: _requiredDate(r['created_at']),
          ),
        )
        .toList(growable: false);
  }

  Future<void> addNotification(GroupNotification notification) async {
    await _ready;
    await _db.insert('groups_notifications', {
      'id': notification.id,
      'user_id': notification.userId,
      'type': notification.type,
      'title': notification.title,
      'body': notification.body,
      'group_id': notification.groupId,
      'read': notification.read ? 1 : 0,
      'created_at': _stamp(notification.createdAt),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    notifyListeners();
  }

  Future<void> markNotificationRead(String userId, String id) async {
    await _ready;
    await _db.update('groups_notifications', {'read': 1}, where: 'id = ? AND user_id = ?', whereArgs: [id, userId]);
    notifyListeners();
  }

  Future<void> markAllNotificationsRead(String userId) async {
    await _ready;
    await _db.update('groups_notifications', {'read': 1}, where: 'user_id = ?', whereArgs: [userId]);
    notifyListeners();
  }

  Future<List<GroupMessage>> messages(String groupId, {required String viewerId, int limit = 50}) async {
    await _ready;
    if ((await member(groupId, viewerId))?.status != MembershipStatus.active) {
      throw const GroupsRepositoryException('Join this group to see messages.');
    }
    final rows = await _db.query(
      'groups_messages',
      where: 'group_id = ?',
      whereArgs: [groupId],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows
        .map(
          (r) => GroupMessage(
            id: r['id']! as String,
            groupId: r['group_id']! as String,
            authorId: r['author_id']! as String,
            authorName: r['author_name']! as String,
            body: r['body']! as String,
            translation: r['translation'] as String?,
            createdAt: _requiredDate(r['created_at']),
            synced: r['synced']! as int == 1,
          ),
        )
        .toList()
        .reversed
        .toList(growable: false);
  }

  Future<GroupMessage> sendMessage(GroupMessage message) async {
    await _ready;
    if ((await member(message.groupId, message.authorId))?.status != MembershipStatus.active) {
      throw const GroupsRepositoryException('Join this group before sending messages.');
    }
    if (message.body.trim().isEmpty || message.body.length > 4000)
      throw const GroupsRepositoryException('Message must be between 1 and 4000 characters.');
    await _db.insert('groups_messages', {
      'id': message.id,
      'group_id': message.groupId,
      'author_id': message.authorId,
      'author_name': message.authorName,
      'body': message.body.trim(),
      'translation': message.translation,
      'created_at': _stamp(message.createdAt),
      'synced': message.synced ? 1 : 0,
    });
    notifyListeners();
    return message;
  }

  Future<GuideRequest> createGuideRequest({
    required String guideId,
    required String requesterId,
    required String destination,
    required DateTime startsAt,
    required int groupSize,
    required String requirements,
  }) async {
    await _ready;
    if (groupSize < 1 || groupSize > 100)
      throw const GroupsRepositoryException('Group size must be between 1 and 100.');
    if (startsAt.isBefore(DateTime.now())) throw const GroupsRepositoryException('Choose a future date and time.');
    if (requirements.length > 2000) throw const GroupsRepositoryException('Keep requirements under 2000 characters.');
    // Requests go only to active, verified guides in the catalogue.
    if (await guideById(guideId) == null)
      throw const GroupsRepositoryException('This guide is not available for requests.');
    if (await _hasOpenRequest(guideId, requesterId))
      throw const GroupsRepositoryException(
        'You already have an open request with this guide. Edit or cancel it instead.',
      );
    final request = GuideRequest(
      id: _id('guide-request'),
      guideId: guideId,
      requesterId: requesterId,
      destination: destination.trim(),
      startsAt: startsAt,
      groupSize: groupSize,
      requirements: requirements.trim(),
      status: GuideRequestStatus.pending,
      createdAt: DateTime.now(),
    );
    await _db.insert('groups_guide_requests', {
      'id': request.id,
      'guide_id': request.guideId,
      'requester_id': request.requesterId,
      'destination': request.destination,
      'starts_at': _stamp(request.startsAt),
      'group_size': request.groupSize,
      'requirements': request.requirements,
      'status': request.status.name,
      'decision_message': '',
      'created_at': _stamp(request.createdAt),
    });
    notifyListeners();
    return request;
  }

  static const _openRequestStatuses = ['pending', 'accepted', 'proposed', 'alternativeAccepted'];

  Future<bool> _hasOpenRequest(String guideId, String requesterId, {String? exceptId}) async {
    final rows = await _db.query(
      'groups_guide_requests',
      columns: ['id'],
      where:
          'guide_id = ? AND requester_id = ? AND status IN (${List.filled(_openRequestStatuses.length, '?').join(', ')})${exceptId == null ? '' : ' AND id != ?'}',
      whereArgs: [guideId, requesterId, ..._openRequestStatuses, ?exceptId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// The requester changes a request the guide has not answered yet.
  Future<void> updateGuideRequest(
    String id, {
    required String requesterId,
    required DateTime startsAt,
    required int groupSize,
    required String requirements,
  }) async {
    await _ready;
    if (groupSize < 1 || groupSize > 100)
      throw const GroupsRepositoryException('Group size must be between 1 and 100.');
    if (startsAt.isBefore(DateTime.now())) throw const GroupsRepositoryException('Choose a future date and time.');
    if (requirements.length > 2000) throw const GroupsRepositoryException('Keep requirements under 2000 characters.');
    final count = await _db.update(
      'groups_guide_requests',
      {
        'starts_at': _stamp(startsAt),
        'group_size': groupSize,
        'requirements': requirements.trim(),
        'updated_at': _stamp(DateTime.now()),
      },
      where: 'id = ? AND requester_id = ? AND status = ?',
      whereArgs: [id, requesterId, GuideRequestStatus.pending.name],
    );
    if (count == 0) throw const GroupsRepositoryException('Only pending requests can be edited.');
    notifyListeners();
  }

  Future<List<GuideRequest>> guideRequests(String userId) async {
    await _ready;
    final rows = await _db.query(
      'groups_guide_requests',
      where: 'requester_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC',
    );
    return rows.map(_guideRequest).toList(growable: false);
  }

  GuideRequest _guideRequest(Map<String, Object?> r) => GuideRequest(
    id: r['id']! as String,
    guideId: r['guide_id']! as String,
    requesterId: r['requester_id']! as String,
    destination: r['destination']! as String,
    startsAt: _requiredDate(r['starts_at']),
    groupSize: r['group_size']! as int,
    requirements: r['requirements']! as String,
    status: GuideRequestStatus.values.byName(r['status']! as String),
    proposedAt: _date(r['proposed_at']),
    decisionMessage: r['decision_message'] as String? ?? '',
    updatedAt: _date(r['updated_at']),
    createdAt: _requiredDate(r['created_at']),
  );

  Future<void> cancelGuideRequest(String id, {required String requesterId}) async {
    await _ready;
    final count = await _db.update(
      'groups_guide_requests',
      {'status': GuideRequestStatus.cancelled.name},
      where: 'id = ? AND requester_id = ? AND status = ?',
      whereArgs: [id, requesterId, GuideRequestStatus.pending.name],
    );
    if (count == 0) throw const GroupsRepositoryException('Only pending requests can be cancelled.');
    notifyListeners();
  }

  Future<void> processGuideRequest(
    String id, {
    required String actorId,
    required GuideRequestStatus status,
    String message = '',
    DateTime? alternativeAt,
    bool administrator = false,
  }) async {
    await _ready;
    final rows = await _db.query('groups_guide_requests', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) throw const GroupsRepositoryException('Guide request not found.');
    final current = _guideRequest(rows.single);
    if (!administrator && actorId != current.guideId)
      throw const GroupsRepositoryException('Only the assigned guide or an administrator can process this request.');
    final valid =
        current.status == GuideRequestStatus.pending &&
        (status == GuideRequestStatus.accepted ||
            status == GuideRequestStatus.rejected ||
            status == GuideRequestStatus.proposed);
    if (!valid) throw const GroupsRepositoryException('That request transition is not allowed.');
    if (status == GuideRequestStatus.proposed && (alternativeAt == null || !alternativeAt.isAfter(DateTime.now())))
      throw const GroupsRepositoryException('The proposed alternative must be in the future.');
    await _db.update(
      'groups_guide_requests',
      {
        'status': status.name,
        'proposed_at': alternativeAt == null ? null : _stamp(alternativeAt),
        'decision_message': message.trim(),
        'updated_at': _stamp(DateTime.now()),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    notifyListeners();
  }

  Future<void> respondToGuideProposal(String id, {required String requesterId, required bool accept}) async {
    await _ready;
    final rows = await _db.query(
      'groups_guide_requests',
      where: 'id = ? AND requester_id = ?',
      whereArgs: [id, requesterId],
      limit: 1,
    );
    if (rows.isEmpty) throw const GroupsRepositoryException('Guide request not found.');
    final current = _guideRequest(rows.single);
    if (current.status != GuideRequestStatus.proposed ||
        current.proposedAt == null ||
        !current.proposedAt!.isAfter(DateTime.now()))
      throw const GroupsRepositoryException('This proposal is no longer available.');
    await _db.update(
      'groups_guide_requests',
      {
        'status': (accept ? GuideRequestStatus.alternativeAccepted : GuideRequestStatus.alternativeDeclined).name,
        'starts_at': accept ? _stamp(current.proposedAt!) : _stamp(current.startsAt),
        'updated_at': _stamp(DateTime.now()),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    notifyListeners();
  }

  Future<void> saveGuide(String userId, String guideId) async {
    await _ready;
    await _db.insert('groups_saved_guides', {
      'id': _id('saved-guide'),
      'user_id': userId,
      'guide_id': guideId,
      'created_at': _stamp(DateTime.now()),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    notifyListeners();
  }

  Future<void> unsaveGuide(String userId, String guideId) async {
    await _ready;
    await _db.delete('groups_saved_guides', where: 'user_id = ? AND guide_id = ?', whereArgs: [userId, guideId]);
    notifyListeners();
  }

  Future<List<SavedGuide>> savedGuides(String userId) async {
    await _ready;
    final rows = await _db.query('groups_saved_guides', where: 'user_id = ?', whereArgs: [userId]);
    return rows
        .map(
          (r) => SavedGuide(
            id: r['id']! as String,
            userId: r['user_id']! as String,
            guideId: r['guide_id']! as String,
            createdAt: _requiredDate(r['created_at']),
          ),
        )
        .toList(growable: false);
  }

  Future<void> addGuideFeedback(GuideFeedback feedback) async {
    await _ready;
    final request = await _db.query(
      'groups_guide_requests',
      where: 'id = ? AND requester_id = ? AND status = ?',
      whereArgs: [feedback.requestId, feedback.userId, GuideRequestStatus.completed.name],
      limit: 1,
    );
    if (request.isEmpty)
      throw const GroupsRepositoryException('Feedback is available after a completed guide interaction.');
    if (feedback.review.trim().length < 3 || feedback.review.length > 4000)
      throw const GroupsRepositoryException('Review must be between 3 and 4000 characters.');
    await _db.insert('groups_guide_feedback', {
      'id': feedback.id,
      'guide_id': feedback.guideId,
      'request_id': feedback.requestId,
      'user_id': feedback.userId,
      'category': feedback.category,
      'review': feedback.review.trim(),
      'relevant': feedback.relevant ? 1 : 0,
      'status': feedback.status.name,
      'moderator_id': feedback.moderatorId,
      'moderation_reason': feedback.moderationReason,
      'created_at': _stamp(feedback.createdAt),
    });
    notifyListeners();
  }

  Future<List<GuideFeedback>> guideFeedback(String guideId, {bool includeUnpublished = false}) async {
    await _ready;
    final rows = await _db.query(
      'groups_guide_feedback',
      where: includeUnpublished ? 'guide_id = ?' : 'guide_id = ? AND status = ?',
      whereArgs: includeUnpublished ? [guideId] : [guideId, GuideReviewStatus.published.name],
      orderBy: 'created_at DESC',
    );
    return rows.map(_guideFeedback).toList(growable: false);
  }

  GuideFeedback _guideFeedback(Map<String, Object?> r) => GuideFeedback(
    id: r['id']! as String,
    guideId: r['guide_id']! as String,
    requestId: r['request_id']! as String,
    userId: r['user_id']! as String,
    category: r['category']! as String,
    review: r['review']! as String,
    relevant: r['relevant']! as int == 1,
    status: GuideReviewStatus.values.byName(r['status'] as String? ?? 'pending'),
    moderatorId: r['moderator_id'] as String?,
    moderationReason: r['moderation_reason'] as String? ?? '',
    createdAt: _requiredDate(r['created_at']),
  );

  /// The guide (or an administrator) marks an agreed request as done, which is
  /// what allows the traveller to leave a review.
  Future<void> completeGuideRequest(String id, {required String actorId, bool administrator = false}) async {
    await _ready;
    final rows = await _db.query('groups_guide_requests', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) throw const GroupsRepositoryException('Guide request not found.');
    final current = _guideRequest(rows.single);
    if (!administrator && actorId != current.guideId)
      throw const GroupsRepositoryException('Only the assigned guide or an administrator can complete this request.');
    if (current.status != GuideRequestStatus.accepted && current.status != GuideRequestStatus.alternativeAccepted)
      throw const GroupsRepositoryException('Only accepted requests can be marked as completed.');
    await _db.update(
      'groups_guide_requests',
      {'status': GuideRequestStatus.completed.name, 'updated_at': _stamp(DateTime.now())},
      where: 'id = ?',
      whereArgs: [id],
    );
    notifyListeners();
  }

  /// Every guide request on this phone, newest first (administrators only).
  /// Guides are catalogue records, not accounts, so an administrator answers
  /// requests on their behalf.
  Future<List<GuideRequest>> allGuideRequests({required UserRole actorRole}) async {
    _requireAdmin(actorRole);
    await _ready;
    final rows = await _db.query('groups_guide_requests', orderBy: 'created_at DESC', limit: 200);
    return rows.map(_guideRequest).toList(growable: false);
  }

  /// Reviews waiting for moderation (administrators only).
  Future<List<GuideFeedback>> pendingGuideFeedback({required UserRole actorRole}) async {
    _requireAdmin(actorRole);
    await _ready;
    final rows = await _db.query(
      'groups_guide_feedback',
      where: 'status = ?',
      whereArgs: [GuideReviewStatus.pending.name],
      orderBy: 'created_at',
    );
    return rows.map(_guideFeedback).toList(growable: false);
  }

  Future<void> moderateGuideFeedback(
    String id, {
    required String moderatorId,
    required GuideReviewStatus status,
    required String reason,
    required UserRole actorRole,
  }) async {
    _requireAdmin(actorRole);
    await _ready;
    if (status == GuideReviewStatus.pending)
      throw const GroupsRepositoryException('A review must be published, rejected or removed.');
    final count = await _db.update(
      'groups_guide_feedback',
      {'status': status.name, 'moderator_id': moderatorId, 'moderation_reason': reason.trim()},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count == 0) throw const GroupsRepositoryException('Review not found.');
    notifyListeners();
  }

  Future<List<SavedAttraction>> savedAttractions(String userId) async {
    await _ready;
    final rows = await _db.query(
      'groups_saved_attractions',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC',
    );
    return [
      for (final r in rows)
        SavedAttraction(
          id: r['id']! as String,
          userId: userId,
          name: r['name']! as String,
          description: r['description']! as String,
          address: r['address']! as String,
          category: r['category']! as String,
          latitude: (r['latitude']! as num).toDouble(),
          longitude: (r['longitude']! as num).toDouble(),
          rating: (r['rating'] as num?)?.toDouble(),
          source: r['source']! as String,
          createdAt: _requiredDate(r['created_at']),
        ),
    ];
  }

  Future<void> saveAttraction(SavedAttraction a) async {
    await _ready;
    await _db.insert('groups_saved_attractions', {
      'id': a.id,
      'user_id': a.userId,
      'name': a.name,
      'description': a.description,
      'address': a.address,
      'category': a.category,
      'latitude': a.latitude,
      'longitude': a.longitude,
      'rating': a.rating,
      'source': a.source,
      'created_at': _stamp(a.createdAt),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    notifyListeners();
  }

  Future<void> removeSavedAttraction(String userId, String id) async {
    await _ready;
    await _db.delete('groups_saved_attractions', where: 'id = ? AND user_id = ?', whereArgs: [id, userId]);
    notifyListeners();
  }

  Future<void> eraseUserData(String userId) async {
    await _ready;
    await _db.transaction((tx) async {
      await tx.delete('groups_saved_attractions', where: 'user_id = ?', whereArgs: [userId]);
      await tx.delete('groups_shared_locations', where: 'user_id = ?', whereArgs: [userId]);
      await tx.delete('groups_poll_votes', where: 'user_id = ?', whereArgs: [userId]);
      await tx.delete('groups_messages', where: 'author_id = ?', whereArgs: [userId]);
      await tx.delete('groups_guide_requests', where: 'requester_id = ?', whereArgs: [userId]);
      await tx.delete('groups_guide_feedback', where: 'user_id = ?', whereArgs: [userId]);
      await tx.delete('groups_saved_guides', where: 'user_id = ?', whereArgs: [userId]);
      await tx.delete('groups_notifications', where: 'user_id = ?', whereArgs: [userId]);
      // Groups this person owned go with them, including everything inside.
      final owned = await tx.query('groups_groups', columns: ['id'], where: 'owner_id = ?', whereArgs: [userId]);
      for (final row in owned) {
        await _deleteGroupRows(tx, row['id']! as String);
      }
      await tx.delete('groups_members', where: 'user_id = ?', whereArgs: [userId]);
      await tx.delete('groups_meeting_points', where: 'creator_id = ?', whereArgs: [userId]);
    });
    notifyListeners();
  }

  void _requireAdmin(UserRole role) {
    if (role != UserRole.admin)
      throw const GroupsRepositoryException('Only an administrator can manage guide records.');
  }

  Future<List<Guide>> guideCatalogue({String query = '', GuideVerificationStatus? status}) async {
    await _ready;
    final args = <Object?>[];
    final clauses = <String>[];
    if (query.trim().isNotEmpty) {
      clauses.add('(lower(name) LIKE ? OR lower(destination) LIKE ?)');
      args
        ..add('%${query.trim().toLowerCase()}%')
        ..add('%${query.trim().toLowerCase()}%');
    }
    if (status != null) {
      clauses.add('status = ?');
      args.add(status.name);
    }
    final rows = await _db.query(
      'groups_guides',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args,
      orderBy: 'updated_at DESC',
    );
    return rows.map(_catalogueGuide).toList(growable: false);
  }

  Guide _catalogueGuide(Map<String, Object?> r) => Guide(
    id: r['id']! as String,
    name: r['name']! as String,
    bio: r['bio']! as String,
    destination: r['destination']! as String,
    languages: (r['languages']! as String).split('|').where((x) => x.isNotEmpty).toList(),
    specialties: (r['specialties']! as String).split('|').where((x) => x.isNotEmpty).toList(),
    availability: r['availability']! as String,
    verified: r['verified']! as int == 1,
    createdAt: _requiredDate(r['created_at']),
    experienceYears: r['experience_years'] as int?,
    qualifications: (r['qualifications']! as String).split('|').where((x) => x.isNotEmpty).toList(),
    travelStyles: (r['travel_styles']! as String).split('|').where((x) => x.isNotEmpty).toList(),
    accessibilityInformation: r['accessibility']! as String,
    dataSource: r['data_source']! as String,
    verificationStatus: GuideVerificationStatus.values.byName(r['status']! as String),
    active: r['active']! as int == 1,
    verificationReason: r['verification_reason']! as String,
    updatedAt: _requiredDate(r['updated_at']),
  );

  Future<Guide> createGuide(Guide guide, {required UserRole actorRole, required String actorId}) async {
    _requireAdmin(actorRole);
    await _ready;
    if (guide.name.trim().length < 2) throw const GroupsRepositoryException('Enter the guide’s name.');
    if (guide.destination.trim().isEmpty) throw const GroupsRepositoryException('Enter where the guide works.');
    if (guide.dataSource.trim().isEmpty)
      throw const GroupsRepositoryException('Record where this information comes from (data source).');
    if (guide.experienceYears != null && (guide.experienceYears! < 0 || guide.experienceYears! > 70))
      throw const GroupsRepositoryException('Experience must be between 0 and 70 years.');
    if ((await _db.query(
      'groups_guides',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [guide.id],
      limit: 1,
    )).isNotEmpty)
      throw const GroupsRepositoryException('A guide record with this id already exists.');
    final now = DateTime.now();
    await _db.insert('groups_guides', {
      'id': guide.id,
      'name': guide.name.trim(),
      'bio': guide.bio.trim(),
      'destination': guide.destination.trim(),
      'languages': guide.languages.join('|'),
      'specialties': guide.specialties.join('|'),
      'qualifications': guide.qualifications.join('|'),
      'availability': guide.availability.trim(),
      'experience_years': guide.experienceYears,
      'accessibility': guide.accessibilityInformation.trim(),
      'travel_styles': guide.travelStyles.join('|'),
      'verified': 0,
      'status': GuideVerificationStatus.pending.name,
      'active': 1,
      'data_source': guide.dataSource.trim(),
      'verification_reason': '',
      'created_at': _stamp(now),
      'updated_at': _stamp(now),
    });
    await _recordGuideVerification(guide.id, actorId, GuideVerificationStatus.pending, 'Record created');
    notifyListeners();
    return _catalogueGuide((await _db.query('groups_guides', where: 'id = ?', whereArgs: [guide.id], limit: 1)).single);
  }

  Future<void> updateGuide(Guide guide, {required UserRole actorRole}) async {
    _requireAdmin(actorRole);
    await _ready;
    final count = await _db.update(
      'groups_guides',
      {
        'name': guide.name.trim(),
        'bio': guide.bio.trim(),
        'destination': guide.destination.trim(),
        'languages': guide.languages.join('|'),
        'specialties': guide.specialties.join('|'),
        'qualifications': guide.qualifications.join('|'),
        'availability': guide.availability.trim(),
        'experience_years': guide.experienceYears,
        'accessibility': guide.accessibilityInformation.trim(),
        'travel_styles': guide.travelStyles.join('|'),
        'data_source': guide.dataSource.trim(),
        'updated_at': _stamp(DateTime.now()),
      },
      where: 'id = ?',
      whereArgs: [guide.id],
    );
    if (count == 0) throw const GroupsRepositoryException('Guide not found.');
    notifyListeners();
  }

  Future<void> setGuideStatus(
    String guideId,
    GuideVerificationStatus status, {
    required UserRole actorRole,
    required String actorId,
    required String reason,
  }) async {
    _requireAdmin(actorRole);
    await _ready;
    final count = await _db.update(
      'groups_guides',
      {
        'status': status.name,
        'verified': status == GuideVerificationStatus.verified ? 1 : 0,
        'active': status == GuideVerificationStatus.inactive || status == GuideVerificationStatus.suspended ? 0 : 1,
        'verification_reason': reason.trim(),
        'updated_at': _stamp(DateTime.now()),
      },
      where: 'id = ?',
      whereArgs: [guideId],
    );
    if (count == 0) throw const GroupsRepositoryException('Guide not found.');
    await _recordGuideVerification(guideId, actorId, status, reason);
    notifyListeners();
  }

  Future<void> _recordGuideVerification(
    String guideId,
    String actorId,
    GuideVerificationStatus status,
    String reason,
  ) async {
    await _db.insert('groups_guide_verification_history', {
      'id': _id('guide-history'),
      'guide_id': guideId,
      'actor_id': actorId,
      'status': status.name,
      'reason': reason.trim(),
      'created_at': _stamp(DateTime.now()),
    });
  }

  Future<List<Map<String, Object?>>> guideVerificationHistory(String guideId, {required UserRole actorRole}) async {
    _requireAdmin(actorRole);
    await _ready;
    return _db.query(
      'groups_guide_verification_history',
      where: 'guide_id = ?',
      whereArgs: [guideId],
      orderBy: 'created_at DESC',
    );
  }

  /// There is no trusted guide dataset bundled with this app yet. Returning
  /// an empty catalogue prevents fictional or unverified people being shown.
  /// A future backend import must populate all provenance and verification
  /// fields before records are eligible for recommendation.
  /// The public catalogue: active, verified records with a stated source only.
  Future<List<Guide>> verifiedGuides({String query = ''}) async {
    await _ready;
    final q = query.trim().toLowerCase();
    final rows = await _db.query(
      'groups_guides',
      where:
          "active = 1 AND verified = 1 AND status = ? AND trim(data_source) != ''${q.isEmpty ? '' : ' AND (lower(name) LIKE ? OR lower(destination) LIKE ? OR lower(specialties) LIKE ? OR lower(languages) LIKE ?)'}",
      whereArgs: [GuideVerificationStatus.verified.name, if (q.isNotEmpty) ...List.filled(4, '%$q%')],
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map(_catalogueGuide).toList(growable: false);
  }

  Future<Guide?> guideById(String id) async {
    await _ready;
    final rows = await _db.query(
      'groups_guides',
      where: 'id = ? AND active = ? AND status = ?',
      whereArgs: [id, 1, GuideVerificationStatus.verified.name],
      limit: 1,
    );
    return rows.isEmpty ? null : _catalogueGuide(rows.single);
  }

  List<Guide> localGuides() => const [];
}
