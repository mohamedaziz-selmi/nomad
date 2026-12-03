import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:qr/qr.dart';

import '../data/card_translation.dart';
import '../data/care_models.dart';
import '../data/care_store.dart';
import '../iroh/iroh_settings.dart';

/// What's drawn on the lock screen, as one string: when the card changes, the
/// lock screen is out of date.
String lockScreenSignature(CareRecord r, CardTranslation? t) => [
  r.basics.bloodType,
  ...r.allergies.map((a) => a.line),
  ...r.conditions.map((c) => c.name),
  ...r.medications.map((m) => '${m.name}/${m.ingredient}/${m.dose}'),
  r.primaryContact?.name,
  r.primaryContact?.phone,
  t?.lang,
].join('|');

/// The whole card as plain text, for the QR code on the lock screen: what the
/// card has no room for (every allergy, medicine and dose). Any phone's camera
/// reads it offline, and can translate it. English, the same words as the card.
String cardQrText(CareRecord r, {String? name}) {
  final contact = r.primaryContact;
  final lines = [
    'MEDICAL INFORMATION',
    if (name != null) 'Name: $name',
    if (r.basics.bloodType case final b?) 'Blood type: $b',
    if (r.allergies.isNotEmpty) 'ALLERGIES: ${r.allergies.map((a) => a.line).join('; ')}',
    if (r.conditions.isNotEmpty) 'Conditions: ${r.conditions.map((c) => c.name).join('; ')}',
    if (r.medications.isNotEmpty)
      'Medicines: ${r.medications.map((m) => [m.name, if (m.ingredient case final i?) '($i)', ?m.dose, ?m.schedule].join(' ')).join('; ')}',
    if (r.basics.notes case final n? when n.trim().isNotEmpty) 'Notes: ${n.trim()}',
    if (contact != null)
      'Emergency contact: ${contact.name}${contact.relation == null ? '' : ' (${contact.relation!.toLowerCase()})'} ${contact.phone}',
  ];
  final text = lines.join('\n');
  // Small enough for a code a phone reads from a lock screen at arm's length.
  return text.length <= 700 ? text : '${text.substring(0, 697)}...';
}

/// A QR code, drawn: dark modules on a white square with a quiet margin.
class CardQrCode extends StatelessWidget {
  const CardQrCode(this.text, {super.key, this.size = 96});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: 'QR code of the medical card',
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _QrPainter(text)),
    ),
  );
}

class _QrPainter extends CustomPainter {
  // UTF-8 bytes; phone cameras (Google Lens, iOS) read them as UTF-8.
  _QrPainter(this.text) : image = QrImage(QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M));

  final String text;
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    const margin = 2;
    final n = image.moduleCount;
    final cell = size.width / (n + margin * 2);
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
    final dark = Paint()..color = const Color(0xFF000000);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (image.isDark(y, x)) {
          // A hair wider than the cell, so no seams show between modules.
          canvas.drawRect(Rect.fromLTWH((x + margin) * cell, (y + margin) * cell, cell + 0.3, cell + 0.3), dark);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.text != text;
}

/// Sets or clears the lock-screen wallpaper (`nomad/wallpaper`, `LockScreenCard.kt`).
abstract interface class LockScreen {
  Future<void> set(Uint8List png);
  Future<void> clear();
}

class DeviceLockScreen implements LockScreen {
  const DeviceLockScreen();

  static const _channel = MethodChannel('nomad/wallpaper');

  @override
  Future<void> set(Uint8List png) => _channel.invokeMethod<void>('set', {'png': png});

  @override
  Future<void> clear() => _channel.invokeMethod<void>('clear');
}

Future<String?> showLockScreenSheet(
  BuildContext context, {
  required CareStore store,
  required IrohSettings settings,
  required String userId,
  String? name,
  LockScreen lockScreen = const DeviceLockScreen(),
}) => showNomadSheet<String>(
  context: context,
  expand: true,
  builder: (_) => LockScreenSheet(store: store, settings: settings, userId: userId, name: name, lockScreen: lockScreen),
);

