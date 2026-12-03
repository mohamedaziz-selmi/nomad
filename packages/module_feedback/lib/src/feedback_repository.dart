import 'package:flutter/foundation.dart';

import 'feedback_models.dart';

class FeedbackRepositoryException implements Exception {
  const FeedbackRepositoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class FeedbackRepository {
  Listenable get changes;

  Future<List<ServiceReview>> reviewsForService(
    FeedbackServiceType type,
    String serviceRef, {
    required String viewerId,
  });
  Future<List<ServiceReview>> reviewsByUser(String userId);
  Future<List<ServiceReview>> allReviews();
  Future<ServiceRatingSummary> serviceRating(FeedbackServiceType type, String serviceRef);
  Future<ServiceReview> saveReview(ServiceReview review);
  Future<void> deleteReview(String reviewId, {required String requesterId});
  Future<void> moderateReview(String reviewId, ReviewModerationStatus status, {required String actorId});

  Future<List<Complaint>> complaintsByUser(String userId, {ComplaintStatus? status});
  Future<List<Complaint>> allComplaints();
  Future<Complaint?> complaintById(String complaintId);
  Future<Complaint> createComplaint(Complaint complaint);
  Future<void> updateComplaintStatus(String complaintId, ComplaintStatus status, {required String actorId});
  Future<void> updateComplaintPriority(String complaintId, ComplaintPriority priority, {required String actorId});
  Future<void> assignComplaint(String complaintId, String? employeeId, {required String actorId});
  Future<void> resolveComplaint(String complaintId, String resolution, {required String actorId});
  Future<void> closeComplaint(String complaintId, {required String actorId});
  Future<void> reopenComplaint(String complaintId, {required String actorId});

  Future<List<ComplaintMessage>> messagesForTraveler(String complaintId, {required String requesterId});
  Future<List<ComplaintMessage>> messagesForStaff(String complaintId);
  Future<ComplaintMessage> addTravelerMessage(String complaintId, ComplaintMessage message);
  Future<ComplaintMessage> addStaffReply(String complaintId, ComplaintMessage message);
  Future<ComplaintMessage> addInternalNote(String complaintId, ComplaintMessage message);
  Future<List<ComplaintHistory>> historyForTraveler(String complaintId, {required String requesterId});
  Future<List<ComplaintHistory>> historyForStaff(String complaintId);
  Future<FeedbackQualityStatistics> qualityStatistics();
}

/// Temporary process-local repository. Replace this implementation with a
/// SQLite-backed repository without coupling screens to storage.
class InMemoryFeedbackRepository extends ChangeNotifier implements FeedbackRepository {
  final Map<String, ServiceReview> _reviews = {};
  final Map<String, Complaint> _complaints = {};
  final Map<String, List<ComplaintMessage>> _messages = {};
  final Map<String, List<ComplaintHistory>> _history = {};
  int _idCounter = 0;

  String _newId(String prefix) => '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';

  @override
  Listenable get changes => this;

  @override
  Future<List<ServiceReview>> reviewsForService(
    FeedbackServiceType type,
    String serviceRef, {
    required String viewerId,
  }) async => List.unmodifiable(
    _reviews.values.where(
      (review) =>
          review.serviceType == type &&
          review.serviceRef == serviceRef &&
          (review.status == ReviewModerationStatus.published || review.userId == viewerId),
    ),
  );

  @override
  Future<List<ServiceReview>> reviewsByUser(String userId) async =>
      List.unmodifiable(_reviews.values.where((review) => review.userId == userId));

  @override
  Future<List<ServiceReview>> allReviews() async => List.unmodifiable(_reviews.values);

  @override
  Future<ServiceRatingSummary> serviceRating(FeedbackServiceType type, String serviceRef) async {
    final visible = _reviews.values
        .where(
          (review) =>
              review.serviceType == type &&
              review.serviceRef == serviceRef &&
              review.status == ReviewModerationStatus.published,
        )
        .toList();
    if (visible.isEmpty) return const ServiceRatingSummary(average: 0, count: 0);
    final total = visible.fold<int>(0, (sum, review) => sum + review.rating);
    return ServiceRatingSummary(average: total / visible.length, count: visible.length);
  }

