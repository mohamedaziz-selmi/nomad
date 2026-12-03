import 'dart:typed_data';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:nomad_ui/nomad_ui.dart';

final now = DateTime(2026, 11, 3, 12);

ServiceReview review(
  String id,
  int rating,
  int daysAgo, {
  ReviewModerationStatus status = ReviewModerationStatus.published,
  FeedbackServiceType type = FeedbackServiceType.accommodation,
}) {
  final at = now.subtract(Duration(days: daysAgo));
  return ServiceReview(
    id: id,
    userId: 'u',
    serviceType: type,
    serviceRef: 'ref',
    serviceName: 'Alfama Loft',
    rating: rating,
    title: '',
    comment: 'c',
    status: status,
    createdAt: at,
    updatedAt: at,
  );
}

Complaint complaint(
  String id,
  ComplaintStatus status,
  int daysAgo, {
  String category = 'Payment',
  ComplaintPriority priority = ComplaintPriority.medium,
  double? resolvedAfterDays,
  FeedbackServiceType type = FeedbackServiceType.transport,
}) {
  final at = now.subtract(Duration(days: daysAgo));
  return Complaint(
    id: id,
    userId: 'u',
    serviceType: type,
    serviceRef: 'ref',
    serviceName: 'Tunis → Sousse',
    category: category,
    title: 'Complaint $id',
    description: 'd',
    priority: priority,
    status: status,
    createdAt: at,
    updatedAt: at,
    resolvedAt: resolvedAfterDays == null ? null : at.add(Duration(hours: (resolvedAfterDays * 24).round())),
  );
}

QualityIndicator kpi(QualityAnalytics a, String label) => a.indicators.firstWhere((k) => k.label == label);

