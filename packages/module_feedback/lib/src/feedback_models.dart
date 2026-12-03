import 'package:flutter/foundation.dart';

enum FeedbackServiceType { accommodation, transport, tripPlan, travelPack }

extension FeedbackServiceTypeLabel on FeedbackServiceType {
  String get label => switch (this) {
    FeedbackServiceType.accommodation => 'Accommodation / Airbnb',
    FeedbackServiceType.transport => 'Transport',
    FeedbackServiceType.tripPlan => 'Trip plan',
    FeedbackServiceType.travelPack => 'Travel pack',
  };
}

enum ReviewModerationStatus { published, hidden, pending }

extension ReviewModerationStatusLabel on ReviewModerationStatus {
  String get label => switch (this) {
    ReviewModerationStatus.published => 'Published',
    ReviewModerationStatus.hidden => 'Hidden',
    ReviewModerationStatus.pending => 'Pending moderation',
  };
}

enum ComplaintStatus { pending, inProgress, resolved, closed }

extension ComplaintStatusLabel on ComplaintStatus {
  String get label => switch (this) {
    ComplaintStatus.pending => 'Pending',
    ComplaintStatus.inProgress => 'In progress',
    ComplaintStatus.resolved => 'Resolved',
    ComplaintStatus.closed => 'Closed',
  };

  bool get allowsTravelerMessage => this == ComplaintStatus.pending || this == ComplaintStatus.inProgress;
}

enum ComplaintPriority { low, medium, high, critical }

extension ComplaintPriorityLabel on ComplaintPriority {
  String get label => name[0].toUpperCase() + name.substring(1);
}

enum ComplaintMessageType { publicReply, internalNote }

enum ComplaintHistoryAction {
  created,
  assigned,
  priorityChanged,
  statusChanged,
  publicReplyAdded,
  internalNoteAdded,
  resolved,
  closed,
  reopened,
}

@immutable
class ServiceReview {
  const ServiceReview({
    required this.id,
    required this.userId,
    required this.serviceType,
    required this.serviceRef,
    required this.serviceName,
    required this.rating,
    required this.title,
    required this.comment,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.reviewerDisplayName = '',
  });

  final String id;
  final String userId;
  final FeedbackServiceType serviceType;
  final String serviceRef;
  final String serviceName;
  final int rating;
  final String title;
  final String comment;
  final ReviewModerationStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String reviewerDisplayName;

  ServiceReview copyWith({
    String? serviceName,
    int? rating,
    String? title,
    String? comment,
    ReviewModerationStatus? status,
    DateTime? updatedAt,
  }) => ServiceReview(
    id: id,
    userId: userId,
    serviceType: serviceType,
    serviceRef: serviceRef,
    serviceName: serviceName ?? this.serviceName,
    rating: rating ?? this.rating,
    title: title ?? this.title,
    comment: comment ?? this.comment,
    status: status ?? this.status,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    reviewerDisplayName: reviewerDisplayName,
  );
}

@immutable
class Complaint {
  const Complaint({
    required this.id,
    required this.userId,
    required this.serviceType,
    required this.serviceRef,
    required this.serviceName,
    required this.category,
    required this.title,
    required this.description,
    required this.priority,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.assignedEmployeeId,
    this.resolution,
    this.resolvedAt,
  });

  final String id;
  final String userId;
  final FeedbackServiceType serviceType;
  final String serviceRef;
  final String serviceName;
  final String category;
  final String title;
  final String description;
  final ComplaintPriority priority;
  final ComplaintStatus status;
  final String? assignedEmployeeId;
  final String? resolution;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? resolvedAt;

  Complaint copyWith({
    ComplaintPriority? priority,
    ComplaintStatus? status,
    String? assignedEmployeeId,
    bool clearAssignee = false,
    String? resolution,
    bool clearResolution = false,
    DateTime? resolvedAt,
    bool clearResolvedAt = false,
    DateTime? updatedAt,
  }) => Complaint(
    id: id,
    userId: userId,
    serviceType: serviceType,
    serviceRef: serviceRef,
    serviceName: serviceName,
    category: category,
    title: title,
    description: description,
    priority: priority ?? this.priority,
    status: status ?? this.status,
    assignedEmployeeId: clearAssignee ? null : assignedEmployeeId ?? this.assignedEmployeeId,
    resolution: clearResolution ? null : resolution ?? this.resolution,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    resolvedAt: clearResolvedAt ? null : resolvedAt ?? this.resolvedAt,
  );
}

@immutable
class ComplaintMessage {
  const ComplaintMessage({
    required this.id,
    required this.complaintId,
    required this.authorId,
    required this.message,
    required this.messageType,
    required this.createdAt,
    required this.updatedAt,
    this.authorDisplayName = '',
  });

  final String id;
  final String complaintId;
  final String authorId;
  final String message;
  final ComplaintMessageType messageType;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String authorDisplayName;
}

@immutable
class ComplaintHistory {
  const ComplaintHistory({
    required this.id,
    required this.complaintId,
    required this.actorId,
    required this.actionType,
    required this.createdAt,
    this.oldValue,
    this.newValue,
    this.details = '',
  });

  final String id;
  final String complaintId;
  final String actorId;
  final ComplaintHistoryAction actionType;
  final String? oldValue;
  final String? newValue;
  final String details;
  final DateTime createdAt;
}

@immutable
class ServiceRatingSummary {
  const ServiceRatingSummary({required this.average, required this.count});

  final double average;
  final int count;
}

@immutable
class FeedbackQualityStatistics {
  const FeedbackQualityStatistics({
    required this.totalReviews,
    required this.averageRating,
    required this.ratingsByService,
    required this.totalComplaints,
    required this.pendingComplaints,
    required this.inProgressComplaints,
    required this.resolvedComplaints,
    required this.resolutionRate,
    required this.complaintsByCategory,
    required this.ratingDistribution,
  });

  final int totalReviews;
  final double averageRating;
  final Map<FeedbackServiceType, ServiceRatingSummary> ratingsByService;
  final int totalComplaints;
  final int pendingComplaints;
  final int inProgressComplaints;
  final int resolvedComplaints;
  final double resolutionRate;
  final Map<String, int> complaintsByCategory;
  final Map<int, int> ratingDistribution;
}
