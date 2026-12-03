import 'package:flutter/foundation.dart';

import '../feedback_models.dart';
import '../feedback_query.dart';

/// Quality analytics for one selection (period × service): the indicators,
/// the rating trend and the complaint breakdowns behind the charts and the
/// PDF report. Pure: the same records always give the same figures.
@immutable
class QualityAnalytics {
  const QualityAnalytics({
    required this.period,
    required this.service,
    required this.generatedAt,
    required this.from,
    required this.reviews,
    required this.complaints,
    required this.indicators,
    required this.ratingTrend,
    required this.trendUnit,
    required this.categories,
    required this.statuses,
    required this.serviceRatings,
    required this.urgentOpen,
  });

  final QualityPeriod period;

  /// Null: every service.
  final FeedbackServiceType? service;
  final DateTime generatedAt;

  /// Start of the selection; null for all time.
  final DateTime? from;
  final List<ServiceReview> reviews;
  final List<Complaint> complaints;
  final List<QualityIndicator> indicators;
  final List<RatingPoint> ratingTrend;
  final TrendUnit trendUnit;

  /// Largest first.
  final List<(String category, int count)> categories;

  /// Always every status, in workflow order (pending → closed).
  final List<(ComplaintStatus status, int count)> statuses;
  final Map<FeedbackServiceType, ServiceRatingSummary> serviceRatings;

  /// Open high and critical complaints, most urgent and oldest first.
  final List<Complaint> urgentOpen;

  String get selectionLabel => '${period.label} · ${service?.label ?? 'All services'}';

  bool get isEmpty => reviews.isEmpty && complaints.isEmpty;

