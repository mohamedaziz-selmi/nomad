import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';

ServiceReview _review(
  String id,
  int rating,
  DateTime at, {
  String title = '',
  String comment = '',
  ReviewModerationStatus status = ReviewModerationStatus.published,
  FeedbackServiceType type = FeedbackServiceType.accommodation,
}) => ServiceReview(
  id: id,
  userId: 'u',
  serviceType: type,
  serviceRef: 'ref',
  serviceName: type == FeedbackServiceType.transport ? 'Tunis → Sousse' : 'Alfama Loft',
  rating: rating,
  title: title,
  comment: comment,
  status: status,
  createdAt: at,
  updatedAt: at,
  reviewerDisplayName: 'Amina',
);

Complaint _complaint(
  String id,
  ComplaintStatus status,
  ComplaintPriority priority,
  DateTime at, {
  String title = 'Issue',
  String category = 'Payment',
  FeedbackServiceType type = FeedbackServiceType.transport,
  String userId = 'traveler-1',
}) => Complaint(
  id: id,
  userId: userId,
  serviceType: type,
  serviceRef: 'ref',
  serviceName: 'Tunis → Sousse',
  category: category,
  title: title,
  description: 'Details about $title',
  priority: priority,
  status: status,
  createdAt: at,
  updatedAt: at.add(const Duration(hours: 1)),
);

void main() {
  final d1 = DateTime(2026, 10, 1);
  final d2 = DateTime(2026, 10, 2);
  final d3 = DateTime(2026, 10, 3);

  test('search matches every word, in any field, ignoring case', () {
    expect(matchesSearch('', ['anything']), isTrue);
    expect(matchesSearch('Breakfast LATE', ['Late check-in', 'breakfast was cold']), isTrue);
    expect(matchesSearch('breakfast pool', ['breakfast was cold']), isFalse);
    expect(matchesSearch('x', [null, '']), isFalse);
  });

  test('review filters, search and sort orders', () {
    final reviews = [
      _review('a', 2, d1, comment: 'Breakfast was cold'),
      _review('b', 5, d3, title: 'Lovely stay'),
      _review(
        'c',
        4,
        d2,
        comment: 'Late bus',
        type: FeedbackServiceType.transport,
        status: ReviewModerationStatus.pending,
      ),
    ];
    expect(const ReviewQuery().apply(reviews).map((r) => r.id), ['b', 'c', 'a']);
    expect(const ReviewQuery(sort: ReviewSort.oldest).apply(reviews).map((r) => r.id), ['a', 'c', 'b']);
    expect(const ReviewQuery(sort: ReviewSort.lowest).apply(reviews).map((r) => r.id), ['a', 'c', 'b']);
    expect(const ReviewQuery(rating: 5).apply(reviews).map((r) => r.id), ['b']);
    expect(const ReviewQuery(status: ReviewModerationStatus.pending).apply(reviews).map((r) => r.id), ['c']);
    expect(const ReviewQuery(serviceType: FeedbackServiceType.transport).apply(reviews).map((r) => r.id), ['c']);
    expect(const ReviewQuery(text: 'sousse').apply(reviews).map((r) => r.id), [
      'c',
    ], reason: 'service name is searched');
    expect(const ReviewQuery(text: 'amina breakfast').apply(reviews).map((r) => r.id), [
      'a',
    ], reason: 'reviewer is searched');

    const query = ReviewQuery(rating: 5, text: 'x', sort: ReviewSort.highest);
    expect(query.isFiltered, isTrue);
    expect(query.copyWith(rating: null).rating, isNull, reason: 'null clears a filter');
    expect(query.copyWith(text: 'y').rating, 5, reason: 'unspecified keeps a filter');
    expect(query.cleared().isFiltered, isFalse);
    expect(query.cleared().sort, ReviewSort.highest, reason: 'clearing keeps the sort order');
  });

  test('complaint filters, open/closed stages, priority sort and staff-only traveler search', () {
    final complaints = [
      _complaint('p', ComplaintStatus.pending, ComplaintPriority.low, d1, title: 'Card charged twice'),
      _complaint(
        'w',
        ComplaintStatus.inProgress,
        ComplaintPriority.critical,
        d2,
        title: 'Bus late',
        category: 'Transport Delay',
      ),
      _complaint('r', ComplaintStatus.resolved, ComplaintPriority.high, d3, userId: 'traveler-9'),
      _complaint('x', ComplaintStatus.closed, ComplaintPriority.medium, d1, type: FeedbackServiceType.accommodation),
    ];
    expect(const ComplaintQuery(stage: ComplaintStage.open).apply(complaints).map((c) => c.id).toSet(), {'p', 'w'});
    expect(const ComplaintQuery(stage: ComplaintStage.done).apply(complaints).map((c) => c.id).toSet(), {'r', 'x'});
    expect(const ComplaintQuery(sort: ComplaintSort.priority).apply(complaints).map((c) => c.id), ['w', 'r', 'x', 'p']);
    expect(const ComplaintQuery(sort: ComplaintSort.newest).apply(complaints).first.id, 'r');
    expect(const ComplaintQuery(category: 'Transport Delay').apply(complaints).map((c) => c.id), ['w']);
    expect(const ComplaintQuery(serviceType: FeedbackServiceType.accommodation).apply(complaints).map((c) => c.id), [
      'x',
    ]);
    expect(const ComplaintQuery(text: 'charged twice').apply(complaints).map((c) => c.id), ['p']);
    expect(const ComplaintQuery(text: 'traveler-9').apply(complaints), isEmpty, reason: 'travelers never search by ID');
    expect(const ComplaintQuery(text: 'traveler-9').apply(complaints, includeTraveler: true).map((c) => c.id), ['r']);
  });

  test('dashboard figures for a slice match the repository rules', () {
    final reviews = [
      _review('a', 2, d1),
      _review('b', 4, d2),
      _review('c', 5, d3, status: ReviewModerationStatus.hidden),
    ];
    final complaints = [
      _complaint('p', ComplaintStatus.pending, ComplaintPriority.low, d1),
      _complaint('r', ComplaintStatus.resolved, ComplaintPriority.low, d1),
      _complaint('x', ComplaintStatus.closed, ComplaintPriority.low, d1, category: 'Safety'),
    ];
    final stats = computeQualityStatistics(reviews, complaints);
    expect(stats.totalReviews, 3);
    expect(stats.averageRating, 3, reason: 'hidden reviews never count towards the average');
    expect(stats.ratingDistribution, {1: 0, 2: 1, 3: 0, 4: 1, 5: 0});
    expect(stats.pendingComplaints, 1);
    expect(stats.resolvedComplaints, 1);
    expect(stats.resolutionRate, closeTo(2 / 3, 1e-9));
    expect(stats.complaintsByCategory, {'Payment': 2, 'Safety': 1});

    final now = DateTime(2026, 10, 31);
    expect(QualityPeriod.week.contains(DateTime(2026, 10, 25), now), isTrue);
    expect(QualityPeriod.week.contains(DateTime(2026, 10, 20), now), isFalse);
    expect(QualityPeriod.all.contains(DateTime(2000), now), isTrue);
  });
}
