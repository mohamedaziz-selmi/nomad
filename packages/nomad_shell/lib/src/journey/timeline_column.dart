import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'timeline_model.dart';

enum PathNode { none, past, now, stop, focus, overlap, cancelled, end }

/// How one row joins the line.
@immutable
class RowPathSpec {
  const RowPathSpec({
    required this.id,
    this.node = PathNode.none,
    this.nodeY = 17,
    this.above = PathZone.future,
    this.below = PathZone.future,
    this.strand = StrandPart.none,
    this.tetherY,
  });

  /// Stable id, used to animate rows that move (FLIP).
  final Object id;
  final PathNode node;

  /// Node centre, from the top of the row.
  final double nodeY;
  final PathZone above;
  final PathZone below;
  final StrandPart strand;

  /// Dotted tether from the line to an undated card, at this y.
  final double? tetherY;

  @override
  bool operator ==(Object other) =>
      other is RowPathSpec &&
      other.id == id &&
      other.node == node &&
      other.nodeY == nodeY &&
      other.above == above &&
      other.below == below &&
      other.strand == strand &&
      other.tetherY == tetherY;

  @override
  int get hashCode => Object.hash(id, node, nodeY, above, below, strand, tetherY);
}

@immutable
class TimelinePathStyle {
  const TimelinePathStyle({
    required this.x,
    required this.travelled,
    required this.future,
    required this.highlight,
    required this.nodeFill,
    required this.stopRing,
    required this.focusRing,
    required this.nowRing,
    required this.cancelledRing,
    required this.pastFill,
    required this.tether,
  });

  /// Line centre from the left edge (path column / 2).
  final double x;
  final Color travelled;
  final Color future;
  final Color highlight;
  final Color nodeFill;
  final Color stopRing;
  final Color focusRing;
  final Color nowRing;
  final Color cancelledRing;
  final Color pastFill;
  final Color tether;

  static const double stroke = 2;

  @override
  bool operator ==(Object other) =>
      other is TimelinePathStyle &&
      other.x == x &&
      other.travelled == travelled &&
      other.future == future &&
      other.highlight == highlight &&
      other.nodeFill == nodeFill &&
      other.stopRing == stopRing &&
      other.focusRing == focusRing &&
      other.nowRing == nowRing &&
      other.cancelledRing == cancelledRing &&
      other.pastFill == pastFill &&
      other.tether == tether;

  @override
  int get hashCode => Object.hash(
    x,
    travelled,
    future,
    highlight,
    nodeFill,
    stopRing,
    focusRing,
    nowRing,
    cancelledRing,
    pastFill,
    tether,
  );
}

/// Attaches a [RowPathSpec] to a row of [TimelineColumn].
class TimelineSlot extends ParentDataWidget<TimelineParentData> {
  const TimelineSlot({super.key, required this.spec, required super.child});

  final RowPathSpec spec;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as TimelineParentData;
    if (data.spec != spec) {
      data.spec = spec;
      final parent = renderObject.parent;
      if (parent is RenderObject) parent.markNeedsLayout();
    }
  }

  @override
  Type get debugTypicalAncestorWidgetClass => TimelineColumn;
}

class TimelineParentData extends ContainerBoxParentData<RenderBox> {
  RowPathSpec? spec;

  /// FLIP: where the row was painted before it moved, relative to now.
  double fromDy = 0;
}

/// Lays rows out top to bottom and paints the Journey line behind them
/// (handoff §6 JourneyTimeline, §7 P2): travelled / future / highlighted
/// segments, the dashed current from Now to the focus stop, stitches beside
/// cancelled rows, a second strand beside overlaps, and the nodes.
///
/// Rows that move between data updates glide to their new place ([moves]);
/// rows are expected to sit in RepaintBoundaries so path frames don't repaint them.
class TimelineColumn extends MultiChildRenderObjectWidget {
  const TimelineColumn({
    super.key,
    required this.style,
    required this.flow,
    required this.flowing,
    this.moves,
    super.children,
  });

  final TimelinePathStyle style;

  /// 0 → 1 per dash cycle while [flowing].
  final Animation<double> flow;
  final bool flowing;

  /// Drives FLIP moves; null disables them (reduced motion).
  final AnimationController? moves;

  @override
  RenderTimelineColumn createRenderObject(BuildContext context) =>
      RenderTimelineColumn(style: style, flow: flow, flowing: flowing, moves: moves);

  @override
  void updateRenderObject(BuildContext context, RenderTimelineColumn renderObject) {
    renderObject
      ..style = style
      ..flow = flow
      ..flowing = flowing
      ..moves = moves;
  }
}

class RenderTimelineColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, TimelineParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, TimelineParentData> {
  RenderTimelineColumn({required this._style, required this._flow, required this._flowing, this._moves});

  TimelinePathStyle _style;
  set style(TimelinePathStyle v) {
    if (v == _style) return;
    _style = v;
    markNeedsPaint();
  }

