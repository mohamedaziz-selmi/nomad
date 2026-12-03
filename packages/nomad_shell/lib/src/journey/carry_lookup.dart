import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

/// Resolves [CarryItem]s for timeline rows through each module's
/// [CarryProvider] (local reads), caching results. Used for the
/// reference-only state; the Kit itself arrives in Phase 3.
class CarryLookup extends ChangeNotifier {
  CarryLookup(this.providers);

  final Map<String, CarryProvider> providers;
  final Map<CarryRef, CarryItem?> _cache = {};
  final Set<CarryRef> _loading = {};
  bool _disposed = false;

  CarryItem? itemFor(CarryRef ref) {
    if (_cache.containsKey(ref)) return _cache[ref];
    final provider = providers[ref.moduleId];
    if (provider == null) {
      // No module answers for it any more: show it as unavailable, never silently count it.
      _cache[ref] = null;
      return null;
    }
    if (!_loading.add(ref)) return null;
    unawaited(
      provider.resolve(ref).then((item) => item, onError: (Object _) => null).then((item) {
        _loading.remove(ref);
        _cache[ref] = item;
        if (!_disposed) notifyListeners();
      }),
    );
    return null;
  }

  /// Awaitable read (cache first).
  Future<CarryItem?> resolve(CarryRef ref) async {
    if (_cache.containsKey(ref)) return _cache[ref];
    final provider = providers[ref.moduleId];
    if (provider == null) return null;
    try {
      final item = await provider.resolve(ref);
      _cache[ref] = item;
      return item;
    } catch (_) {
      return null;
    }
  }

  CarryProvider? providerFor(CarryRef ref) => providers[ref.moduleId];

  /// Resolved (possibly to null = deleted) at least once.
  bool isKnown(CarryRef ref) => _cache.containsKey(ref);

  /// Data changed somewhere: resolve again on next read.
  void invalidate() {
    _cache.clear();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