  @override
  Future<ServiceReview> saveReview(ServiceReview review) async {
    if (review.rating < 1 || review.rating > 5) {
      throw const FeedbackRepositoryException('A review rating must be between one and five stars.');
    }
    if (review.title.trim().isEmpty && review.comment.trim().isEmpty) {
      throw const FeedbackRepositoryException('Add a title or a comment before saving the review.');
    }
    final duplicate = _reviews.values.firstOrNullWhere(
      (existing) =>
          existing.userId == review.userId &&
          existing.serviceType == review.serviceType &&
          existing.serviceRef == review.serviceRef &&
          existing.id != review.id,
    );
    if (duplicate != null) {
      throw const FeedbackRepositoryException('You have already reviewed this service. Edit your existing review.');
    }
    final existing = _reviews[review.id];
    if (existing != null && existing.userId != review.userId) {
      throw const FeedbackRepositoryException('You can only edit your own review.');
    }
    final saved = review.copyWith(status: ReviewModerationStatus.pending, updatedAt: DateTime.now());
    _reviews[review.id] = saved;
    notifyListeners();
    return saved;
  }

  @override
  Future<void> deleteReview(String reviewId, {required String requesterId}) async {
    final review = _reviews[reviewId];
    if (review == null) return;
    if (review.userId != requesterId) {
      throw const FeedbackRepositoryException('You can only delete your own review.');
    }
    _reviews.remove(reviewId);
    notifyListeners();
  }

  @override
  Future<void> moderateReview(String reviewId, ReviewModerationStatus status, {required String actorId}) async {
    final review = _reviews[reviewId];
    if (review == null) throw const FeedbackRepositoryException('This review no longer exists.');
    _reviews[reviewId] = review.copyWith(status: status, updatedAt: DateTime.now());
    notifyListeners();
  }

  @override
  Future<List<Complaint>> complaintsByUser(String userId, {ComplaintStatus? status}) async => List.unmodifiable(
    _complaints.values.where(
      (complaint) => complaint.userId == userId && (status == null || complaint.status == status),
    ),
  );

  @override
  Future<List<Complaint>> allComplaints() async => List.unmodifiable(_complaints.values);

  @override
  Future<Complaint?> complaintById(String complaintId) async => _complaints[complaintId];

  @override
  Future<Complaint> createComplaint(Complaint complaint) async {
    if (complaint.status != ComplaintStatus.pending) {
      throw const FeedbackRepositoryException('New complaints must start as pending.');
    }
    final saved = complaint.copyWith(priority: ComplaintPriority.medium, clearAssignee: true);
    _complaints[saved.id] = saved;
    _history[saved.id] = [
      ComplaintHistory(
        id: _newId('history'),
        complaintId: saved.id,
        actorId: saved.userId,
        actionType: ComplaintHistoryAction.created,
        createdAt: saved.createdAt,
        details: 'Complaint submitted.',
      ),
    ];
    notifyListeners();
    return saved;
  }

  @override
  Future<void> updateComplaintStatus(String complaintId, ComplaintStatus status, {required String actorId}) async {
    final complaint = _requireComplaint(complaintId);
    if (complaint.status == status) return;
    final updatedAt = DateTime.now();
    final resolving = status == ComplaintStatus.resolved || status == ComplaintStatus.closed;
    _complaints[complaintId] = complaint.copyWith(
      status: status,
      updatedAt: updatedAt,
      resolvedAt: resolving ? (complaint.resolvedAt ?? updatedAt) : null,
      clearResolvedAt: !resolving,
    );
    final action = switch (status) {
      ComplaintStatus.resolved => ComplaintHistoryAction.resolved,
      ComplaintStatus.closed => ComplaintHistoryAction.closed,
      _ => ComplaintHistoryAction.statusChanged,
    };
    _recordHistory(complaint, actorId, action, oldValue: complaint.status.label, newValue: status.label);
    notifyListeners();
  }

  @override
  Future<void> updateComplaintPriority(
    String complaintId,
    ComplaintPriority priority, {
    required String actorId,
  }) async {
    final complaint = _requireComplaint(complaintId);
    if (complaint.priority == priority) return;
    _complaints[complaintId] = complaint.copyWith(priority: priority, updatedAt: DateTime.now());
    _recordHistory(
      complaint,
      actorId,
      ComplaintHistoryAction.priorityChanged,
      oldValue: complaint.priority.label,
      newValue: priority.label,
    );
    notifyListeners();
  }

  @override
  Future<void> assignComplaint(String complaintId, String? employeeId, {required String actorId}) async {
    final complaint = _requireComplaint(complaintId);
    if (complaint.assignedEmployeeId == employeeId) return;
    _complaints[complaintId] = complaint.copyWith(
      assignedEmployeeId: employeeId,
      clearAssignee: employeeId == null,
      updatedAt: DateTime.now(),
    );
    _recordHistory(
      complaint,
      actorId,
      ComplaintHistoryAction.assigned,
      oldValue: complaint.assignedEmployeeId,
      newValue: employeeId,
    );
    notifyListeners();
  }

