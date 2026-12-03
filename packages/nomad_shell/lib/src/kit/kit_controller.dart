import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../journey/carry_lookup.dart';

/// Owns the Kit's live state (handoff §7 P1, §2.3): what's carried (via
/// [CarryStore]), what's still flying, the "Added · …" flash and the tag bump.
///
/// Carry sequence (≈ 660 ms): token materialises at the button (120 ms,
/// scale 0.9 → 1) → flies to the Kit tag (420 ms; x easeOutCubic, y
/// easeInCubic, rotate 0 → −8°, scale 1 → 0.7) → lands (120 ms: tag bumps
/// 1 → 1.06 → 1, light haptic, count ticks, origin button becomes "In kit").
/// One token in flight at a time; further carries queue. Reduced motion: no
/// flight, the count ticks and "In kit" appears.
class KitController extends ChangeNotifier {
  KitController({required this.store, required this.lookup, required this.overlay}) {
    store.addListener(notifyListeners);
  }

  final CarryStore store;
  final CarryLookup lookup;

  /// Root navigator overlay (flights render above routes, below SOS).
  final OverlayState? Function() overlay;

  /// Attached to the Kit tag (or the docked slot): where tokens land.
  final GlobalKey tagKey = GlobalKey(debugLabel: 'kit-tag');

  final Map<CarryRef, GlobalKey> _markKeys = {};
  final Set<CarryRef> _inFlight = {};
  final Queue<_FlightJob> _queue = Queue();
  _FlightJob? _current;
  String? _flash;
  Timer? _flashTimer;
  int _bump = 0;

  /// Key for a row's "In kit" mark (reverse flight target).
  GlobalKey markKey(CarryRef ref) => _markKeys.putIfAbsent(ref, () => GlobalKey(debugLabel: 'mark:${ref.encoded}'));

  /// Count the tag shows: items still flying haven't landed yet.
  int get displayCount => store.length - _inFlight.length;

  bool isShownCarried(CarryRef ref) => store.contains(ref) && !_inFlight.contains(ref);
  bool isInFlight(CarryRef ref) => _inFlight.contains(ref);

  /// "Added · Dinner" for 2.4 s after a landing.
  String? get flash => _flash;

  /// Increments on every landing; the tag bumps when it changes.
  int get bump => _bump;

  /// Carry [ref]. [from] is the Carry button (flight origin).
  Future<void> carry(CarryRef ref, {BuildContext? from, required NomadMotion motion}) async {
    if (store.contains(ref)) return;
    final origin = _rectOf(from);
    // Listed in the Kit immediately (opening the Kit mid-flight shows it).
    final flies = !motion.reduced && origin != null && overlay() != null;
    if (flies) _inFlight.add(ref);
    store.add(ref);
    final item = await lookup.resolve(ref);
    final label = item?.tokenLabel ?? 'Item';
    if (!flies) {
      _land(ref, label, haptic: false);
      return;
    }
    _queue.add(_FlightJob(ref, label, item?.referenceCode ?? '', origin, motion));
    _next();
  }

  void uncarry(CarryRef ref) {
    _inFlight.remove(ref);
    store.remove(ref);
  }

  /// Navigating away mid-flight completes it instantly (and anything queued).
  void completeFlights() {
    _current?.complete();
    while (_queue.isNotEmpty) {
      final j = _queue.removeFirst();
      _land(j.ref, j.label, haptic: false);
    }
  }

  /// Reverse ("↳ on your line"): the token flies from the tag to the row's mark.
  void flyBack(CarryRef ref, {required NomadMotion motion}) {
    if (motion.reduced) return;
    final from = _rectOf(tagKey.currentContext);
    final to = _rectOf(_markKeys[ref]?.currentContext);
    final o = overlay();
    if (from == null || to == null || o == null) return;
    unawaited(
      lookup.resolve(ref).then((item) {
        late final OverlayEntry entry;
        entry = OverlayEntry(
          builder: (_) => _FlyingToken(
            label: item?.tokenLabel ?? 'Item',
            code: item?.referenceCode ?? '',
            from: from,
            to: to,
            reverse: true,
            onLand: () {},
            onDone: () => entry.remove(),
          ),
        );
        o.insert(entry);
      }),
    );
  }

