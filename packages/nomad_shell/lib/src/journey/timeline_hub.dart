import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

/// Merges every module's [TimelineSource] into one list (handoff §9.1).
/// Local streams only; re-subscribes with a fresh window on [refresh].
class TimelineHub extends ChangeNotifier implements ValueListenable<List<TimelineEntry>> {
  TimelineHub({required this.sources, required this.clock});

  final List<TimelineSource> sources;
  final DateTime Function() clock;

  /// Query window around now. Undated entries are expected in every query.
  static const lookBack = Duration(days: 7);
  static const lookAhead = Duration(days: 120);

  final Map<int, List<TimelineEntry>> _latest = {};
  final List<StreamSubscription<List<TimelineEntry>>> _subs = [];
  List<TimelineEntry> _value = const [];
  bool _disposed = false;

  @override
  List<TimelineEntry> get value => _value;

  /// Every source has emitted at least once (until then, show the skeleton).
  bool get ready => _latest.length == sources.length;

  void start() => refresh();

  void refresh() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    final now = clock();
    for (var i = 0; i < sources.length; i++) {
      _subs.add(
        sources[i]
            .entriesBetween(now.subtract(lookBack), now.add(lookAhead))
            .listen(
              (list) {
                _latest[i] = list;
                _combine();
              },
              onError: (Object e, StackTrace s) {
                // A failing module must not empty the line; keep its last value.
                debugPrint('TimelineSource ${sources[i].runtimeType} failed: $e');
                _latest.putIfAbsent(i, () => const []);
                _combine();
              },
            ),
      );
    }
    if (sources.isEmpty) _combine();
  }

  void _combine() {
    final seen = <String>{};
    _value = [
      for (final list in _latest.values)
        for (final e in list)
          if (seen.add(e.id)) e,
    ];
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }
}
