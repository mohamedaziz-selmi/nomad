import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../feedback_filter_bar.dart';
import '../feedback_models.dart';
import '../feedback_query.dart';
import '../feedback_repository.dart';
import '../feedback_widgets.dart';
import 'quality_analytics.dart';
import 'quality_report_pdf.dart';

/// Chart colours: the validated categorical slots (checked on NOMAD's own
/// card surfaces in both themes), the success/critical text for changes.
class _Palette {
  const _Palette._(this.series, this.better, this.worse, this.onYellow);

  static _Palette of(BuildContext context) => Theme.of(context).brightness == Brightness.dark
      ? const _Palette._(
          [Color(0xFF3987E5), Color(0xFFD95926), Color(0xFF199E70), Color(0xFFC98500)],
          Color(0xFF0CA30C),
          Color(0xFFE66767),
          Color(0xFF0B0B0B),
        )
      : const _Palette._(
          [Color(0xFF2A78D6), Color(0xFFEB6834), Color(0xFF1BAF7A), Color(0xFFEDA100)],
          Color(0xFF006300),
          Color(0xFFD03B3B),
          Color(0xFF0B0B0B),
        );

  /// Slot 1..4 in fixed order; slot 1 is also the single-series colour.
  final List<Color> series;
  final Color better;
  final Color worse;

  /// Label colour inside the yellow (slot 4) segment.
  final Color onYellow;

  /// Each status keeps its colour whatever the filter (colour follows the entity).
  Color status(ComplaintStatus status) => series[status.index];

  Color labelOn(ComplaintStatus status) => status == ComplaintStatus.closed ? onYellow : Colors.white;
}

String _statusLabel(ComplaintStatus status) => status.label;

/// Key performance indicators and charts for the quality team, for one
/// period and service, with a downloadable PDF report.
class QualityAnalyticsPage extends StatefulWidget {
  const QualityAnalyticsPage({
    super.key,
    required this.repository,
    this.period = QualityPeriod.month,
    this.service,
    this.now,
  });

  final FeedbackRepository repository;
  final QualityPeriod period;
  final FeedbackServiceType? service;

  /// Tests pin the clock.
  final DateTime Function()? now;

  @override
  State<QualityAnalyticsPage> createState() => _QualityAnalyticsPageState();
}

class _QualityAnalyticsPageState extends State<QualityAnalyticsPage> {
  late QualityPeriod _period = widget.period;
  late FeedbackServiceType? _service = widget.service;
  late Future<(List<ServiceReview>, List<Complaint>)> _records = _load();
  bool _exporting = false;

  Future<(List<ServiceReview>, List<Complaint>)> _load() async {
    final results = await Future.wait<Object>([widget.repository.allReviews(), widget.repository.allComplaints()]);
    return (results[0] as List<ServiceReview>, results[1] as List<Complaint>);
  }

