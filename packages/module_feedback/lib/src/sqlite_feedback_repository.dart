import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart' show SyncTable;
import 'package:sqflite/sqflite.dart';

import 'feedback_models.dart';
import 'feedback_repository.dart';

/// SQLite-backed feedback storage. Tables are created lazily and are owned by
/// this module; the shared NOMAD database remains responsible for app startup.
class SqliteFeedbackRepository extends ChangeNotifier implements FeedbackRepository {
  SqliteFeedbackRepository(this._database) : _ready = _createTables(_database);

  final Database _database;
  final Future<void> _ready;
  int _idCounter = 0;

  @override
  Listenable get changes => this;

  /// The tables kept in step with the NOMAD server for online accounts, so a
  /// review or a complaint written on one phone reaches the others (staff see
  /// every complaint; everyone sees published reviews). Each lists the rows a
  /// person made themselves, sent up the first time their account syncs.
  static const syncTables = [
    SyncTable('feedback_reviews', ownedBy: 'user_id = ?'),
    SyncTable('feedback_complaints', ownedBy: 'user_id = ?'),
    SyncTable('feedback_messages', ownedBy: 'author_id = ?'),
    SyncTable('feedback_history', ownedBy: 'actor_id = ?'),
  ];

  /// Rows arrived from the server: screens read them again.
  void refresh() => notifyListeners();