void main() {
  final reviews = [
    review('r1', 5, 2),
    review('r2', 3, 10),
    review('r3', 1, 12, status: ReviewModerationStatus.hidden),
    review('old1', 2, 40),
    review('old2', 2, 45),
    review('t1', 4, 3, type: FeedbackServiceType.transport),
  ];
  final complaints = [
    complaint('c1', ComplaintStatus.pending, 1, category: 'Transport Delay', priority: ComplaintPriority.critical),
    complaint('c2', ComplaintStatus.resolved, 5, category: 'Transport Delay', resolvedAfterDays: 2),
    complaint('c3', ComplaintStatus.closed, 8, resolvedAfterDays: 1),
    complaint(
      'c4',
      ComplaintStatus.inProgress,
      20,
      priority: ComplaintPriority.high,
      type: FeedbackServiceType.accommodation,
    ),
    complaint('old', ComplaintStatus.pending, 50),
  ];

  test('indicators for the last 30 days, compared with the 30 days before', () {
    final a = QualityAnalytics.compute(reviews: reviews, complaints: complaints, period: QualityPeriod.month, now: now);

    expect(a.reviews.map((r) => r.id).toSet(), {'r1', 'r2', 'r3', 't1'});
    expect(a.complaints.map((c) => c.id).toSet(), {'c1', 'c2', 'c3', 'c4'});

    final rating = kpi(a, 'Average rating');
    expect(rating.value, 4, reason: 'published only: (5 + 3 + 4) / 3');
    expect(rating.previous, 2);
    expect(rating.changeLabel, '+2.0');
    expect(rating.improved, isTrue);

    expect(kpi(a, 'Positive reviews').display, '67%');
    expect(kpi(a, 'Complaints').changeLabel, '+3');
    expect(kpi(a, 'Complaints').improved, isFalse, reason: 'more complaints is worse');
    expect(kpi(a, 'Open complaints').value, 2);
    expect(kpi(a, 'Resolution rate').display, '50%');
    expect(kpi(a, 'Time to resolve').display, '1.5 d');
    expect(kpi(a, 'Reviews').improved, isNull, reason: 'review volume is neither good nor bad');

    expect(a.statuses, [
      (ComplaintStatus.pending, 1),
      (ComplaintStatus.inProgress, 1),
      (ComplaintStatus.resolved, 1),
      (ComplaintStatus.closed, 1),
    ]);
    expect(a.categories, [('Payment', 2), ('Transport Delay', 2)], reason: 'ties in name order');
    expect(a.urgentOpen.map((c) => c.id), ['c1', 'c4'], reason: 'critical before high');
  });

  test('reviews still pending moderation count; hidden ones never do', () {
    // A 3-star and a 5-star review nobody has moderated yet.
    final pending = [
      review('p3', 3, 2, status: ReviewModerationStatus.pending),
      review('p5', 5, 1, status: ReviewModerationStatus.pending),
      review('h1', 1, 1, status: ReviewModerationStatus.hidden),
    ];
    final a = QualityAnalytics.compute(reviews: pending, complaints: const [], period: QualityPeriod.month, now: now);
    expect(kpi(a, 'Average rating').display, '4.0 / 5');
    expect(kpi(a, 'Positive reviews').display, '50%');
    // Sunday 1 Nov and Monday 2 Nov fall in two different weeks.
    expect(a.ratingTrend.where((p) => p.count > 0).map((p) => p.average), [3, 5], reason: 'the trend has the ratings');

    final stats = computeQualityStatistics(pending, const []);
    expect(stats.averageRating, 4);
    expect(stats.ratingDistribution, {1: 0, 2: 0, 3: 1, 4: 0, 5: 1});
    expect(stats.ratingsByService[FeedbackServiceType.accommodation]!.count, 2);
  });

  test('service filter, all time without comparison, and the rating trend buckets', () {
    final stays = QualityAnalytics.compute(
      reviews: reviews,
      complaints: complaints,
      period: QualityPeriod.month,
      service: FeedbackServiceType.accommodation,
      now: now,
    );
    expect(stays.complaints.map((c) => c.id), ['c4']);
    expect(stays.selectionLabel, 'Last 30 days · Accommodation / Airbnb');

    final all = QualityAnalytics.compute(reviews: reviews, complaints: complaints, period: QualityPeriod.all, now: now);
    expect(all.indicators.every((k) => k.previous == null && k.changeLabel == null), isTrue);
    expect(all.trendUnit, TrendUnit.month);
    expect(all.ratingTrend.map((p) => p.start), [DateTime(2026, 9), DateTime(2026, 10), DateTime(2026, 11)]);
    expect(all.ratingTrend.map((p) => p.count), [2, 2, 1], reason: 'hidden reviews never count');
    expect(all.ratingTrend.map((p) => p.average), [2, 3.5, 5]);

    final quarter = QualityAnalytics.compute(
      reviews: reviews,
      complaints: complaints,
      period: QualityPeriod.quarter,
      now: now,
    );
    expect(quarter.trendUnit, TrendUnit.week);
    expect(
      quarter.ratingTrend.where((p) => p.count == 0).every((p) => p.average == null),
      isTrue,
      reason: 'an empty week is a gap, not a zero',
    );

    final week = QualityAnalytics.compute(
      reviews: reviews,
      complaints: complaints,
      period: QualityPeriod.week,
      now: now,
    );
    expect(week.trendUnit, TrendUnit.day);
    expect(week.ratingTrend.length, 8, reason: 'today and the seven days before');
  });

  test('the PDF report is a real PDF with a descriptive file name', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final a = QualityAnalytics.compute(reviews: reviews, complaints: complaints, period: QualityPeriod.month, now: now);
    final pdf = await buildQualityReport(a);
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    expect(pdf.length, greaterThan(2000));
    expect(qualityReportFileName(a), 'NOMAD-quality-report-2026-11-03-last-30-days-all-services.pdf');

    final empty = QualityAnalytics.compute(
      reviews: const [],
      complaints: const [],
      period: QualityPeriod.week,
      now: now,
    );
    expect(String.fromCharCodes((await buildQualityReport(empty)).take(5)), '%PDF-');
  });

  testWidgets('dashboard opens the analytics; the page shows KPIs and charts and downloads the report', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2600)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repository = _Records(reviews, complaints);
    addTearDown(repository.dispose);

    final saved = <(Uint8List, String)>[];
    final original = saveQualityReport;
    saveQualityReport = (pdf, name) async {
      saved.add((pdf, name));
      return 'Downloads/$name';
    };
    addTearDown(() => saveQualityReport = original);

    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: QualityAnalyticsPage(repository: repository, period: QualityPeriod.month, now: () => now),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('KEY PERFORMANCE INDICATORS'), findsNothing, reason: 'section titles are not micro labels');
    expect(find.text('Key performance indicators'), findsOneWidget);
    expect(find.text('AVERAGE RATING'), findsOneWidget);
    expect(find.text('4.0 / 5'), findsOneWidget);
    expect(find.byType(LineChart), findsOneWidget);
    expect(find.byType(BarChart), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Complaints by category'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Complaints by status'), findsOneWidget);
    expect(find.text('Transport Delay'), findsOneWidget);

    // Every chart has a table view.
    await tester.tap(find.text('Table').last);
    await tester.pumpAndSettle();
    expect(find.text('Chart'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const Key('quality-report-download')),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('quality-report-download')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(saved.single.$2, 'NOMAD-quality-report-2026-11-03-last-30-days-all-services.pdf');
    expect(String.fromCharCodes(saved.single.$1.take(5)), '%PDF-');
    expect(find.textContaining('Report saved to Downloads/'), findsOneWidget);
  });
}

/// Serves fixed records (the analytics only read them).
class _Records extends InMemoryFeedbackRepository {
  _Records(this._reviews, this._complaints);

  final List<ServiceReview> _reviews;
  final List<Complaint> _complaints;

  @override
  Future<List<ServiceReview>> allReviews() async => _reviews;

  @override
  Future<List<Complaint>> allComplaints() async => _complaints;
}