  Future<void> _export(QualityAnalytics analytics) async {
    setState(() => _exporting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final saved = await downloadQualityReport(analytics);
      messenger.showSnackBar(
        SnackBar(
          content: Text(saved == null ? 'The report could not be saved on this device.' : 'Report saved to $saved.'),
        ),
      );
    } catch (error) {
      messenger.showSnackBar(const SnackBar(content: Text('The report could not be created. Please try again.')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: FutureBuilder<(List<ServiceReview>, List<Complaint>)>(
        future: _records,
        builder: (context, snapshot) {
          final margin = NomadLayout.of(context).screenMargin;
          QualityAnalytics? analytics;
          if (snapshot.data case (final reviews, final complaints)) {
            analytics = QualityAnalytics.compute(
              reviews: reviews,
              complaints: complaints,
              period: _period,
              service: _service,
              now: widget.now?.call() ?? DateTime.now(),
            );
          }
          return CustomScrollView(
            slivers: [
              NomadSliverAppBar(kicker: 'QUALITY', title: 'Analytics', onBack: () => Navigator.of(context).maybePop()),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(margin, 8, margin, 32),
                sliver: SliverList.list(
                  children: [
                    FeedbackPills(
                      filters: [
                        FeedbackFilter.choice<QualityPeriod>(
                          label: 'Period',
                          values: QualityPeriod.values,
                          value: _period,
                          describe: (p) => p.label,
                          onChanged: (p) => setState(() => _period = p),
                        ),
                        FeedbackFilter.of<FeedbackServiceType>(
                          label: 'Service',
                          values: FeedbackServiceType.values,
                          value: _service,
                          describe: (t) => t.label,
                          onChanged: (t) => setState(() => _service = t),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    NomadButton(
                      key: const Key('quality-report-download'),
                      label: _exporting ? 'Creating report…' : 'Download PDF report',
                      icon: NomadGlyphs.copy,
                      expand: true,
                      onPressed: analytics == null || _exporting ? null : () => _export(analytics!),
                    ),
                    const SizedBox(height: 18),
                    if (snapshot.hasError)
                      NomadErrorCard(
                        message: 'Could not load the records: ${snapshot.error}',
                        actionLabel: 'Try again',
                        onAction: () => setState(() {
                          _records = _load();
                        }),
                      )
                    else if (analytics == null)
                      const Center(
                        child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
                      )
                    else ...[
                      _Indicators(analytics: analytics),
                      const SizedBox(height: 16),
                      _RatingsOverTime(analytics: analytics),
                      const SizedBox(height: 16),
                      _ComplaintsByStatus(analytics: analytics),
                      const SizedBox(height: 16),
                      _ComplaintsByCategory(analytics: analytics),
                      const SizedBox(height: 12),
                      NomadText(
                        'Showing ${analytics.selectionLabel}. Ratings include published and pending reviews; hidden ones are left out.',
                        spec: NomadTypeTokens.labelMicro,
                        color: c.inkTertiary,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- KPIs

class _Indicators extends StatelessWidget {
  const _Indicators({required this.analytics});

  final QualityAnalytics analytics;

  @override
  Widget build(BuildContext context) {
    final compared = analytics.period.days == null ? null : 'vs previous ${analytics.period.days} days';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const NomadText('Key performance indicators', spec: NomadTypeTokens.titleM),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 10.0;
            final columns = constraints.maxWidth >= 560 ? 3 : 2;
            final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final indicator in analytics.indicators)
                  SizedBox(
                    width: width,
                    child: _IndicatorTile(indicator: indicator, compared: compared),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _IndicatorTile extends StatelessWidget {
  const _IndicatorTile({required this.indicator, required this.compared});

  final QualityIndicator indicator;
  final String? compared;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final palette = _Palette.of(context);
    final change = indicator.changeLabel;
    final improved = indicator.improved;
    final changeColor = improved == null ? c.inkSecondary : (improved ? palette.better : palette.worse);
    final arrow = switch (indicator.change) {
      null => null,
      final d when d > 0 => Icons.arrow_upward_rounded,
      final d when d < 0 => Icons.arrow_downward_rounded,
      _ => Icons.remove_rounded,
    };
    return Semantics(
      label:
          '${indicator.label}: ${indicator.display}'
          '${change == null ? '' : ', $change $compared${improved == null ? '' : (improved ? ', better' : ', worse')}'}',
      excludeSemantics: true,
      child: NomadCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadText(indicator.label, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary, maxLines: 1),
            const SizedBox(height: 6),
            NomadText(indicator.display, spec: NomadTypeTokens.titleL, maxLines: 1),
            const SizedBox(height: 4),
            if (change != null)
              Row(
                children: [
                  Icon(arrow, size: 14, color: changeColor),
                  const SizedBox(width: 2),
                  Flexible(
                    child: NomadText(
                      '$change ${improved == null ? '' : (improved ? 'better' : 'worse')}',
                      spec: NomadTypeTokens.bodyS,
                      color: changeColor,
                      maxLines: 1,
                    ),
                  ),
                ],
              )
            else
              NomadText(indicator.note ?? ' ', spec: NomadTypeTokens.bodyS, color: c.inkTertiary, maxLines: 1),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- chart card

/// A titled chart with a table view of the same numbers (for screen readers,
/// colour-blind readers and exact values).
class _ChartCard extends StatefulWidget {
  const _ChartCard({required this.title, required this.subtitle, required this.chart, required this.table, this.empty});

  final String title;
  final String subtitle;
  final Widget chart;
  final List<(String, String)> table;

  /// Shown instead of the chart when there is nothing to draw.
  final String? empty;

  @override
  State<_ChartCard> createState() => _ChartCardState();
}

class _ChartCardState extends State<_ChartCard> {
  bool _table = false;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return NomadCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NomadText(widget.title, spec: NomadTypeTokens.titleM),
                    const SizedBox(height: 2),
                    NomadText(widget.subtitle, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                  ],
                ),
              ),
              if (widget.empty == null)
                TextButton(
                  onPressed: () => setState(() => _table = !_table),
                  style: TextButton.styleFrom(foregroundColor: c.accentMeadow, visualDensity: VisualDensity.compact),
                  child: Text(_table ? 'Chart' : 'Table'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (widget.empty != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: NomadText(widget.empty!, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
            )
          else if (_table)
            Column(
              children: [
                for (final (label, value) in widget.table)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: c.lineHairline)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          Expanded(child: NomadText(label, spec: NomadTypeTokens.bodyS)),
                          NomadText(value, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                        ],
                      ),
                    ),
                  ),
              ],
            )
          else
            widget.chart,
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- ratings over time

class _RatingsOverTime extends StatelessWidget {
  const _RatingsOverTime({required this.analytics});

  final QualityAnalytics analytics;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final palette = _Palette.of(context);
    final points = analytics.ratingTrend;
    final unit = analytics.trendUnit;
    final hasData = points.any((p) => p.average != null);
    final unitName = switch (unit) {
      TrendUnit.day => 'day',
      TrendUnit.week => 'week',
      TrendUnit.month => 'month',
    };
    // A few readable ticks, never one per bucket on a long range.
    final step = (points.length / 5).ceil().clamp(1, 1000);
    final spansYears = points.isNotEmpty && points.first.start.year != points.last.start.year;
    final axis = TextStyle(fontSize: 11, color: c.inkTertiary);

    Widget bottomTitle(double value, TitleMeta meta) {
      final i = value.round();
      if (i < 0 || i >= points.length || i % step != 0) return const SizedBox.shrink();
      return SideTitleWidget(
        meta: meta,
        child: Text(unit.label(points[i].start, withYear: spansYears), style: axis),
      );
    }

    final titles = FlTitlesData(
      topTitles: const AxisTitles(),
      rightTitles: const AxisTitles(),
      bottomTitles: AxisTitles(
        sideTitles: SideTitles(showTitles: true, reservedSize: 26, interval: 1, getTitlesWidget: bottomTitle),
      ),
    );
    final grid = FlGridData(
      drawVerticalLine: false,
      horizontalInterval: 1,
      getDrawingHorizontalLine: (_) => FlLine(color: c.lineHairline, strokeWidth: 1),
    );
    final tooltipColor = c.inkPrimary;
    final tooltipText = TextStyle(color: c.surfaceCard, fontSize: 12, fontWeight: FontWeight.w600);

    return _ChartCard(
      title: 'Ratings over time',
      subtitle: 'Average star rating (1–5) per $unitName',
      empty: hasData ? null : 'No reviews in this selection yet.',
      table: [
        for (final p in points)
          if (p.count > 0)
            (
              unit.longLabel(p.start),
              '${p.average!.toStringAsFixed(1)} / 5 · ${p.count} review${p.count == 1 ? '' : 's'}',
            ),
      ],
      chart: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 190,
            child: LineChart(
              LineChartData(
                minX: 0,
                maxX: (points.length - 1).toDouble().clamp(1, double.infinity),
                minY: 1,
                maxY: 5,
                gridData: grid,
                borderData: FlBorderData(show: false),
                titlesData: titles.copyWith(
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 28,
                      interval: 1,
                      getTitlesWidget: (value, meta) => SideTitleWidget(
                        meta: meta,
                        child: Text('${value.round()}', style: axis),
                      ),
                    ),
                  ),
                ),
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => tooltipColor,
                    fitInsideHorizontally: true,
                    fitInsideVertically: true,
                    getTooltipItems: (spots) => [
                      for (final spot in spots)
                        LineTooltipItem(
                          '${unit.longLabel(points[spot.x.round()].start)}\n'
                          '${spot.y.toStringAsFixed(1)} / 5 · ${points[spot.x.round()].count} reviews',
                          tooltipText,
                        ),
                    ],
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: [
                      for (var i = 0; i < points.length; i++)
                        points[i].average == null ? FlSpot.nullSpot : FlSpot(i.toDouble(), points[i].average!),
                    ],
                    color: palette.series[0],
                    barWidth: 2,
                    isCurved: false,
                    dotData: FlDotData(
                      getDotPainter: (spot, _, _, _) => FlDotCirclePainter(
                        radius: 4,
                        color: palette.series[0],
                        strokeWidth: 2,
                        strokeColor: c.surfaceCard,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          NomadText('Reviews per $unitName', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
          const SizedBox(height: 8),
          SizedBox(
            height: 96,
            child: BarChart(
              BarChartData(
                minY: 0,
                gridData: grid.copyWith(
                  horizontalInterval: _niceInterval(points.fold<int>(0, (m, p) => p.count > m ? p.count : m)),
                ),
                borderData: FlBorderData(show: false),
                titlesData: titles.copyWith(
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 28,
                      interval: _niceInterval(points.fold<int>(0, (m, p) => p.count > m ? p.count : m)),
                      getTitlesWidget: (value, meta) => SideTitleWidget(
                        meta: meta,
                        child: Text('${value.round()}', style: axis),
                      ),
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => tooltipColor,
                    fitInsideHorizontally: true,
                    fitInsideVertically: true,
                    getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                      '${unit.longLabel(points[group.x].start)}\n${rod.toY.round()} reviews',
                      tooltipText,
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < points.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: points[i].count.toDouble(),
                          color: palette.series[0],
                          width: points.length > 20 ? 6 : 12,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static double _niceInterval(int max) => max <= 4 ? 1 : (max / 4).ceilToDouble();
}

// ---------------------------------------------------------------- complaints by status

class _ComplaintsByStatus extends StatelessWidget {
  const _ComplaintsByStatus({required this.analytics});

  final QualityAnalytics analytics;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final palette = _Palette.of(context);
    final total = analytics.complaints.length;
    final parts = [
      for (final (status, count) in analytics.statuses)
        if (count > 0) (status, count),
    ];
    String share(int count) => total == 0 ? '0%' : '${(count * 100 / total).round()}%';
    return _ChartCard(
      title: 'Complaints by status',
      subtitle: '$total complaint${total == 1 ? '' : 's'} in this selection',
      empty: total == 0 ? 'No complaints in this selection.' : null,
      table: [for (final (status, count) in analytics.statuses) (_statusLabel(status), '$count · ${share(count)}')],
      chart: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // One whole, split by status: a tall segmented bar, 2 px gaps between parts.
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 32,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final gaps = (parts.length - 1) * 2.0;
                  return Row(
                    children: [
                      for (var i = 0; i < parts.length; i++) ...[
                        if (i > 0) const SizedBox(width: 2),
                        SizedBox(
                          width: (constraints.maxWidth - gaps) * parts[i].$2 / total,
                          child: Tooltip(
                            message: '${_statusLabel(parts[i].$1)}: ${parts[i].$2} (${share(parts[i].$2)})',
                            child: ColoredBox(
                              color: palette.status(parts[i].$1),
                              child: Center(
                                child: (constraints.maxWidth - gaps) * parts[i].$2 / total >= 34
                                    ? Text(
                                        '${parts[i].$2}',
                                        style: TextStyle(
                                          color: palette.labelOn(parts[i].$1),
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Legend: every status, with its count, so colour never carries it alone.
          for (final (status, count) in analytics.statuses)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(color: palette.status(status), borderRadius: BorderRadius.circular(3)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: NomadText(_statusLabel(status), spec: NomadTypeTokens.bodyS)),
                  NomadText('$count · ${share(count)}', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- complaints by category

class _ComplaintsByCategory extends StatelessWidget {
  const _ComplaintsByCategory({required this.analytics});

  final QualityAnalytics analytics;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final palette = _Palette.of(context);
    final categories = analytics.categories;
    final max = categories.isEmpty ? 0 : categories.first.$2;
    final total = analytics.complaints.length;
    return _ChartCard(
      title: 'Complaints by category',
      subtitle: 'Most frequent first',
      empty: categories.isEmpty ? 'No complaints in this selection.' : null,
      table: [for (final (category, count) in categories) (category, '$count · ${(count * 100 / total).round()}%')],
      // Ranked horizontal bars on one baseline, one hue, values printed.
      chart: Column(
        children: [
          for (final (category, count) in categories)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(
                label: '$category: $count complaints',
                excludeSemantics: true,
                child: Row(
                  children: [
                    SizedBox(width: 118, child: NomadText(category, spec: NomadTypeTokens.bodyS, maxLines: 2)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) => Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            height: 14,
                            width: (constraints.maxWidth * count / max).clamp(4, constraints.maxWidth),
                            decoration: BoxDecoration(
                              color: palette.series[0],
                              borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 28,
                      child: NomadText(
                        '$count',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (analytics.urgentOpen.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.priority_high_rounded, size: 16, color: palette.worse),
                const SizedBox(width: 4),
                Expanded(
                  child: NomadText(
                    '${analytics.urgentOpen.length} open high or critical complaint'
                    '${analytics.urgentOpen.length == 1 ? '' : 's'}: ${analytics.urgentOpen.first.title}'
                    '${analytics.urgentOpen.length > 1 ? ' and more' : ''} (${feedbackDate(analytics.urgentOpen.first.createdAt)})',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
