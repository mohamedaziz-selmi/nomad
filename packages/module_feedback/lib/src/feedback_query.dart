import 'package:flutter/foundation.dart';

import 'feedback_models.dart';

/// Search and filtering for the Feedback & Support lists. Pure functions over
/// what the repository already returned, so every tab filters the same way.

/// True when every word of [query] appears in one of [fields] (case-insensitive).
bool matchesSearch(String query, Iterable<String?> fields) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((word) => word.isNotEmpty);
  if (words.isEmpty) return true;
  final haystack = fields.whereType<String>().map((field) => field.toLowerCase()).toList();
  return words.every((word) => haystack.any((field) => field.contains(word)));
}

const _keep = Object();

enum ReviewSort {
  newest('Newest first'),
  oldest('Oldest first'),
  highest('Highest rated'),
  lowest('Lowest rated');

  const ReviewSort(this.label);
  final String label;
}

@immutable
class ReviewQuery {
  const ReviewQuery({this.text = '', this.rating, this.status, this.serviceType, this.sort = ReviewSort.newest});

  final String text;
  final int? rating;
  final ReviewModerationStatus? status;
  final FeedbackServiceType? serviceType;
  final ReviewSort sort;

  /// Something narrows the list (the sort order doesn't count).
  bool get isFiltered => text.trim().isNotEmpty || rating != null || status != null || serviceType != null;

  ReviewQuery copyWith({
    String? text,
    Object? rating = _keep,
    Object? status = _keep,
    Object? serviceType = _keep,
    ReviewSort? sort,
  }) => ReviewQuery(
    text: text ?? this.text,
    rating: identical(rating, _keep) ? this.rating : rating as int?,
    status: identical(status, _keep) ? this.status : status as ReviewModerationStatus?,
    serviceType: identical(serviceType, _keep) ? this.serviceType : serviceType as FeedbackServiceType?,
    sort: sort ?? this.sort,
  );

  /// Clears the filters and the search; keeps the sort order.
  ReviewQuery cleared() => ReviewQuery(sort: sort);

  List<ServiceReview> apply(Iterable<ServiceReview> reviews) {
    final result = reviews
        .where(
          (review) =>
              (rating == null || review.rating == rating) &&
              (status == null || review.status == status) &&
              (serviceType == null || review.serviceType == serviceType) &&
              matchesSearch(text, [
                review.title,
                review.comment,
                review.serviceName,
                review.serviceType.label,
                review.reviewerDisplayName,
              ]),
        )
        .toList();
    int newestFirst(ServiceReview a, ServiceReview b) => b.createdAt.compareTo(a.createdAt);
    result.sort(switch (sort) {
      ReviewSort.newest => newestFirst,
      ReviewSort.oldest => (a, b) => a.createdAt.compareTo(b.createdAt),
      ReviewSort.highest => (a, b) => b.rating != a.rating ? b.rating.compareTo(a.rating) : newestFirst(a, b),
      ReviewSort.lowest => (a, b) => a.rating != b.rating ? a.rating.compareTo(b.rating) : newestFirst(a, b),
    });
    return result;
  }
}

enum ComplaintSort {
  updated('Recently updated'),
  newest('Newest first'),
  oldest('Oldest first'),
  priority('Highest priority');

  const ComplaintSort(this.label);
  final String label;
}

/// Open: still being handled. Closed: resolved or closed.
enum ComplaintStage {
  open('Open'),
  done('Resolved or closed');

  const ComplaintStage(this.label);
  final String label;

  bool includes(ComplaintStatus status) => switch (this) {
    ComplaintStage.open => status == ComplaintStatus.pending || status == ComplaintStatus.inProgress,
    ComplaintStage.done => status == ComplaintStatus.resolved || status == ComplaintStatus.closed,
  };
}

@immutable
class ComplaintQuery {
  const ComplaintQuery({
    this.text = '',
    this.status,
    this.stage,
    this.category,
    this.priority,
    this.serviceType,
    this.sort = ComplaintSort.updated,
  });

  final String text;
  final ComplaintStatus? status;
  final ComplaintStage? stage;
  final String? category;
  final ComplaintPriority? priority;
  final FeedbackServiceType? serviceType;
  final ComplaintSort sort;

  bool get isFiltered =>
      text.trim().isNotEmpty ||
      status != null ||
      stage != null ||
      category != null ||
      priority != null ||
      serviceType != null;

  ComplaintQuery copyWith({
    String? text,
    Object? status = _keep,
    Object? stage = _keep,
    Object? category = _keep,
    Object? priority = _keep,
    Object? serviceType = _keep,
    ComplaintSort? sort,
  }) => ComplaintQuery(
    text: text ?? this.text,
    status: identical(status, _keep) ? this.status : status as ComplaintStatus?,
    stage: identical(stage, _keep) ? this.stage : stage as ComplaintStage?,
    category: identical(category, _keep) ? this.category : category as String?,
    priority: identical(priority, _keep) ? this.priority : priority as ComplaintPriority?,
    serviceType: identical(serviceType, _keep) ? this.serviceType : serviceType as FeedbackServiceType?,
    sort: sort ?? this.sort,
  );