  @override
  Future<void> resolveComplaint(String complaintId, String resolution, {required String actorId}) async {
    final text = resolution.trim();
    if (text.isEmpty) throw const FeedbackRepositoryException('Enter resolution details.');
    final complaint = _requireComplaint(complaintId);
    final updatedAt = DateTime.now();
    _complaints[complaintId] = complaint.copyWith(
      status: ComplaintStatus.resolved,
      resolution: text,
      resolvedAt: updatedAt,
      updatedAt: updatedAt,
    );
    _recordHistory(
      complaint,
      actorId,
      ComplaintHistoryAction.resolved,
      oldValue: complaint.status.label,
      newValue: ComplaintStatus.resolved.label,
      details: text,
    );
    notifyListeners();
  }

  @override
  Future<void> closeComplaint(String complaintId, {required String actorId}) =>
      updateComplaintStatus(complaintId, ComplaintStatus.closed, actorId: actorId);

  @override
  Future<void> reopenComplaint(String complaintId, {required String actorId}) async {
    final complaint = _requireComplaint(complaintId);
    if (complaint.status != ComplaintStatus.closed && complaint.status != ComplaintStatus.resolved) return;
    final updatedAt = DateTime.now();
    _complaints[complaintId] = complaint.copyWith(
      status: ComplaintStatus.inProgress,
      updatedAt: updatedAt,
      clearResolvedAt: true,
    );
    _recordHistory(
      complaint,
      actorId,
      ComplaintHistoryAction.reopened,
      oldValue: complaint.status.label,
      newValue: ComplaintStatus.inProgress.label,
    );
    notifyListeners();
  }

  @override
  Future<List<ComplaintMessage>> messagesForTraveler(String complaintId, {required String requesterId}) async {
    _requireOwner(complaintId, requesterId);
    return List.unmodifiable(
      (_messages[complaintId] ?? const <ComplaintMessage>[]).where(
        (message) => message.messageType == ComplaintMessageType.publicReply,
      ),
    );
  }

  @override
  Future<List<ComplaintMessage>> messagesForStaff(String complaintId) async =>
      List.unmodifiable(_messages[complaintId] ?? const <ComplaintMessage>[]);

  @override
  Future<ComplaintMessage> addTravelerMessage(String complaintId, ComplaintMessage message) async {
    final complaint = _requireOwner(complaintId, message.authorId);
    if (!complaint.status.allowsTravelerMessage) {
      throw const FeedbackRepositoryException('This complaint is no longer open for follow-up messages.');
    }
    if (message.message.trim().isEmpty) throw const FeedbackRepositoryException('Enter a message before sending.');
    return _addMessage(complaint, message.copyWithType(ComplaintMessageType.publicReply));
  }

  @override
  Future<ComplaintMessage> addStaffReply(String complaintId, ComplaintMessage message) async {
    final complaint = _requireComplaint(complaintId);
    if (message.message.trim().isEmpty) throw const FeedbackRepositoryException('Enter a reply before sending.');
    return _addMessage(complaint, message.copyWithType(ComplaintMessageType.publicReply));
  }

  @override
  Future<ComplaintMessage> addInternalNote(String complaintId, ComplaintMessage message) async {
    final complaint = _requireComplaint(complaintId);
    if (message.message.trim().isEmpty) throw const FeedbackRepositoryException('Enter an internal note.');
    return _addMessage(complaint, message.copyWithType(ComplaintMessageType.internalNote));
  }

  ComplaintMessage _addMessage(Complaint complaint, ComplaintMessage message) {
    final saved = ComplaintMessage(
      id: message.id.isEmpty ? _newId('message') : message.id,
      complaintId: complaint.id,
      authorId: message.authorId,
      message: message.message.trim(),
      messageType: message.messageType,
      createdAt: message.createdAt,
      updatedAt: DateTime.now(),
      authorDisplayName: message.authorDisplayName,
    );
    _messages.putIfAbsent(complaint.id, () => []).add(saved);
    final action = saved.messageType == ComplaintMessageType.publicReply
        ? ComplaintHistoryAction.publicReplyAdded
        : ComplaintHistoryAction.internalNoteAdded;
    _recordHistory(
      complaint,
      saved.authorId,
      action,
      details: saved.messageType == ComplaintMessageType.publicReply ? '' : 'Internal note added.',
    );
    _complaints[complaint.id] = complaint.copyWith(updatedAt: saved.updatedAt);
    notifyListeners();
    return saved;
  }

