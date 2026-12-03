import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/medicine_guard.dart';
import '../data/medicine_times.dart';
import '../data/care_models.dart';
import '../data/care_store.dart';
import '../iroh/iroh_settings.dart';
import '../iroh/iroh_widgets.dart';
import '../iroh/prescription_reader.dart';

/// Where prescription photos come from: the camera app or the gallery.
abstract interface class PhotoSource {
  /// An upright JPEG, or null if the person cancelled.
  Future<Uint8List?> take();
  Future<Uint8List?> choose();
}

/// Android's camera app and photo picker (`nomad/photos`, `PhotoPicker.kt`).
class DevicePhotos implements PhotoSource {
  const DevicePhotos();

  static const _channel = MethodChannel('nomad/photos');

  @override
  Future<Uint8List?> take() => _channel.invokeMethod<Uint8List>('take');

  @override
  Future<Uint8List?> choose() => _channel.invokeMethod<Uint8List>('choose');
}

/// Opens the prescription reader; answers with what was added, for a notice.
Future<String?> showPrescriptionSheet(
  BuildContext context, {
  required CareStore store,
  required IrohSettings settings,
  required String userId,
  PhotoSource photos = const DevicePhotos(),
  PrescriptionReader Function()? reader,
}) => showNomadSheet<String>(
  context: context,
  expand: true,
  builder: (_) => PrescriptionSheet(store: store, settings: settings, userId: userId, photos: photos, reader: reader),
);

enum _Stage { choose, reading, results, failed }

/// "Read a prescription": a photo of a prescription or a medicine box → the
/// medicines on it, each to check, then added to Care in one go. The photo is
/// sent once to the online brain (with this person's consent) and never kept.
class PrescriptionSheet extends StatefulWidget {
  const PrescriptionSheet({
    super.key,
    required this.store,
    required this.settings,
    required this.userId,
    required this.photos,
    this.reader,
  });

  final CareStore store;
  final IrohSettings settings;
  final String userId;
  final PhotoSource photos;

  /// Tests pass their own; by default the one built from Iroh's settings.
  final PrescriptionReader Function()? reader;

  @override
  State<PrescriptionSheet> createState() => _PrescriptionSheetState();
}

class _PrescriptionSheetState extends State<PrescriptionSheet> {
  _Stage _stage = _Stage.choose;
  Uint8List? _photo;
  PrescriptionReading? _reading;
  String? _problem;
  bool _saving = false;

  /// Index → ticked.
  final Map<int, bool> _ticked = {};

  IrohSettings get _s => widget.settings;
  bool get _allowed => _s.consent(widget.userId) == true;

  /// The key stays inside IrohSettings; it hands out a ready reader.
  PrescriptionReader? _reader() => widget.reader?.call() ?? _s.readerFor(widget.userId);