  ComplaintQuery cleared() => ComplaintQuery(sort: sort);

  /// [includeTraveler]: staff also search by traveler ID.
  List<Complaint> apply(Iterable<Complaint> complaints, {bool includeTraveler = false}) {
    final result = complaints
        .where(
          (complaint) =>
              (status == null || complaint.status == status) &&
              (stage == null || stage!.includes(complaint.status)) &&
              (category == null || complaint.category == category) &&
              (priority == null || complaint.priority == priority) &&
              (serviceType == null || complaint.serviceType == serviceType) &&
              matchesSearch(text, [
                complaint.title,
                complaint.description,
                complaint.serviceName,
                complaint.serviceType.label,
                complaint.category,
                complaint.resolution,
                if (includeTraveler) complaint.userId,
              ]),
        )
        .toList();
    int recentlyUpdated(Complaint a, Complaint b) => b.updatedAt.compareTo(a.updatedAt);
    result.sort(switch (sort) {
      ComplaintSort.updated => recentlyUpdated,
      ComplaintSort.newest => (a, b) => b.createdAt.compareTo(a.createdAt),
      ComplaintSort.oldest => (a, b) => a.createdAt.compareTo(b.createdAt),
      ComplaintSort.priority => (
        a,
        b,
      ) => a.priority != b.priority ? b.priority.index.compareTo(a.priority.index) : recentlyUpdated(a, b),
    });
    return result;
  }
}

/// The time window of the quality dashboard.
enum QualityPeriod {
  week('Last 7 days', 7),
  month('Last 30 days', 30),
  quarter('Last 90 days', 90),
  year('Last 12 months', 365),
  all('All time', null);

  const QualityPeriod(this.label, this.days);
  final String label;
  final int? days;

  bool contains(DateTime value, DateTime now) => days == null || !value.isBefore(now.subtract(Duration(days: days!)));
}

/// Whether a review counts towards the quality figures (averages, trends):
/// everything travelers wrote except what moderators hid. Pending reviews are
/// real feedback still waiting for moderation, so they count. (Public ratings
/// shown to travelers stay published-only.)
bool countsTowardsQuality(ServiceReview review) => review.status != ReviewModerationStatus.hidden;

/// The dashboard's figures for any slice of the records.
FeedbackQualityStatistics computeQualityStatistics(List<ServiceReview> reviews, List<Complaint> complaints) {
  final published = reviews.where(countsTowardsQuality).toList();
  final ratings = <FeedbackServiceType, ServiceRatingSummary>{};
  for (final type in FeedbackServiceType.values) {
    final selected = published.where((review) => review.serviceType == type).toList();
    final sum = selected.fold<int>(0, (total, review) => total + review.rating);
    ratings[type] = ServiceRatingSummary(average: selected.isEmpty ? 0 : sum / selected.length, count: selected.length);
  }
  final distribution = {for (var star = 1; star <= 5; star++) star: 0};
  for (final review in published) {
    distribution.update(review.rating, (count) => count + 1);
  }
  final categories = <String, int>{};
  for (final complaint in complaints) {
    categories.update(complaint.category, (count) => count + 1, ifAbsent: () => 1);
  }
  final resolvedOrClosed = complaints.where((complaint) => ComplaintStage.done.includes(complaint.status)).length;
  final stars = published.fold<int>(0, (total, review) => total + review.rating);
  return FeedbackQualityStatistics(
    totalReviews: reviews.length,
    averageRating: published.isEmpty ? 0 : stars / published.length,
    ratingsByService: Map.unmodifiable(ratings),
    totalComplaints: complaints.length,
    pendingComplaints: complaints.where((complaint) => complaint.status == ComplaintStatus.pending).length,
    inProgressComplaints: complaints.where((complaint) => complaint.status == ComplaintStatus.inProgress).length,
    resolvedComplaints: complaints.where((complaint) => complaint.status == ComplaintStatus.resolved).length,
    resolutionRate: complaints.isEmpty ? 0 : resolvedOrClosed / complaints.length,
    complaintsByCategory: Map.unmodifiable(categories),
    ratingDistribution: Map.unmodifiable(distribution),
  );
}

/// The complaint categories travelers choose from.
const complaintCategories = [
  'Booking Issue',
  'Cancellation',
  'Payment',
  'Transport Delay',
  'Accommodation Quality',
  'Trip Planning Issue',
  'Travel Pack Issue',
  'Service Quality',
  'Safety',
  'Other',
];