  static QualityAnalytics compute({
    required List<ServiceReview> reviews,
    required List<Complaint> complaints,
    required QualityPeriod period,
    FeedbackServiceType? service,
    required DateTime now,
  }) {
    bool forService(FeedbackServiceType type) => service == null || type == service;
    final from = period.days == null ? null : now.subtract(Duration(days: period.days!));
    bool inWindow(DateTime at, DateTime? start, DateTime end) =>
        (start == null || !at.isBefore(start)) && !at.isAfter(end);

    final shownReviews = [
      for (final r in reviews)
        if (forService(r.serviceType) && inWindow(r.createdAt, from, now)) r,
    ];
    final shownComplaints = [
      for (final c in complaints)
        if (forService(c.serviceType) && inWindow(c.createdAt, from, now)) c,
    ];

    // The window just before, for the change shown on each indicator.
    List<ServiceReview>? previousReviews;
    List<Complaint>? previousComplaints;
    if (from != null) {
      final before = from.subtract(Duration(days: period.days!));
      bool inPrevious(DateTime at) => !at.isBefore(before) && at.isBefore(from);
      previousReviews = [
        for (final r in reviews)
          if (forService(r.serviceType) && inPrevious(r.createdAt)) r,
      ];
      previousComplaints = [
        for (final c in complaints)
          if (forService(c.serviceType) && inPrevious(c.createdAt)) c,
      ];
    }

    final stats = computeQualityStatistics(shownReviews, shownComplaints);
    final unit = TrendUnit.forPeriod(period);
    final trendStart = from ?? _earliest(shownReviews, now);
    return QualityAnalytics(
      period: period,
      service: service,
      generatedAt: now,
      from: from,
      reviews: shownReviews,
      complaints: shownComplaints,
      indicators: _indicators(shownReviews, shownComplaints, previousReviews, previousComplaints),
      ratingTrend: _trend(shownReviews, unit, trendStart, now),
      trendUnit: unit,
      categories: [
        for (final e
            in stats.complaintsByCategory.entries.toList()
              ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key)))
          (e.key, e.value),
      ],
      statuses: [
        for (final status in ComplaintStatus.values) (status, shownComplaints.where((c) => c.status == status).length),
      ],
      serviceRatings: stats.ratingsByService,
      urgentOpen:
          [
            for (final c in shownComplaints)
              if (c.priority.index >= ComplaintPriority.high.index && ComplaintStage.open.includes(c.status)) c,
          ]..sort(
            (a, b) => a.priority != b.priority
                ? b.priority.index.compareTo(a.priority.index)
                : a.createdAt.compareTo(b.createdAt),
          ),
    );
  }

  static DateTime _earliest(List<ServiceReview> reviews, DateTime now) {
    if (reviews.isEmpty) return DateTime(now.year, now.month);
    final first = reviews.map((r) => r.createdAt).reduce((a, b) => a.isBefore(b) ? a : b);
    // All time: at most two years of months, so the chart stays readable.
    final floor = DateTime(now.year - 2, now.month + 1);
    return first.isBefore(floor) ? floor : first;
  }

  static List<RatingPoint> _trend(List<ServiceReview> reviews, TrendUnit unit, DateTime start, DateTime now) {
    final published = reviews.where(countsTowardsQuality).toList();
    final points = <RatingPoint>[];
    for (var bucket = unit.floor(start); !bucket.isAfter(now); bucket = unit.next(bucket)) {
      final end = unit.next(bucket);
      final inBucket = published.where((r) => !r.createdAt.isBefore(bucket) && r.createdAt.isBefore(end)).toList();
      final sum = inBucket.fold<int>(0, (total, r) => total + r.rating);
      points.add(
        RatingPoint(start: bucket, average: inBucket.isEmpty ? null : sum / inBucket.length, count: inBucket.length),
      );
    }
    return points;
  }

  static List<QualityIndicator> _indicators(
    List<ServiceReview> reviews,
    List<Complaint> complaints,
    List<ServiceReview>? previousReviews,
    List<Complaint>? previousComplaints,
  ) {
    double? average(List<ServiceReview> list) {
      final published = list.where(countsTowardsQuality).toList();
      if (published.isEmpty) return null;
      return published.fold<int>(0, (t, r) => t + r.rating) / published.length;
    }

    double? positive(List<ServiceReview> list) {
      final published = list.where(countsTowardsQuality).toList();
      if (published.isEmpty) return null;
      return published.where((r) => r.rating >= 4).length / published.length;
    }

    double? resolution(List<Complaint> list) =>
        list.isEmpty ? null : list.where((c) => ComplaintStage.done.includes(c.status)).length / list.length;

    double? resolutionDays(List<Complaint> list) {
      final times = [
        for (final c in list)
          if (c.resolvedAt case final resolved?) resolved.difference(c.createdAt).inMinutes / (60 * 24),
      ];
      if (times.isEmpty) return null;
      return times.reduce((a, b) => a + b) / times.length;
    }

    int open(List<Complaint> list) => list.where((c) => ComplaintStage.open.includes(c.status)).length;
    final hasPrevious = previousReviews != null && previousComplaints != null;

    return [
      QualityIndicator(
        label: 'Average rating',
        value: average(reviews),
        previous: hasPrevious ? average(previousReviews) : null,
        format: IndicatorFormat.rating,
        higherIsBetter: true,
      ),
      QualityIndicator(
        label: 'Positive reviews',
        value: positive(reviews),
        previous: hasPrevious ? positive(previousReviews) : null,
        format: IndicatorFormat.percent,
        higherIsBetter: true,
        note: '4 or 5 stars',
      ),
      QualityIndicator(
        label: 'Reviews',
        value: reviews.length.toDouble(),
        previous: hasPrevious ? previousReviews.length.toDouble() : null,
        format: IndicatorFormat.count,
        higherIsBetter: null,
      ),
      QualityIndicator(
        label: 'Complaints',
        value: complaints.length.toDouble(),
        previous: hasPrevious ? previousComplaints.length.toDouble() : null,
        format: IndicatorFormat.count,
        higherIsBetter: false,
      ),
      QualityIndicator(
        label: 'Open complaints',
        value: open(complaints).toDouble(),
        previous: hasPrevious ? open(previousComplaints).toDouble() : null,
        format: IndicatorFormat.count,
        higherIsBetter: false,
        note: 'Pending or in progress',
      ),
      QualityIndicator(
        label: 'Resolution rate',
        value: resolution(complaints),
        previous: hasPrevious ? resolution(previousComplaints) : null,
        format: IndicatorFormat.percent,
        higherIsBetter: true,
        note: 'Resolved or closed',
      ),
      QualityIndicator(
        label: 'Time to resolve',
        value: resolutionDays(complaints),
        previous: hasPrevious ? resolutionDays(previousComplaints) : null,
        format: IndicatorFormat.days,
        higherIsBetter: false,
        note: 'Average, submitted to resolved',
      ),
    ];
  }
}