  static Future<void> _createTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS feedback_reviews (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        reviewer_display_name TEXT NOT NULL,
        service_type TEXT NOT NULL,
        service_ref TEXT NOT NULL,
        service_name TEXT NOT NULL,
        rating INTEGER NOT NULL CHECK (rating BETWEEN 1 AND 5),
        title TEXT NOT NULL,
        comment TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        UNIQUE (user_id, service_type, service_ref)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS feedback_complaints (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        service_type TEXT NOT NULL,
        service_ref TEXT NOT NULL,
        service_name TEXT NOT NULL,
        category TEXT NOT NULL,
        title TEXT NOT NULL,
        description TEXT NOT NULL,
        priority TEXT NOT NULL,
        status TEXT NOT NULL,
        assigned_employee_id TEXT,
        resolution TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        resolved_at INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS feedback_messages (
        id TEXT PRIMARY KEY,
        complaint_id TEXT NOT NULL,
        author_id TEXT NOT NULL,
        author_display_name TEXT NOT NULL,
        message TEXT NOT NULL,
        message_type TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS feedback_history (
        id TEXT PRIMARY KEY,
        complaint_id TEXT NOT NULL,
        actor_id TEXT NOT NULL,
        action_type TEXT NOT NULL,
        old_value TEXT,
        new_value TEXT,
        details TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS feedback_reviews_service ON feedback_reviews(service_type, service_ref)',
    );
    await db.execute('CREATE INDEX IF NOT EXISTS feedback_reviews_user ON feedback_reviews(user_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS feedback_complaints_user ON feedback_complaints(user_id, status)');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS feedback_messages_complaint ON feedback_messages(complaint_id, created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS feedback_history_complaint ON feedback_history(complaint_id, created_at)',
    );
  }

  String _newId(String prefix) => '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';
  int _stamp(DateTime value) => value.microsecondsSinceEpoch;
  DateTime _date(Object? value) => DateTime.fromMicrosecondsSinceEpoch(value! as int);

  ServiceReview _review(Map<String, Object?> row) => ServiceReview(
    id: row['id']! as String,
    userId: row['user_id']! as String,
    reviewerDisplayName: row['reviewer_display_name']! as String,
    serviceType: FeedbackServiceType.values.byName(row['service_type']! as String),
    serviceRef: row['service_ref']! as String,
    serviceName: row['service_name']! as String,
    rating: row['rating']! as int,
    title: row['title']! as String,
    comment: row['comment']! as String,
    status: ReviewModerationStatus.values.byName(row['status']! as String),
    createdAt: _date(row['created_at']),
    updatedAt: _date(row['updated_at']),
  );

  Map<String, Object?> _reviewValues(ServiceReview review) => {
    'id': review.id,
    'user_id': review.userId,
    'reviewer_display_name': review.reviewerDisplayName,
    'service_type': review.serviceType.name,
    'service_ref': review.serviceRef,
    'service_name': review.serviceName,
    'rating': review.rating,
    'title': review.title,
    'comment': review.comment,
    'status': review.status.name,
    'created_at': _stamp(review.createdAt),
    'updated_at': _stamp(review.updatedAt),
  };

  Complaint _complaint(Map<String, Object?> row) => Complaint(
    id: row['id']! as String,
    userId: row['user_id']! as String,
    serviceType: FeedbackServiceType.values.byName(row['service_type']! as String),
    serviceRef: row['service_ref']! as String,
    serviceName: row['service_name']! as String,
    category: row['category']! as String,
    title: row['title']! as String,
    description: row['description']! as String,
    priority: ComplaintPriority.values.byName(row['priority']! as String),
    status: ComplaintStatus.values.byName(row['status']! as String),
    assignedEmployeeId: row['assigned_employee_id'] as String?,
    resolution: row['resolution'] as String?,
    createdAt: _date(row['created_at']),
    updatedAt: _date(row['updated_at']),
    resolvedAt: row['resolved_at'] == null ? null : _date(row['resolved_at']),
  );

  Map<String, Object?> _complaintValues(Complaint complaint) => {
    'id': complaint.id,
    'user_id': complaint.userId,
    'service_type': complaint.serviceType.name,
    'service_ref': complaint.serviceRef,
    'service_name': complaint.serviceName,
    'category': complaint.category,
    'title': complaint.title,
    'description': complaint.description,
    'priority': complaint.priority.name,
    'status': complaint.status.name,
    'assigned_employee_id': complaint.assignedEmployeeId,
    'resolution': complaint.resolution,
    'created_at': _stamp(complaint.createdAt),
    'updated_at': _stamp(complaint.updatedAt),
    'resolved_at': complaint.resolvedAt == null ? null : _stamp(complaint.resolvedAt!),
  };

  ComplaintMessage _message(Map<String, Object?> row) => ComplaintMessage(
    id: row['id']! as String,
    complaintId: row['complaint_id']! as String,
    authorId: row['author_id']! as String,
    authorDisplayName: row['author_display_name']! as String,
    message: row['message']! as String,
    messageType: ComplaintMessageType.values.byName(row['message_type']! as String),
    createdAt: _date(row['created_at']),
    updatedAt: _date(row['updated_at']),
  );

  Map<String, Object?> _messageValues(ComplaintMessage message) => {
    'id': message.id.isEmpty ? _newId('message') : message.id,
    'complaint_id': message.complaintId,
    'author_id': message.authorId,
    'author_display_name': message.authorDisplayName,
    'message': message.message.trim(),
    'message_type': message.messageType.name,
    'created_at': _stamp(message.createdAt),
    'updated_at': _stamp(DateTime.now()),
  };

  ComplaintHistory _history(Map<String, Object?> row) => ComplaintHistory(
    id: row['id']! as String,
    complaintId: row['complaint_id']! as String,
    actorId: row['actor_id']! as String,
    actionType: ComplaintHistoryAction.values.byName(row['action_type']! as String),
    oldValue: row['old_value'] as String?,
    newValue: row['new_value'] as String?,
    details: row['details']! as String,
    createdAt: _date(row['created_at']),
  );

  Future<Complaint?> _findComplaint(DatabaseExecutor db, String id) async {
    final rows = await db.query('feedback_complaints', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : _complaint(rows.first);
  }

  Future<Complaint> _requireComplaint(DatabaseExecutor db, String id) async {
    final complaint = await _findComplaint(db, id);
    if (complaint == null) throw const FeedbackRepositoryException('This complaint no longer exists.');
    return complaint;
  }

  Future<Complaint> _requireOwner(DatabaseExecutor db, String id, String userId) async {
    final complaint = await _requireComplaint(db, id);
    if (complaint.userId != userId) {
      throw const FeedbackRepositoryException('You do not have access to this complaint.');
    }
    return complaint;
  }

  Future<void> _recordHistory(
    DatabaseExecutor db,
    Complaint complaint,
    String actorId,
    ComplaintHistoryAction action, {
    String? oldValue,
    String? newValue,
    String details = '',
  }) async {
    await db.insert('feedback_history', {
      'id': _newId('history'),
      'complaint_id': complaint.id,
      'actor_id': actorId,
      'action_type': action.name,
      'old_value': oldValue,
      'new_value': newValue,
      'details': details,
      'created_at': _stamp(DateTime.now()),
    });
  }

  Future<void> _updateComplaint(DatabaseExecutor db, Complaint complaint) async {
    await db.update('feedback_complaints', _complaintValues(complaint), where: 'id = ?', whereArgs: [complaint.id]);
  }

  @override
  Future<List<ServiceReview>> reviewsForService(
    FeedbackServiceType type,
    String serviceRef, {
    required String viewerId,
  }) async {
    await _ready;
    final rows = await _database.query(
      'feedback_reviews',
      where: 'service_type = ? AND service_ref = ? AND (status = ? OR user_id = ?)',
      whereArgs: [type.name, serviceRef, ReviewModerationStatus.published.name, viewerId],
      orderBy: 'created_at DESC, id DESC',
    );
    return List.unmodifiable(rows.map(_review));
  }

  @override
  Future<List<ServiceReview>> reviewsByUser(String userId) async {
    await _ready;
    final rows = await _database.query(
      'feedback_reviews',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'created_at DESC, id DESC',
    );
    return List.unmodifiable(rows.map(_review));
  }

  @override
  Future<List<ServiceReview>> allReviews() async {
    await _ready;
    final rows = await _database.query('feedback_reviews', orderBy: 'created_at DESC, id DESC');
    return List.unmodifiable(rows.map(_review));
  }

  @override
  Future<ServiceRatingSummary> serviceRating(FeedbackServiceType type, String serviceRef) async {
    await _ready;
    final rows = await _database.rawQuery(
      'SELECT AVG(rating) AS average, COUNT(*) AS count FROM feedback_reviews '
      'WHERE service_type = ? AND service_ref = ? AND status = ?',
      [type.name, serviceRef, ReviewModerationStatus.published.name],
    );
    final row = rows.single;
    return ServiceRatingSummary(average: (row['average'] as num?)?.toDouble() ?? 0, count: row['count']! as int);
  }

  @override
  Future<ServiceReview> saveReview(ServiceReview review) async {
    await _ready;
    if (review.rating < 1 || review.rating > 5) {
      throw const FeedbackRepositoryException('A review rating must be between one and five stars.');
    }
    if (review.title.trim().isEmpty && review.comment.trim().isEmpty) {
      throw const FeedbackRepositoryException('Add a title or a comment before saving the review.');
    }
    final saved = review.copyWith(status: ReviewModerationStatus.pending, updatedAt: DateTime.now());
    await _database.transaction((txn) async {
      final duplicate = await txn.query(
        'feedback_reviews',
        columns: ['id'],
        where: 'user_id = ? AND service_type = ? AND service_ref = ? AND id != ?',
        whereArgs: [review.userId, review.serviceType.name, review.serviceRef, review.id],
        limit: 1,
      );
      if (duplicate.isNotEmpty) {
        throw const FeedbackRepositoryException('You have already reviewed this service. Edit your existing review.');
      }
      final existing = await txn.query(
        'feedback_reviews',
        columns: ['user_id'],
        where: 'id = ?',
        whereArgs: [review.id],
        limit: 1,
      );
      if (existing.isNotEmpty && existing.single['user_id'] != review.userId) {
        throw const FeedbackRepositoryException('You can only edit your own review.');
      }
      await txn.insert('feedback_reviews', _reviewValues(saved), conflictAlgorithm: ConflictAlgorithm.replace);
    });
    notifyListeners();
    return saved;
  }

  @override
  Future<void> deleteReview(String reviewId, {required String requesterId}) async {
    await _ready;
    final rows = await _database.query('feedback_reviews', where: 'id = ?', whereArgs: [reviewId], limit: 1);
    if (rows.isEmpty) return;
    if (rows.single['user_id'] != requesterId) {
      throw const FeedbackRepositoryException('You can only delete your own review.');
    }
    await _database.delete('feedback_reviews', where: 'id = ?', whereArgs: [reviewId]);
    notifyListeners();
  }

  @override
  Future<void> moderateReview(String reviewId, ReviewModerationStatus status, {required String actorId}) async {
    await _ready;
    final count = await _database.update(
      'feedback_reviews',
      {'status': status.name, 'updated_at': _stamp(DateTime.now())},
      where: 'id = ?',
      whereArgs: [reviewId],
    );
    if (count == 0) throw const FeedbackRepositoryException('This review no longer exists.');
    notifyListeners();
  }

  @override
  Future<List<Complaint>> complaintsByUser(String userId, {ComplaintStatus? status}) async {
    await _ready;
    final rows = await _database.query(
      'feedback_complaints',
      where: status == null ? 'user_id = ?' : 'user_id = ? AND status = ?',
      whereArgs: status == null ? [userId] : [userId, status.name],
      orderBy: 'created_at DESC, id DESC',
    );
    return List.unmodifiable(rows.map(_complaint));
  }

  @override
  Future<List<Complaint>> allComplaints() async {
    await _ready;
    final rows = await _database.query('feedback_complaints', orderBy: 'created_at DESC, id DESC');
    return List.unmodifiable(rows.map(_complaint));
  }

  @override
  Future<Complaint?> complaintById(String complaintId) async {
    await _ready;
    return _findComplaint(_database, complaintId);
  }

  @override
  Future<Complaint> createComplaint(Complaint complaint) async {
    await _ready;
    if (complaint.status != ComplaintStatus.pending) {
      throw const FeedbackRepositoryException('New complaints must start as pending.');
    }
    final saved = complaint.copyWith(priority: ComplaintPriority.medium, clearAssignee: true);
    await _database.transaction((txn) async {
      await txn.insert('feedback_complaints', _complaintValues(saved));
      await _recordHistory(txn, saved, saved.userId, ComplaintHistoryAction.created, details: 'Complaint submitted.');
    });
    notifyListeners();
    return saved;
  }

  @override
  Future<void> updateComplaintStatus(String complaintId, ComplaintStatus status, {required String actorId}) async {
    await _ready;
    await _database.transaction((txn) async {
      final complaint = await _requireComplaint(txn, complaintId);
      if (complaint.status == status) return;
      final updatedAt = DateTime.now();
      final resolving = status == ComplaintStatus.resolved || status == ComplaintStatus.closed;
      final updated = complaint.copyWith(
        status: status,
        updatedAt: updatedAt,
        resolvedAt: resolving ? (complaint.resolvedAt ?? updatedAt) : null,
        clearResolvedAt: !resolving,
      );
      await _updateComplaint(txn, updated);
      final action = switch (status) {
        ComplaintStatus.resolved => ComplaintHistoryAction.resolved,
        ComplaintStatus.closed => ComplaintHistoryAction.closed,
        _ => ComplaintHistoryAction.statusChanged,
      };
      await _recordHistory(txn, complaint, actorId, action, oldValue: complaint.status.label, newValue: status.label);
    });
    notifyListeners();
  }

  @override
  Future<void> updateComplaintPriority(
    String complaintId,
    ComplaintPriority priority, {
    required String actorId,
  }) async {
    await _ready;
    await _database.transaction((txn) async {
      final complaint = await _requireComplaint(txn, complaintId);
      if (complaint.priority == priority) return;
      await _updateComplaint(txn, complaint.copyWith(priority: priority, updatedAt: DateTime.now()));
      await _recordHistory(
        txn,
        complaint,
        actorId,
        ComplaintHistoryAction.priorityChanged,
        oldValue: complaint.priority.label,
        newValue: priority.label,
      );
    });
    notifyListeners();
  }

  @override
  Future<void> assignComplaint(String complaintId, String? employeeId, {required String actorId}) async {
    await _ready;
    await _database.transaction((txn) async {
      final complaint = await _requireComplaint(txn, complaintId);
      if (complaint.assignedEmployeeId == employeeId) return;
      await _updateComplaint(
        txn,
        complaint.copyWith(
          assignedEmployeeId: employeeId,
          clearAssignee: employeeId == null,
          updatedAt: DateTime.now(),
        ),
      );
      await _recordHistory(
        txn,
        complaint,
        actorId,
        ComplaintHistoryAction.assigned,
        oldValue: complaint.assignedEmployeeId,
        newValue: employeeId,
      );
    });
    notifyListeners();
  }

  @override
  Future<void> resolveComplaint(String complaintId, String resolution, {required String actorId}) async {
    await _ready;
    final text = resolution.trim();
    if (text.isEmpty) throw const FeedbackRepositoryException('Enter resolution details.');
    await _database.transaction((txn) async {
      final complaint = await _requireComplaint(txn, complaintId);
      final updatedAt = DateTime.now();
      await _updateComplaint(
        txn,
        complaint.copyWith(
          status: ComplaintStatus.resolved,
          resolution: text,
          resolvedAt: updatedAt,
          updatedAt: updatedAt,
        ),
      );
      await _recordHistory(
        txn,
        complaint,
        actorId,
        ComplaintHistoryAction.resolved,
        oldValue: complaint.status.label,
        newValue: ComplaintStatus.resolved.label,
        details: text,
      );
    });
    notifyListeners();
  }

  @override
  Future<void> closeComplaint(String complaintId, {required String actorId}) =>
      updateComplaintStatus(complaintId, ComplaintStatus.closed, actorId: actorId);

  @override
  Future<void> reopenComplaint(String complaintId, {required String actorId}) async {
    await _ready;
    await _database.transaction((txn) async {
      final complaint = await _requireComplaint(txn, complaintId);
      if (complaint.status != ComplaintStatus.closed && complaint.status != ComplaintStatus.resolved) return;
      await _updateComplaint(
        txn,
        complaint.copyWith(status: ComplaintStatus.inProgress, updatedAt: DateTime.now(), clearResolvedAt: true),
      );
      await _recordHistory(
        txn,
        complaint,
        actorId,
        ComplaintHistoryAction.reopened,
        oldValue: complaint.status.label,
        newValue: ComplaintStatus.inProgress.label,
      );
    });
    notifyListeners();
  }

  Future<List<ComplaintMessage>> _messages(String complaintId, {bool includeInternal = true}) async {
    final rows = await _database.query(
      'feedback_messages',
      where: includeInternal ? 'complaint_id = ?' : 'complaint_id = ? AND message_type = ?',
      whereArgs: includeInternal ? [complaintId] : [complaintId, ComplaintMessageType.publicReply.name],
      orderBy: 'created_at ASC, id ASC',
    );
    return List.unmodifiable(rows.map(_message));
  }

  @override
  Future<List<ComplaintMessage>> messagesForTraveler(String complaintId, {required String requesterId}) async {
    await _ready;
    await _requireOwner(_database, complaintId, requesterId);
    return _messages(complaintId, includeInternal: false);
  }

  @override
  Future<List<ComplaintMessage>> messagesForStaff(String complaintId) async {
    await _ready;
    await _requireComplaint(_database, complaintId);
    return _messages(complaintId);
  }

  Future<ComplaintMessage> _addMessage(
    String complaintId,
    ComplaintMessage message,
    ComplaintMessageType type, {
    required bool traveler,
  }) async {
    await _ready;
    if (message.message.trim().isEmpty) {
      throw FeedbackRepositoryException(
        type == ComplaintMessageType.internalNote ? 'Enter an internal note.' : 'Enter a message before sending.',
      );
    }
    late ComplaintMessage saved;
    await _database.transaction((txn) async {
      final complaint = traveler
          ? await _requireOwner(txn, complaintId, message.authorId)
          : await _requireComplaint(txn, complaintId);
      if (traveler && !complaint.status.allowsTravelerMessage) {
        throw const FeedbackRepositoryException('This complaint is no longer open for follow-up messages.');
      }
      final values = _messageValues(
        ComplaintMessage(
          id: message.id,
          complaintId: complaintId,
          authorId: message.authorId,
          authorDisplayName: message.authorDisplayName,
          message: message.message,
          messageType: type,
          createdAt: message.createdAt,
          updatedAt: message.updatedAt,
        ),
      );
      await txn.insert('feedback_messages', values);
      saved = _message(values);
      await _recordHistory(
        txn,
        complaint,
        saved.authorId,
        type == ComplaintMessageType.publicReply
            ? ComplaintHistoryAction.publicReplyAdded
            : ComplaintHistoryAction.internalNoteAdded,
        details: type == ComplaintMessageType.internalNote ? 'Internal note added.' : '',
      );
      await _updateComplaint(txn, complaint.copyWith(updatedAt: saved.updatedAt));
    });
    notifyListeners();
    return saved;
  }

  @override
  Future<ComplaintMessage> addTravelerMessage(String complaintId, ComplaintMessage message) =>
      _addMessage(complaintId, message, ComplaintMessageType.publicReply, traveler: true);

  @override
  Future<ComplaintMessage> addStaffReply(String complaintId, ComplaintMessage message) =>
      _addMessage(complaintId, message, ComplaintMessageType.publicReply, traveler: false);

  @override
  Future<ComplaintMessage> addInternalNote(String complaintId, ComplaintMessage message) =>
      _addMessage(complaintId, message, ComplaintMessageType.internalNote, traveler: false);

  Future<List<ComplaintHistory>> _historyEntries(String complaintId, {required bool includeInternal}) async {
    final rows = await _database.query(
      'feedback_history',
      where: includeInternal ? 'complaint_id = ?' : 'complaint_id = ? AND action_type != ?',
      whereArgs: includeInternal ? [complaintId] : [complaintId, ComplaintHistoryAction.internalNoteAdded.name],
      orderBy: 'created_at ASC, id ASC',
    );
    return List.unmodifiable(rows.map(_history));
  }

  @override
  Future<List<ComplaintHistory>> historyForTraveler(String complaintId, {required String requesterId}) async {
    await _ready;
    await _requireOwner(_database, complaintId, requesterId);
    return _historyEntries(complaintId, includeInternal: false);
  }

  @override
  Future<List<ComplaintHistory>> historyForStaff(String complaintId) async {
    await _ready;
    await _requireComplaint(_database, complaintId);
    return _historyEntries(complaintId, includeInternal: true);
  }

  @override
  Future<FeedbackQualityStatistics> qualityStatistics() async {
    await _ready;
    final reviews = (await allReviews()).toList();
    final complaints = (await allComplaints()).toList();
    final published = reviews.where((review) => review.status == ReviewModerationStatus.published).toList();
    final ratings = <FeedbackServiceType, ServiceRatingSummary>{};
    for (final type in FeedbackServiceType.values) {
      final selected = published.where((review) => review.serviceType == type).toList();
      final sum = selected.fold<int>(0, (total, review) => total + review.rating);
      ratings[type] = ServiceRatingSummary(
        average: selected.isEmpty ? 0 : sum / selected.length,
        count: selected.length,
      );
    }
    final distribution = {for (var star = 1; star <= 5; star++) star: 0};
    for (final review in published) {
      distribution.update(review.rating, (count) => count + 1);
    }
    final categories = <String, int>{};
    for (final complaint in complaints) {
      categories.update(complaint.category, (count) => count + 1, ifAbsent: () => 1);
    }
    final resolved = complaints.where((complaint) => complaint.status == ComplaintStatus.resolved).length;
    final resolvedOrClosed = complaints
        .where(
          (complaint) => complaint.status == ComplaintStatus.resolved || complaint.status == ComplaintStatus.closed,
        )
        .length;
    final stars = published.fold<int>(0, (total, review) => total + review.rating);
    return FeedbackQualityStatistics(
      totalReviews: reviews.length,
      averageRating: published.isEmpty ? 0 : stars / published.length,
      ratingsByService: Map.unmodifiable(ratings),
      totalComplaints: complaints.length,
      pendingComplaints: complaints.where((complaint) => complaint.status == ComplaintStatus.pending).length,
      inProgressComplaints: complaints.where((complaint) => complaint.status == ComplaintStatus.inProgress).length,
      resolvedComplaints: resolved,
      resolutionRate: complaints.isEmpty ? 0 : resolvedOrClosed / complaints.length,
      complaintsByCategory: Map.unmodifiable(categories),
      ratingDistribution: Map.unmodifiable(distribution),
    );
  }
}