/// "On your lock screen": the medical card drawn into a lock-screen
/// wallpaper, so a paramedic sees it without unlocking the phone (they look
/// there). Previewed exactly as it will be set; the home screen isn't touched.
class LockScreenSheet extends StatefulWidget {
  const LockScreenSheet({
    super.key,
    required this.store,
    required this.settings,
    required this.userId,
    required this.lockScreen,
    this.name,
  });

  final CareStore store;
  final IrohSettings settings;
  final String userId;
  final String? name;
  final LockScreen lockScreen;

  @override
  State<LockScreenSheet> createState() => _LockScreenSheetState();
}

class _LockScreenSheetState extends State<LockScreenSheet> {
  final _art = GlobalKey();
  bool _busy = false;
  String? _problem;

  CardTranslation? get _translation => widget.store.translationsFor(widget.userId).firstOrNull;

  Future<void> _set() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final boundary = _art.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: MediaQuery.devicePixelRatioOf(context));
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      image.dispose();
      await widget.lockScreen.set(png);
      final r = widget.store.recordFor(widget.userId);
      widget.settings.setLockScreen(widget.userId, lockScreenSignature(r, _translation));
      if (mounted) Navigator.of(context).pop('Your medical card is on your lock screen.');
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = 'This phone did not accept it (${e.message ?? e.code}).';
        });
      }
    }
  }

  Future<void> _clear() async {
    setState(() => _busy = true);
    try {
      await widget.lockScreen.clear();
    } on PlatformException catch (_) {}
    widget.settings.setLockScreen(widget.userId, null);
    if (mounted) Navigator.of(context).pop('Your lock screen is back to your usual wallpaper.');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final mq = MediaQuery.of(context);
    final r = widget.store.recordFor(widget.userId);
    final set = widget.settings.lockScreenFor(widget.userId);
    final current = set != null && set == lockScreenSignature(r, _translation);
    return ListView(
      padding: EdgeInsets.fromLTRB(m, 8, m, 32),
      children: [
        Semantics(header: true, child: const NomadText('On your lock screen', spec: NomadTypeTokens.displayS)),
        const SizedBox(height: 4),
        NomadText(
          'Paramedics look at a phone\'s lock screen. This puts your medical card there, so they can read it without unlocking. Your home screen does not change. Anyone who picks up the phone sees it too: only what is below.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkSecondary,
        ),
        const SizedBox(height: 16),
        if (r.isEmpty)
          const NomadNotice('Add something to your medical card first.')
        else ...[
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                height: 420,
                child: FittedBox(
                  child: RepaintBoundary(
                    key: _art,
                    child: SizedBox(
                      width: mq.size.width,
                      height: mq.size.height,
                      child: LockScreenArt(record: r, name: widget.name, translation: _translation),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_problem case final p?) ...[NomadNotice(p, problem: true), const SizedBox(height: 12)],
          NomadButton(
            label: set == null
                ? 'Set as my lock screen'
                : current
                ? 'Set it again'
                : 'Update my lock screen',
            expand: true,
            loading: _busy,
            onPressed: () => unawaited(_set()),
          ),
          if (set != null) ...[
            const SizedBox(height: 4),
            NomadButton.ghost(label: 'Take it off', expand: true, onPressed: () => unawaited(_clear())),
          ],
        ],
      ],
    );
  }
}

/// The wallpaper itself: a quiet night picture, the top left free for the
/// clock, the card in the middle, the bottom free for the lock screen's
/// shortcuts. Large type, high contrast, severe allergies first and in red.
class LockScreenArt extends StatelessWidget {
  const LockScreenArt({super.key, required this.record, this.name, this.translation});

  final CareRecord record;
  final String? name;
  final CardTranslation? translation;

  @override
  Widget build(BuildContext context) {
    final r = record;
    final lang = translation?.language;
    const ink = Color(0xFF15161A);
    const muted = Color(0xFF5B5E66);
    const alarm = Color(0xFFB3261E);
    String label(String english, String Function(CardLanguage) local) =>
        (lang == null ? english : '$english · ${local(lang)}').toUpperCase();
    // The app's hyperlegible face: made to be read under stress.
    TextStyle style(double size, {FontWeight weight = FontWeight.w500, Color color = ink, double height = 1.25}) =>
        TextStyle(
          fontSize: size,
          fontWeight: weight,
          fontVariations: [FontVariation('wght', weight.value.toDouble())],
          color: color,
          height: height,
          fontFamily: NomadFonts.family(NomadFontRole.ui),
          package: NomadFonts.package,
        );
    String more(int extra) => extra > 0 ? ' +$extra more' : '';

    final allergies = [...r.allergies]
      ..sort((a, b) => (b.severity == Severity.severe ? 1 : 0) - (a.severity == Severity.severe ? 1 : 0));
    Widget section(String title, Widget body) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: style(10.5, weight: FontWeight.w700, color: muted),
          ),
          const SizedBox(height: 2),
          body,
        ],
      ),
    );
    final contact = r.primaryContact;

    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset('assets/art/appa-rest-night.webp', package: 'nomad_ui', fit: BoxFit.cover),
        const ColoredBox(color: Color(0x8C000000)),
        LayoutBuilder(
          // At the bottom, just above the unlock icon and shortcuts: the clock and the
          // notifications take the top and the middle. As tall as its content.
          builder: (context, box) => Padding(
            // Lock screens zoom the wallpaper a little: generous margins.
            padding: EdgeInsets.fromLTRB(30, box.maxHeight * 0.30, 30, box.maxHeight * 0.18),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: DecoratedBox(
                decoration: BoxDecoration(color: const Color(0xFFF6F3EC), borderRadius: BorderRadius.circular(22)),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: box.maxWidth - 72,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            lang == null ? 'MEDICAL INFORMATION' : 'MEDICAL INFORMATION · ${lang.title.toUpperCase()}',
                            style: style(11, weight: FontWeight.w800, color: alarm),
                          ),
                          if (name != null) Text(name!, style: style(26, weight: FontWeight.w800, height: 1.15)),
                          if (r.basics.bloodType case final b?)
                            section(
                              label('Blood type', (l) => l.blood),
                              Text(b, style: style(24, weight: FontWeight.w800)),
                            ),
                          if (allergies.isNotEmpty)
                            section(
                              label('Allergies', (l) => l.allergies),
                              Text.rich(
                                TextSpan(
                                  children: [
                                    for (final (i, a) in allergies.take(4).indexed)
                                      TextSpan(
                                        text: '${i == 0 ? '' : ', '}${translation?.of(a.line) ?? a.line}',
                                        style: style(
                                          17,
                                          weight: a.severity == Severity.severe ? FontWeight.w800 : FontWeight.w600,
                                          color: a.severity == Severity.severe ? alarm : ink,
                                        ),
                                      ),
                                    TextSpan(
                                      text: more(allergies.length - 4),
                                      style: style(14, color: muted),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (r.conditions.isNotEmpty)
                            section(
                              label('Conditions', (l) => l.conditions),
                              Text(
                                '${r.conditions.take(3).map((c) => translation?.of(c.name) ?? c.name).join(', ')}${more(r.conditions.length - 3)}',
                                style: style(17, weight: FontWeight.w600),
                              ),
                            ),
                          if (r.medications.isNotEmpty)
                            section(
                              label('Medicines', (l) => l.medicines),
                              Text(
                                '${r.medications.take(4).map((m) => m.ingredient == null ? m.name : '${m.name} (${m.ingredient})').join(', ')}${more(r.medications.length - 4)}',
                                style: style(15.5, weight: FontWeight.w600),
                              ),
                            ),
                          if (contact != null)
                            section(
                              label('Emergency contact', (l) => l.contact),
                              Text(
                                '${contact.name}${contact.relation == null ? '' : ' (${contact.relation!.toLowerCase()})'}  ${contact.phone}',
                                style: style(17, weight: FontWeight.w700),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Row(
                              children: [
                                CardQrCode(cardQrText(r, name: name), size: 92),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        label('Scan for the full card', (l) => l.scan),
                                        style: style(10.5, weight: FontWeight.w700, color: muted),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Every allergy, medicine and dose, as text. No app or internet needed.',
                                        style: style(13, color: ink, height: 1.3),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