  void _next() {
    if (_current != null || _queue.isEmpty) return;
    final job = _current = _queue.removeFirst();
    final o = overlay();
    final to = _rectOf(tagKey.currentContext);
    if (o == null || to == null) {
      _current = null;
      _land(job.ref, job.label, haptic: false);
      _next();
      return;
    }
    late final OverlayEntry entry;
    var landed = false;
    void land() {
      if (landed) return;
      landed = true;
      _land(job.ref, job.label, haptic: true);
    }

    job.complete = () {
      land();
      if (entry.mounted) entry.remove();
      _current = null;
    };
    entry = OverlayEntry(
      builder: (_) => _FlyingToken(
        label: job.label,
        code: job.code,
        from: job.origin,
        to: to,
        onLand: land,
        onDone: () {
          land();
          if (entry.mounted) entry.remove();
          _current = null;
          _next();
        },
      ),
    );
    o.insert(entry);
  }

  void _land(CarryRef ref, String label, {required bool haptic}) {
    _inFlight.remove(ref);
    _bump++;
    _flash = 'Added · $label';
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 2400), () {
      _flash = null;
      notifyListeners();
    });
    if (haptic) NomadHaptics.carry();
    notifyListeners();
  }

  static Rect? _rectOf(BuildContext? context) {
    final box = context?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  void dispose() {
    _flashTimer?.cancel();
    store.removeListener(notifyListeners);
    super.dispose();
  }
}

class _FlightJob {
  _FlightJob(this.ref, this.label, this.code, this.origin, this.motion);

  final CarryRef ref;
  final String label;
  final String code;
  final Rect origin;
  final NomadMotion motion;
  VoidCallback complete = () {};
}

/// The flying luggage tag. Transform + opacity only, in a RepaintBoundary.
class _FlyingToken extends StatefulWidget {
  const _FlyingToken({
    required this.label,
    required this.code,
    required this.from,
    required this.to,
    required this.onLand,
    required this.onDone,
    this.reverse = false,
  });

  final String label;
  final String code;
  final Rect from;
  final Rect to;
  final VoidCallback onLand;
  final VoidCallback onDone;
  final bool reverse;

  @override
  State<_FlyingToken> createState() => _FlyingTokenState();
}

class _FlyingTokenState extends State<_FlyingToken> with SingleTickerProviderStateMixin {
  // 120 materialise + 420 flight + 120 land.
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 660));
  bool _landed = false;

  static const _mat = 120 / 660;
  static const _fly = 540 / 660;

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      if (!_landed && _c.value >= _fly) {
        _landed = true;
        widget.onLand();
      }
    });
    _c.forward().whenCompleteOrCancel(widget.onDone);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Forward: from the button's left edge to the tag's icon.
    // Reverse: from the tag to the row's "In kit" mark.
    final from = widget.from, to = widget.to;
    final start = widget.reverse ? Offset(from.left + 8, from.top + 4) : Offset(from.left, from.center.dy - 16);
    final end = widget.reverse ? Offset(to.left, to.center.dy - 16) : Offset(to.left + 8, to.top + 4);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final t = _c.value;
          final m = (t / _mat).clamp(0.0, 1.0);
          final f = ((t - _mat) / (_fly - _mat)).clamp(0.0, 1.0);
          final l = ((t - _fly) / (1 - _fly)).clamp(0.0, 1.0);
          // Arc: x leads (easeOutCubic), y follows (easeInCubic).
          final x = start.dx + (end.dx - start.dx) * Curves.easeOutCubic.transform(f);
          final y = start.dy + (end.dy - start.dy) * Curves.easeInCubic.transform(f);
          final grow = 0.9 + 0.1 * Curves.easeOut.transform(m);
          final scale = grow * (widget.reverse ? 0.7 + 0.3 * f : 1 - 0.3 * f);
          final rotation = -8 * math.pi / 180 * (widget.reverse ? 1 - f : f);
          final opacity = 1 - l;
          return Stack(
            children: [
              Positioned(
                left: x,
                top: y,
                child: Opacity(
                  opacity: opacity,
                  child: Transform.rotate(
                    angle: rotation,
                    alignment: Alignment.centerLeft,
                    child: Transform.scale(scale: scale, alignment: Alignment.centerLeft, child: child),
                  ),
                ),
              ),
            ],
          );
        },
        child: RepaintBoundary(
          child: KitToken(label: widget.label, referenceCode: widget.code, variant: KitTokenVariant.flying),
        ),
      ),
    );
  }
}