  @override
  Future<List<ComplaintHistory>> historyForTraveler(String complaintId, {required String requesterId}) async {
    _requireOwner(complaintId, requesterId);
    return List.unmodifiable(
      (_history[complaintId] ?? const <ComplaintHistory>[]).where(
        (entry) => entry.actionType != ComplaintHistoryAction.internalNoteAdded,
      ),
    );
  }

  @override
  Future<List<ComplaintHistory>> historyForStaff(String complaintId) async =>
      List.unmodifiable(_history[complaintId] ?? const <ComplaintHistory>[]);

  @override
  Future<FeedbackQualityStatistics> qualityStatistics() async {
    final published = _reviews.values.where((review) => review.status == ReviewModerationStatus.published).toList();
    final allComplaints = _complaints.values.toList();
    final ratings = <FeedbackServiceType, ServiceRatingSummary>{};
    for (final type in FeedbackServiceType.values) {
      final selected = published.where((review) => review.serviceType == type).toList();
      final sum = selected.fold<int>(0, (total, review) => total + review.rating);
      ratings[type] = ServiceRatingSummary(
        average: selected.isEmpty ? 0 : sum / selected.length,
        count: selected.length,
      );
    }
    final ratingCounts = {for (var rating = 1; rating <= 5; rating++) rating: 0};
    for (final review in published) {
      ratingCounts.update(review.rating, (count) => count + 1);
    }
    final categories = <String, int>{};
    for (final complaint in allComplaints) {
      categories.update(complaint.category, (count) => count + 1, ifAbsent: () => 1);
    }
    final resolved = allComplaints.where((complaint) => complaint.status == ComplaintStatus.resolved).length;
    final resolvedOrClosed = allComplaints
        .where(
          (complaint) => complaint.status == ComplaintStatus.resolved || complaint.status == ComplaintStatus.closed,
        )
        .length;
    final stars = published.fold<int>(0, (total, review) => total + review.rating);
    return FeedbackQualityStatistics(
      totalReviews: _reviews.length,
      averageRating: published.isEmpty ? 0 : stars / published.length,
      ratingsByService: Map.unmodifiable(ratings),
      totalComplaints: allComplaints.length,
      pendingComplaints: allComplaints.where((complaint) => complaint.status == ComplaintStatus.pending).length,
      inProgressComplaints: allComplaints.where((complaint) => complaint.status == ComplaintStatus.inProgress).length,
      resolvedComplaints: resolved,
      resolutionRate: allComplaints.isEmpty ? 0 : resolvedOrClosed / allComplaints.length,
      complaintsByCategory: Map.unmodifiable(categories),
      ratingDistribution: Map.unmodifiable(ratingCounts),
    );
  }

  Complaint _requireComplaint(String complaintId) {
    final complaint = _complaints[complaintId];
    if (complaint == null) throw const FeedbackRepositoryException('This complaint no longer exists.');
    return complaint;
  }

  Complaint _requireOwner(String complaintId, String userId) {
    final complaint = _requireComplaint(complaintId);
    if (complaint.userId != userId) {
      throw const FeedbackRepositoryException('You do not have access to this complaint.');
    }
    return complaint;
  }

  void _recordHistory(
    Complaint complaint,
    String actorId,
    ComplaintHistoryAction action, {
    String? oldValue,
    String? newValue,
    String details = '',
  }) {
    _history
        .putIfAbsent(complaint.id, () => [])
        .add(
          ComplaintHistory(
            id: _newId('history'),
            complaintId: complaint.id,
            actorId: actorId,
            actionType: action,
            oldValue: oldValue,
            newValue: newValue,
            details: details,
            createdAt: DateTime.now(),
          ),
        );
  }
}

extension on ComplaintMessage {
  ComplaintMessage copyWithType(ComplaintMessageType type) => ComplaintMessage(
    id: id,
    complaintId: complaintId,
    authorId: authorId,
    message: message,
    messageType: type,
    createdAt: createdAt,
    updatedAt: updatedAt,
    authorDisplayName: authorDisplayName,
  );
}

extension on Iterable<ServiceReview> {
  ServiceReview? firstOrNullWhere(bool Function(ServiceReview) test) {
    for (final review in this) {
      if (test(review)) return review;
    }
    return null;
  }
}