  Animation<double> _flow;
  set flow(Animation<double> v) {
    if (v == _flow) return;
    if (attached) _flow.removeListener(markNeedsPaint);
    _flow = v;
    if (attached) _flow.addListener(markNeedsPaint);
  }

  bool _flowing;
  set flowing(bool v) {
    if (v == _flowing) return;
    _flowing = v;
    markNeedsPaint();
  }

  AnimationController? _moves;
  set moves(AnimationController? v) {
    if (v == _moves) return;
    if (attached) _detachMoves();
    _moves = v;
    if (attached) _attachMoves();
  }

  final Map<Object, double> _lastY = {};
  List<Object> _lastOrder = const [];
  bool _movePending = false;

  void _attachMoves() {
    _moves?.addListener(markNeedsPaint);
    _moves?.addStatusListener(_onMoveStatus);
  }

  void _detachMoves() {
    _moves?.removeListener(markNeedsPaint);
    _moves?.removeStatusListener(_onMoveStatus);
  }

  void _onMoveStatus(AnimationStatus s) {
    if (s != AnimationStatus.completed) return;
    var child = firstChild;
    while (child != null) {
      final d = child.parentData! as TimelineParentData;
      d.fromDy = 0;
      child = d.nextSibling;
    }
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _flow.addListener(markNeedsPaint);
    _attachMoves();
  }

  @override
  void detach() {
    _flow.removeListener(markNeedsPaint);
    _detachMoves();
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! TimelineParentData) child.parentData = TimelineParentData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final childConstraints = BoxConstraints.tightFor(width: width);
    var y = 0.0;
    final newY = <Object, double>{};
    final order = <Object>[];
    var child = firstChild;
    while (child != null) {
      final d = child.parentData! as TimelineParentData;
      child.layout(childConstraints, parentUsesSize: true);
      d.offset = Offset(0, y);
      final id = d.spec?.id;
      if (id != null) {
        newY[id] = y;
        order.add(id);
      }
      y += child.size.height;
      child = d.nextSibling;
    }
    size = constraints.constrain(Size(width, y));