enum IndicatorFormat { rating, percent, count, days }

/// One key performance indicator, with the previous period when there is one.
@immutable
class QualityIndicator {
  const QualityIndicator({
    required this.label,
    required this.value,
    required this.format,
    required this.higherIsBetter,
    this.previous,
    this.note,
  });

  final String label;

  /// Null: nothing to measure in this selection.
  final double? value;
  final double? previous;
  final IndicatorFormat format;

  /// Null: neither direction is good or bad (e.g. how many reviews).
  final bool? higherIsBetter;
  final String? note;

  String get display => value == null ? '—' : formatValue(value!);

  String formatValue(double v) => switch (format) {
    IndicatorFormat.rating => '${v.toStringAsFixed(1)} / 5',
    IndicatorFormat.percent => '${(v * 100).round()}%',
    IndicatorFormat.count => '${v.round()}',
    IndicatorFormat.days => v < 1 ? '${(v * 24).round()} h' : '${v.toStringAsFixed(1)} d',
  };

  /// Change against the previous period, in the indicator's own unit; null when not comparable.
  double? get change => value == null || previous == null ? null : value! - previous!;

  /// "+0.3", "−12 pts", "+2"; null when there is nothing to compare.
  String? get changeLabel {
    final delta = change;
    if (delta == null) return null;
    final sign = delta > 0 ? '+' : (delta < 0 ? '−' : '±');
    final size = delta.abs();
    return switch (format) {
      IndicatorFormat.rating => '$sign${size.toStringAsFixed(1)}',
      IndicatorFormat.percent => '$sign${(size * 100).round()} pts',
      IndicatorFormat.count => '$sign${size.round()}',
      IndicatorFormat.days => size < 1 ? '$sign${(size * 24).round()} h' : '$sign${size.toStringAsFixed(1)} d',
    };
  }

  /// True: got better; false: got worse; null: no change, not comparable or neutral.
  bool? get improved {
    final delta = change;
    if (delta == null || higherIsBetter == null || delta.abs() < 1e-9) return null;
    return (delta > 0) == higherIsBetter;
  }
}

@immutable
class RatingPoint {
  const RatingPoint({required this.start, required this.average, required this.count});

  final DateTime start;

  /// Null when no counted review falls in this bucket.
  final double? average;
  final int count;
}

/// How the rating trend is bucketed for a period.
enum TrendUnit {
  day,
  week,
  month;

  static TrendUnit forPeriod(QualityPeriod period) => switch (period) {
    QualityPeriod.week => TrendUnit.day,
    QualityPeriod.month || QualityPeriod.quarter => TrendUnit.week,
    QualityPeriod.year || QualityPeriod.all => TrendUnit.month,
  };

  DateTime floor(DateTime t) => switch (this) {
    TrendUnit.day => DateTime(t.year, t.month, t.day),
    // Weeks start on Monday.
    TrendUnit.week => DateTime(t.year, t.month, t.day - (t.weekday - 1)),
    TrendUnit.month => DateTime(t.year, t.month),
  };

  DateTime next(DateTime t) => switch (this) {
    TrendUnit.day => DateTime(t.year, t.month, t.day + 1),
    TrendUnit.week => DateTime(t.year, t.month, t.day + 7),
    TrendUnit.month => DateTime(t.year, t.month + 1),
  };

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// Axis label: "3 Nov", "Nov", "Jan 27" (a new year shows its year).
  String label(DateTime t, {bool withYear = false}) => switch (this) {
    TrendUnit.day || TrendUnit.week => '${t.day} ${_months[t.month - 1]}',
    TrendUnit.month => withYear ? '${_months[t.month - 1]} ${t.year % 100}' : _months[t.month - 1],
  };

  /// Tooltip / table label: "Week of 3 Nov", "November 2026".
  String longLabel(DateTime t) => switch (this) {
    TrendUnit.day => '${t.day} ${_months[t.month - 1]} ${t.year}',
    TrendUnit.week => 'Week of ${t.day} ${_months[t.month - 1]}',
    TrendUnit.month => '${_months[t.month - 1]} ${t.year}',
  };
}