  Future<void> _get(Future<Uint8List?> Function() from) async {
    Uint8List? photo;
    try {
      photo = await from();
    } on PlatformException catch (e) {
      return setState(() {
        _stage = _Stage.failed;
        _problem = e.message ?? 'The camera or gallery could not be opened.';
      });
    }
    if (photo == null || !mounted) return;
    setState(() {
      _photo = photo;
      _stage = _Stage.reading;
      _problem = null;
    });
    try {
      final reader = _reader();
      if (reader == null) throw const PrescriptionError('Reading needs Iroh online. Allow it in his settings.');
      final reading = await reader.read(photo);
      if (!mounted) return;
      final mine = {for (final m in widget.store.recordFor(widget.userId).medications) m.name.toLowerCase()};
      setState(() {
        _reading = reading;
        _stage = _Stage.results;
        _ticked
          ..clear()
          ..addAll({
            for (final (i, m) in reading.medicines.indexed) i: !m.unsure && !mine.contains(m.name.toLowerCase()),
          });
      });
    } on PrescriptionError catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.failed;
          _problem = e.message;
        });
      }
    }
  }

  Future<void> _add() async {
    final found = _reading!.medicines;
    final chosen = [
      for (final (i, m) in found.indexed)
        if (_ticked[i] ?? false) m,
    ];
    if (chosen.isEmpty) return;
    setState(() => _saving = true);
    final today = DateUtils.dateOnly(DateTime.now());
    for (final m in chosen) {
      final when = guessSchedule(m.scheduleLine, start: today);
      await widget.store.saveMedication(
        Medication(
          id: widget.store.newId(),
          userId: widget.userId,
          name: m.name[0].toUpperCase() + m.name.substring(1),
          dose: m.doseLine,
          schedule: m.scheduleLine,
          reason: m.reason,
          ingredient: m.ingredient,
          times: when.times,
          startDate: today,
          endDate: when.endDate,
          asNeeded: when.asNeeded,
          createdAt: DateTime.now(),
        ),
      );
    }
    NomadHaptics.added();
    if (mounted) {
      Navigator.of(context).pop(
        chosen.length == 1
            ? 'Added ${chosen.single.name} from the prescription.'
            : 'Added ${chosen.length} medicines from the prescription.',
      );
    }
  }

  void _again() => setState(() {
    _stage = _Stage.choose;
    _photo = null;
    _reading = null;
    _problem = null;
  });

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    return ListView(
      padding: EdgeInsets.fromLTRB(m, 8, m, 32),
      children: [
        Semantics(header: true, child: const NomadText('Read a prescription', spec: NomadTypeTokens.displayS)),
        const SizedBox(height: 4),
        NomadText(
          'A photo of a prescription or a medicine box: Iroh reads the medicines, you check each one, and they go to your medical card.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkSecondary,
        ),
        const SizedBox(height: 16),
        ...switch (_stage) {
          _Stage.choose => _choose(context),
          _Stage.reading => _readingView(context),
          _Stage.results => _results(context),
          _Stage.failed => [
            NomadNotice(_problem ?? 'That did not work.', problem: true),
            const SizedBox(height: 16),
            NomadButton(label: 'Try again', expand: true, onPressed: _again),
          ],
        },
      ],
    );
  }

  List<Widget> _choose(BuildContext context) {
    final c = context.nomadColors;
    if (!_s.hasKey) {
      return [const NomadNotice('Reading needs Iroh online, and this app was built without an online brain.')];
    }
    return [
      if (!_allowed) ...[
        NomadNotice(
          'Reading needs Iroh online: the photo is sent once to ${_s.provider.label} to be read, then forgotten here. ${_s.provider.privacy} Allowing it also lets Iroh answer you online.',
        ),
        const SizedBox(height: 12),
        NomadButton.secondary(
          label: 'Allow and continue',
          expand: true,
          onPressed: () => setState(() => _s.setConsent(widget.userId, true)),
        ),
      ] else ...[
        NomadButton(label: 'Take a photo', expand: true, onPressed: () => unawaited(_get(widget.photos.take))),
        const SizedBox(height: 8),
        NomadButton.secondary(
          label: 'Choose a picture',
          expand: true,
          onPressed: () => unawaited(_get(widget.photos.choose)),
        ),
        const SizedBox(height: 12),
        NomadText(
          'Flat, in good light, the whole page in frame. The photo goes to ${_s.provider.label} once and is not kept on this phone.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkTertiary,
        ),
      ],
      const SizedBox(height: 16),
      NomadText(
        'Iroh can misread handwriting: you check every line before anything is added. Your doctor or pharmacist has the last word.',
        spec: NomadTypeTokens.bodyS,
        color: c.inkTertiary,
      ),
    ];
  }

  List<Widget> _readingView(BuildContext context) => [
    if (_photo case final p?)
      ClipRRect(
        borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
        child: SizedBox(
          height: 180,
          child: Image.memory(p, fit: BoxFit.cover, width: double.infinity, cacheHeight: 540),
        ),
      ),
    const SizedBox(height: 16),
    const Row(
      children: [
        SteamIndicator(visible: true),
        SizedBox(width: 10),
        Expanded(child: NomadText('Iroh is reading it…', spec: NomadTypeTokens.bodyM)),
      ],
    ),
  ];

  List<Widget> _results(BuildContext context) {
    final c = context.nomadColors;
    final r = _reading!;
    if (!r.isPrescription || r.medicines.isEmpty) {
      return [
        NomadNotice(
          !r.isPrescription
              ? 'This does not look like a prescription or a medicine box.'
              : 'No medicine could be read. Try a sharper photo, flat and in good light.',
          problem: true,
        ),
        const SizedBox(height: 16),
        NomadButton(label: 'Try another photo', expand: true, onPressed: _again),
      ];
    }
    final mine = {for (final m in widget.store.recordFor(widget.userId).medications) m.name.toLowerCase()};
    final count = _ticked.values.where((t) => t).length;
    return [
      NomadText(
        r.medicines.length == 1 ? 'One medicine found' : '${r.medicines.length} medicines found',
        spec: NomadTypeTokens.titleL,
      ),
      if ([r.doctor, r.date].nonNulls.isNotEmpty)
        NomadText(
          [if (r.doctor case final d?) 'Prescribed by $d', ?r.date].join(' · '),
          spec: NomadTypeTokens.bodyS,
          color: c.inkTertiary,
        ),
      if (r.note case final n?) ...[const SizedBox(height: 8), NomadNotice(n)],
      const SizedBox(height: 8),
      for (final (i, med) in r.medicines.indexed)
        _Found(
          medicine: med,
          ticked: _ticked[i] ?? false,
          already: mine.contains(med.name.toLowerCase()),
          warnings: checkMedicine(
            name: med.name,
            ingredient: med.ingredient,
            card: widget.store.recordFor(widget.userId),
          ),
          onChanged: (v) => setState(() => _ticked[i] = v),
        ),
      const SizedBox(height: 16),
      NomadButton(
        label: count == 0
            ? 'Tick what to add'
            : count == 1
            ? 'Add 1 medicine'
            : 'Add $count medicines',
        expand: true,
        loading: _saving,
        onPressed: count == 0 ? null : () => unawaited(_add()),
      ),
      const SizedBox(height: 4),
      NomadButton.ghost(label: 'Try another photo', expand: true, onPressed: _again),
    ];
  }
}

class _Found extends StatelessWidget {
  const _Found({
    required this.medicine,
    required this.ticked,
    required this.already,
    required this.onChanged,
    this.warnings = const [],
  });

  /// Against the person's allergies and other medicines.
  final List<MedicineWarning> warnings;

  final PrescribedMedicine medicine;
  final bool ticked;
  final bool already;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = medicine;
    final details = [?m.doseLine, ?m.scheduleLine, if (m.reason case final r?) 'for $r'].join(' · ');
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!ticked),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(value: ticked, activeColor: c.accentMeadow, onChanged: (v) => onChanged(v ?? false)),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NomadText(
                      m.ingredient == null ? m.name : '${m.name} · ${m.ingredient}',
                      spec: NomadTypeTokens.titleM,
                    ),
                    if (details.isNotEmpty) NomadText(details, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                    if (m.unsure || already) ...[
                      const SizedBox(height: 4),
                      NomadPill(already ? 'Already in your medicines' : 'Hard to read: check it', warning: m.unsure),
                    ],
                    for (final w in warnings)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: NomadText(
                          '${w.text} Ask the pharmacist.',
                          spec: NomadTypeTokens.bodyS,
                          color: w.allergy ? c.signalSos : c.inkPrimary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