    // FLIP only when rows changed order. Rows that shift because a neighbour is
    // growing or collapsing already move smoothly with it.
    if (_moves != null && _reordered(_lastOrder, order)) {
      final t = _moveT;
      child = firstChild;
      while (child != null) {
        final d = child.parentData! as TimelineParentData;
        final old = _lastY[d.spec?.id];
        if (old != null) {
          final paintedBefore = old + d.fromDy * (1 - t);
          d.fromDy = paintedBefore - d.offset.dy;
        } else {
          d.fromDy = 0;
        }
        child = d.nextSibling;
      }
      if (!_movePending) {
        _movePending = true;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _movePending = false;
          _moves?.forward(from: 0);
        });
      }
    }
    _lastY
      ..clear()
      ..addAll(newY);
    _lastOrder = order;
  }

  /// True if two ids present in both lists swapped relative order.
  static bool _reordered(List<Object> before, List<Object> after) {
    if (before.isEmpty) return false;
    final common = after.toSet().intersection(before.toSet());
    final a = [
      for (final id in before)
        if (common.contains(id)) id,
    ];
    final b = [
      for (final id in after)
        if (common.contains(id)) id,
    ];
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return true;
    }
    return false;
  }

  double get _moveT {
    final m = _moves;
    if (m == null) return 1;
    return _movePending ? 0 : m.value;
  }

  double _paintedTop(RenderBox child) {
    final d = child.parentData! as TimelineParentData;
    return d.offset.dy + d.fromDy * (1 - _moveT);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    _paintPath(canvas);
    canvas.restore();
    var child = firstChild;
    while (child != null) {
      final d = child.parentData! as TimelineParentData;
      context.paintChild(child, offset + Offset(0, _paintedTop(child)));
      child = d.nextSibling;
    }
  }

  void _paintPath(Canvas canvas) {
    final s = _style;
    final x = s.x;
    final nodes = <(PathNode, double)>[];
    var child = firstChild;
    while (child != null) {
      final d = child.parentData! as TimelineParentData;
      final spec = d.spec;
      if (spec != null) {
        final top = _paintedTop(child);
        final bottom = top + child.size.height;
        final nodeY = top + spec.nodeY;
        _segment(canvas, top, nodeY, spec.above);
        _segment(canvas, nodeY, bottom, spec.below);
        _strand(canvas, spec.strand, top, nodeY, bottom);
        if (spec.tetherY case final ty?) _tether(canvas, top + ty);
        if (spec.node != PathNode.none) nodes.add((spec.node, nodeY));
      }
      child = d.nextSibling;
    }
    for (final (node, y) in nodes) {
      _node(canvas, node, Offset(x, y));
    }
  }

  Paint _line(Color c, [double w = TimelinePathStyle.stroke]) => Paint()
    ..color = c
    ..strokeWidth = w
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.butt;

  void _segment(Canvas canvas, double y0, double y1, PathZone zone) {
    if (y1 <= y0) return;
    final s = _style;
    switch (zone) {
      case PathZone.none:
        return;
      case PathZone.travelled:
        canvas.drawLine(Offset(s.x, y0), Offset(s.x, y1), _line(s.travelled));
      case PathZone.future:
        canvas.drawLine(Offset(s.x, y0), Offset(s.x, y1), _line(s.future));
      case PathZone.stitched:
        _dashes(canvas, y0, y1, s.travelled, on: 3, period: 7, phase: 0);
      case PathZone.highlighted:
        if (_flowing) {
          // The current flows downwards, Now → focus stop.
          canvas.drawLine(Offset(s.x, y0), Offset(s.x, y1), _line(s.highlight.withValues(alpha: 0.3)));
          _dashes(canvas, y0, y1, s.highlight, on: 6, period: 10, phase: _flow.value * 10);
        } else {
          canvas.drawLine(Offset(s.x, y0), Offset(s.x, y1), _line(s.highlight));
        }
    }
  }

  /// Dashes positioned in timeline coordinates, so the pattern is continuous
  /// across rows and moves as one when [phase] changes.
  void _dashes(
    Canvas canvas,
    double y0,
    double y1,
    Color c, {
    required double on,
    required double period,
    required double phase,
  }) {
    final p = _line(c);
    var y = ((y0 - phase) / period).floorToDouble() * period + phase;
    while (y < y1) {
      final a = math.max(y, y0), b = math.min(y + on, y1);
      if (b > a) canvas.drawLine(Offset(_style.x, a), Offset(_style.x, b), p);
      y += period;
    }
  }

  void _strand(Canvas canvas, StrandPart part, double top, double nodeY, double bottom) {
    if (part == StrandPart.none) return;
    final s = _style;
    final x2 = s.x + 8;
    final paint = _line(s.nowRing.withValues(alpha: 0.7));
    final path = Path();
    switch (part) {
      case StrandPart.start:
        path
          ..moveTo(s.x, nodeY)
          ..cubicTo(s.x, nodeY + 8, x2, nodeY + 6, x2, nodeY + 14)
          ..lineTo(x2, bottom);
      case StrandPart.middle:
        path
          ..moveTo(x2, top)
          ..lineTo(x2, bottom);
      case StrandPart.end:
        path
          ..moveTo(x2, top)
          ..lineTo(x2, nodeY - 14)
          ..cubicTo(x2, nodeY - 6, s.x, nodeY - 8, s.x, nodeY);
      case StrandPart.none:
        return;
    }
    canvas.drawPath(path, paint);
  }

  void _tether(Canvas canvas, double y) {
    final s = _style;
    final p = Paint()..color = s.tether;
    // From the line to the card, which starts 12 dp past the path column.
    for (var dx = 4.0; dx < s.x + 10; dx += 4) {
      canvas.drawCircle(Offset(s.x + dx, y), 1, p);
    }
  }

  void _node(Canvas canvas, PathNode node, Offset c) {
    final s = _style;
    final fill = Paint()..color = s.nodeFill;
    switch (node) {
      case PathNode.none:
        return;
      case PathNode.past:
        canvas.drawCircle(c, 6, Paint()..color = s.pastFill);
      case PathNode.now:
        canvas
          ..drawCircle(c, 16, fill)
          ..drawCircle(c, 16, _line(s.nowRing, 1.5));
        final arrow = Paint()..color = s.nowRing;
        canvas.drawLine(
          c + const Offset(0, -6.9),
          c + const Offset(0, 0.5),
          _line(s.nowRing, 2.2)..strokeCap = StrokeCap.round,
        );
        canvas.drawPath(
          Path()
            ..moveTo(c.dx - 5.1, c.dy - 0.4)
            ..lineTo(c.dx + 5.1, c.dy - 0.4)
            ..lineTo(c.dx, c.dy + 6.9)
            ..close(),
          arrow,
        );
      case PathNode.stop:
        canvas
          ..drawCircle(c, 7, fill)
          ..drawCircle(c, 6, _line(s.stopRing));
      case PathNode.focus:
        canvas
          ..drawCircle(c, 7, fill)
          ..drawCircle(c, 5.5, _line(s.focusRing, 3));
      case PathNode.overlap:
        canvas
          ..drawCircle(c, 7, fill)
          ..drawCircle(c, 6, _line(s.nowRing));
      case PathNode.cancelled:
        canvas
          ..drawCircle(c, 7, fill)
          ..drawCircle(c, 6, _line(s.cancelledRing, 1.5));
      case PathNode.end:
        canvas.drawLine(c + const Offset(-7, 0), c + const Offset(7, 0), _line(s.future)..strokeCap = StrokeCap.round);
    }
  }
}
