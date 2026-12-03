import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'nomad_button.dart';

import '../icons/nomad_icon.dart';
import '../theme/nomad_motion.dart';
import '../theme/nomad_space.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';

/// One picture in [NomadHeroSlides].
@immutable
class NomadSlide {
  const NomadSlide(this.asset, {this.package, this.focus = Alignment.center, this.wide = false, required this.about});

  final String asset;
  final String? package;

  /// Which part of the picture stays in frame (it's cropped to cover the stage).
  final Alignment focus;

  /// Wider than tall: decoded by height instead of width, so it stays sharp.
  final bool wide;

  /// What it shows, for screen readers.
  final String about;
}

/// A slideshow at the top of a screen (Care, Me): the same stage as Journey's
/// hero (status-bar scrim at the top, a long fade into the ground) with
/// several pictures. Swipe between them; every [interval] the next one slides
/// in, but never while a finger is down, with reduced motion, or while the
/// tab is hidden. Dots show where you are.
class NomadHeroSlides extends StatefulWidget {
  const NomadHeroSlides({
    super.key,
    required this.slides,
    required this.height,
    this.interval = const Duration(seconds: 7),
    this.fade = 96,
    this.onBack,
    this.backLabel = 'Back',
  });

  final List<NomadSlide> slides;
  final double height;
  final Duration interval;

  /// Height of the fade into the ground.
  final double fade;

  /// A back control over the art, top-left (the screen has no app bar).
  final VoidCallback? onBack;
  final String backLabel;

  @override
  State<NomadHeroSlides> createState() => _NomadHeroSlidesState();
}

class _NomadHeroSlidesState extends State<NomadHeroSlides> {
  // Starts far from 0 so it can be swiped either way, endlessly.
  static const _start = 1000;
  late final PageController _pages = PageController(initialPage: _start * widget.slides.length);
  Timer? _timer;
  bool _touching = false;
  ValueListenable<TickerModeData>? _visible;
  int _index = 0;

  int get _count => widget.slides.length;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible?.removeListener(_restart);
    _visible = TickerMode.getValuesNotifier(context);
    _visible?.addListener(_restart);
    _restart();
  }

  @override
  void didUpdateWidget(NomadHeroSlides old) {
    super.didUpdateWidget(old);
    if (old.interval != widget.interval || old.slides.length != widget.slides.length) _restart();
  }

  @override
  void dispose() {
    _visible?.removeListener(_restart);
    _timer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  bool get _mayMove =>
      mounted && _count > 1 && !_touching && !NomadMotion.of(context).reduced && (_visible?.value.enabled ?? true);

  void _restart() {
    _timer?.cancel();
    _timer = null;
    if (!_mayMove) return;
    _timer = Timer.periodic(widget.interval, (_) {
      if (!_mayMove || !_pages.hasClients) return;
      unawaited(_pages.nextPage(duration: const Duration(milliseconds: 900), curve: Curves.easeInOutCubic));
    });
  }

  ImageProvider _image(NomadSlide s, double width, double dpr) {
    final ImageProvider p = AssetImage(s.asset, package: s.package);
    return s.wide
        ? ResizeImage(p, height: (widget.height * dpr).round(), policy: ResizeImagePolicy.fit)
        : ResizeImage(p, width: (width * dpr).round(), policy: ResizeImagePolicy.fit);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final mq = MediaQuery.of(context);
    final width = mq.size.width;
    final dpr = mq.devicePixelRatio;
    final slides = widget.slides;

    return SizedBox(
      height: widget.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: c.surfaceSunken,
            child: Listener(
              onPointerDown: (_) {
                _touching = true;
                _restart();
              },
              onPointerUp: (_) {
                _touching = false;
                _restart();
              },
              onPointerCancel: (_) {
                _touching = false;
                _restart();
              },
              child: PageView.builder(
                controller: _pages,
                onPageChanged: (i) {
                  setState(() => _index = i % _count);
                  // The next one is ready before it's needed.
                  final next = slides[(i + 1) % _count];
                  unawaited(precacheImage(_image(next, width, dpr), context));
                },
                itemBuilder: (context, i) {
                  final s = slides[i % _count];
                  return Semantics(
                    image: true,
                    label: '${s.about}. Picture ${i % _count + 1} of $_count.',
                    child: Image(
                      image: _image(s, width, dpr),
                      fit: BoxFit.cover,
                      alignment: s.focus,
                      filterQuality: FilterQuality.medium,
                      gaplessPlayback: true,
                    ),
                  );
                },
              ),
            ),
          ),
          // Status bar legibility over the art.
          IgnorePointer(
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                height: 100 + mq.padding.top * 0.5,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [NomadColors.dark.scrim, NomadColors.dark.scrim.withValues(alpha: 0)],
                  ),
                ),
              ),
            ),
          ),
          // The art dissolves into the page below it.
          IgnorePointer(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                height: widget.fade,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [c.surfaceGround.withValues(alpha: 0), c.surfaceGround],
                  ),
                ),
              ),
            ),
          ),
          if (widget.onBack case final back?)
            Positioned(
              top: mq.padding.top + 4,
              left: NomadLayout.of(context).screenMargin - 12,
              // Over any art, light or dark: a scrim pill.
              child: Theme(
                data: NomadTheme.dark(),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: NomadColors.dark.surfaceGround.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: NomadButton.ghost(
                    label: widget.backLabel,
                    icon: NomadGlyphs.back,
                    compact: true,
                    onPressed: back,
                  ),
                ),
              ),
            ),
          if (_count > 1)
            Positioned(
              right: NomadLayout.of(context).screenMargin,
              bottom: widget.fade * 0.55,
              child: ExcludeSemantics(
                child: _Dots(count: _count, index: _index),
              ),
            ),
        ],
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    final motion = NomadMotion.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: NomadColors.dark.scrim.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < count; i++)
              AnimatedContainer(
                duration: motion.reduced ? Duration.zero : const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                margin: EdgeInsets.only(left: i == 0 ? 0 : 5),
                width: i == index ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: i == index ? 0.95 : 0.55),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
