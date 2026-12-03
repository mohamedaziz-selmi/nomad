import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/care_models.dart';
import '../data/care_store.dart';
import '../data/medicine_times.dart';
import 'iroh_art.dart';

/// "Fill it in with Iroh": the medical card as a conversation, one question
/// at a time, answered with a tap. Beside the forms, not instead of them;
/// offline (no online brain, nothing sent); each answer is saved as it's
/// given, so leaving half-way keeps what was said.
class IrohInterview extends StatefulWidget {
  const IrohInterview({super.key, required this.store, required this.userId, this.onReadPrescription});

  final CareStore store;
  final String userId;

  /// "Read a prescription" as an answer to the medicines question.
  final void Function(BuildContext context)? onReadPrescription;

  /// Over the whole app, like his tea room: the tab's floating controls stay
  /// out of the conversation. Resolves when it's closed.
  static Future<void> open(
    BuildContext context, {
    required CareStore store,
    required String userId,
    void Function(BuildContext context)? onReadPrescription,
  }) => Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => IrohInterview(store: store, userId: userId, onReadPrescription: onReadPrescription),
    ),
  );

  @override
  State<IrohInterview> createState() => _IrohInterviewState();
}

enum _Step {
  blood,
  allergies,
  severity,
  conditions,
  medicine,
  medicineName,
  medicineWhen,
  contact,
  contactPhone,
  relation,
  note,
  done,
}

/// One line of the conversation.
typedef _Said = ({String text, bool iroh});

class _IrohInterviewState extends State<IrohInterview> {
  final _said = <_Said>[];
  final _typed = TextEditingController();
  final _scroll = ScrollController();
  late _Step _step;

  /// Multi-choice answers being gathered (allergies, conditions).
  final _picked = <String>{};

  /// New allergies still to be asked how bad they get.
  final _severityQueue = <String>[];
  String? _medicine, _contactName, _contactPhone;
  String? _problem;
  int _saved = 0;

  static const _allergies = ['Penicillin', 'Aspirin', 'Ibuprofen', 'Peanuts', 'Shellfish', 'Latex', 'Bee stings'];
  static const _conditions = ['Asthma', 'Diabetes', 'Epilepsy', 'Heart condition', 'High blood pressure', 'Pregnant'];
  static const _whens = ['Every morning', 'Twice a day', '3 times a day', 'At night', 'When needed'];
  static const _relations = ['Mother', 'Father', 'Partner', 'Brother', 'Sister', 'Friend'];
  static final _phone = RegExp(r'^\+?[0-9][0-9 ().-]{5,19}$');

  CareRecord get _r => widget.store.recordFor(widget.userId);
  String get _uid => widget.userId;

  @override
  void initState() {
    super.initState();
    _iroh(
      _r.isEmpty
          ? 'Let us fill in your card together, over a cup of tea. A few questions, one at a time. Skip any you like: it is saved as we go.'
          : 'Let us look over your card together. I will ask about what is missing; skip anything you like.',
    );
    _ask(_Step.blood);
  }

  @override
  void dispose() {
    _typed.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _iroh(String text) => _said.add((text: text, iroh: true));

  void _you(String text) {
    _said.add((text: text, iroh: false));
    NomadHaptics.ticked();
  }

  String _list(Iterable<String> items) {
    final l = items.toList();
    return l.length < 2 ? l.join() : '${l.sublist(0, l.length - 1).join(', ')} and ${l.last}';
  }

  /// Iroh asks [step]'s question (or moves past what the card already has).
  void _ask(_Step step) {
    _step = step;
    _picked.clear();
    _typed.clear();
    _problem = null;
    final r = _r;
    switch (step) {
      case _Step.blood:
        final b = r.basics.bloodType;
        _iroh(
          b != null
              ? 'Your card says blood type $b. Is that right?'
              : 'First, your blood type. If you are not sure, that is fine: a hospital tests it anyway.',
        );
      case _Step.allergies:
        _iroh(
          r.allergies.isEmpty
              ? 'Are you allergic to anything? A medicine, a food, a sting. Tap all that apply.'
              : 'You told me about ${_list(r.allergies.map((a) => a.name))}. Anything else you are allergic to?',
        );
      case _Step.severity:
        _iroh('How bad does a reaction to ${_severityQueue.first.toLowerCase()} get?');
      case _Step.conditions:
        _iroh(
          r.conditions.isEmpty
              ? 'Any long-term condition a doctor should know about?'
              : 'Besides ${_list(r.conditions.map((c) => c.name.toLowerCase()))}, any other condition?',
        );
      case _Step.medicine:
        _iroh(
          r.medications.isEmpty
              ? 'Do you take a medicine regularly?'
              : 'You take ${_list(r.medications.map((m) => m.name))}. Another medicine to add?',
        );
      case _Step.medicineName:
        _iroh('What is it called? The name on the box is perfect.');
      case _Step.medicineWhen:
        _iroh('And when do you take $_medicine?');
      case _Step.contact:
        if (r.primaryContact case final c?) {
          _iroh('${c.name} is the one the SOS screen calls. Good.');
          return _ask(_Step.note);
        }
        _iroh('If you are hurt, who should someone call? Their name.');
      case _Step.contactPhone:
        _iroh("$_contactName's number, with the country code, so it works abroad.");
      case _Step.relation:
        _iroh('Who is $_contactName to you?');
      case _Step.note:
        if (r.basics.notes != null) return _ask(_Step.done);
        _iroh('Last one. Anything else a doctor should know? A pacemaker, glasses, a language you speak.');
      case _Step.done:
        NomadHaptics.allDone();
        final r = _r;
        final missing = [
          if (r.basics.bloodType == null) 'your blood type',
          if (r.primaryContact == null) 'an emergency contact',
        ];
        _iroh(
          [
            _saved == 0 ? 'Your card is as it was.' : 'Your card is ready.',
            if (missing.isNotEmpty) 'When you can, add ${_list(missing)}.',
            'May it stay in your pocket, unread.',
          ].join(' '),
        );
    }
    _later();
  }

  /// Scrolls to the newest line once it's laid out.
  void _later() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final reduced = NomadMotion.of(context).reduced;
      final end = _scroll.position.maxScrollExtent;
      if (reduced) {
        _scroll.jumpTo(end);
      } else {
        unawaited(_scroll.animateTo(end, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic));
      }
    });
  }

  Future<void> _answer(Future<void> Function() step) async {
    await step();
    if (mounted) setState(() {});
  }

  // Answers -----------------------------------------------------------------

  Future<void> _blood(String? type) async {
    final current = _r.basics.bloodType;
    _you(type ?? (current == null ? 'Not sure' : 'Yes'));
    if (type != null && type != current) {
      await widget.store.saveBasics(_uid, bloodType: type, notes: _r.basics.notes);
      _saved++;
    }
    _ask(_Step.allergies);
  }

  Future<void> _allergiesDone() async {
    final typed = _typed.text.trim();
    final names = {..._picked, if (typed.isNotEmpty) typed[0].toUpperCase() + typed.substring(1)};
    final known = _r.allergies.map((a) => a.name.toLowerCase()).toSet();
    final fresh = [
      for (final n in names)
        if (!known.contains(n.toLowerCase())) n,
    ];
    _you(fresh.isEmpty ? (_r.allergies.isEmpty ? 'None that I know of' : 'No, that is all') : _list(fresh));
    _severityQueue
      ..clear()
      ..addAll(fresh);
    _ask(fresh.isEmpty ? _Step.conditions : _Step.severity);
  }

  Future<void> _severity(Severity s) async {
    final name = _severityQueue.removeAt(0);
    _you(s.label);
    await widget.store.saveItem(
      HealthItem(
        id: widget.store.newId(),
        userId: _uid,
        kind: HealthItemKind.allergy,
        name: name,
        severity: s,
        createdAt: DateTime.now(),
      ),
    );
    _saved++;
    if (s == Severity.severe) _iroh('Then a responder sees it first, in red.');
    _ask(_severityQueue.isEmpty ? _Step.conditions : _Step.severity);
  }

  Future<void> _conditionsDone() async {
    final typed = _typed.text.trim();
    final names = {..._picked, if (typed.isNotEmpty) typed[0].toUpperCase() + typed.substring(1)};
    final known = _r.conditions.map((c) => c.name.toLowerCase()).toSet();
    final fresh = [
      for (final n in names)
        if (!known.contains(n.toLowerCase())) n,
    ];
    _you(fresh.isEmpty ? 'None' : _list(fresh));
    for (final n in fresh) {
      await widget.store.saveItem(
        HealthItem(
          id: widget.store.newId(),
          userId: _uid,
          kind: HealthItemKind.condition,
          name: n,
          createdAt: DateTime.now(),
        ),
      );
      _saved++;
    }
    _ask(_Step.medicine);
  }

  Future<void> _medicineName() async {
    final name = _typed.text.trim();
    if (name.isEmpty) return setState(() => _problem = 'Type its name, or go back with "No more".');
    _medicine = name[0].toUpperCase() + name.substring(1);
    _you(_medicine!);
    _ask(_Step.medicineWhen);
  }

  Future<void> _medicineWhen(String? when) async {
    _you(when ?? 'It varies');
    final today = DateUtils.dateOnly(DateTime.now());
    final g = guessSchedule(when, start: today);
    await widget.store.saveMedication(
      Medication(
        id: widget.store.newId(),
        userId: _uid,
        name: _medicine!,
        schedule: when,
        times: g.times,
        startDate: today,
        endDate: g.endDate,
        asNeeded: g.asNeeded,
        createdAt: DateTime.now(),
      ),
    );
    _saved++;
    if (g.times.isNotEmpty) {
      _iroh(
        'Noted, at ${_list(g.times)}. In Care, tap $_medicine and turn on "Remind me" if you want the phone to remind you.',
      );
    }
    _ask(_Step.medicine);
  }

  Future<void> _nameGiven() async {
    final name = _typed.text.trim();
    if (name.isEmpty) return setState(() => _problem = 'Type their name, or skip.');
    _contactName = name[0].toUpperCase() + name.substring(1);
    _you(_contactName!);
    _ask(_Step.contactPhone);
  }

  Future<void> _phoneGiven() async {
    final phone = _typed.text.trim();
    if (!_phone.hasMatch(phone)) return setState(() => _problem = 'A number like +216 55 000 418.');
    _contactPhone = phone;
    _you(phone);
    if (!phone.startsWith('+')) _iroh('Without the country code it may not work abroad. You can add it later.');
    _ask(_Step.relation);
  }

  Future<void> _relation(String? relation) async {
    _you(relation ?? 'Skip');
    await widget.store.saveContact(
      CareContact(
        id: widget.store.newId(),
        userId: _uid,
        name: _contactName!,
        relation: relation,
        phone: _contactPhone!,
        primary: true,
        createdAt: DateTime.now(),
      ),
    );
    _saved++;
    _ask(_Step.note);
  }

  Future<void> _note({required bool skip}) async {
    final note = _typed.text.trim();
    if (skip || note.isEmpty) {
      _you('Nothing else');
    } else {
      _you(note);
      await widget.store.saveBasics(_uid, bloodType: _r.basics.bloodType, notes: note);
      _saved++;
    }
    _ask(_Step.done);
  }

  // View --------------------------------------------------------------------

  Widget _chips(List<(String, VoidCallback)> options, {Set<String> selected = const {}}) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (label, onTap) in options)
        selected.contains(label)
            ? NomadButton(label: label, icon: NomadGlyphs.check, compact: true, onPressed: onTap)
            : NomadButton.secondary(label: label, compact: true, onPressed: onTap),
    ],
  );

  void _toggle(String v) => setState(() => _picked.contains(v) ? _picked.remove(v) : _picked.add(v));

  Widget _field(String label, String hint, VoidCallback onDone, {TextInputType? keyboard, bool words = true}) =>
      NomadTextField(
        label: label,
        controller: _typed,
        hint: hint,
        error: _problem,
        keyboardType: keyboard,
        monospace: keyboard == TextInputType.phone,
        textCapitalization: words ? TextCapitalization.sentences : TextCapitalization.none,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => onDone(),
      );

  List<Widget> _answers() {
    void go(Future<void> Function() f) => unawaited(_answer(f));
    switch (_step) {
      case _Step.blood:
        final current = _r.basics.bloodType;
        return [
          _chips([
            if (current != null) ('Yes', () => go(() => _blood(current))),
            for (final t in bloodTypes)
              if (t != current) (t, () => go(() => _blood(t))),
            ('Not sure', () => go(() => _blood(null))),
          ]),
        ];
      case _Step.allergies:
        final known = _r.allergies.map((a) => a.name.toLowerCase()).toSet();
        return [
          _chips([
            for (final a in _allergies)
              if (!known.contains(a.toLowerCase())) (a, () => _toggle(a)),
          ], selected: _picked),
          const SizedBox(height: 12),
          _field('Something else', 'Sulfa drugs', () => go(_allergiesDone)),
          const SizedBox(height: 12),
          NomadButton(
            label: _picked.isEmpty ? (known.isEmpty ? 'None' : 'Nothing else') : 'That is all',
            expand: true,
            onPressed: () => go(_allergiesDone),
          ),
        ];
      case _Step.severity:
        return [
          _chips([for (final s in Severity.values) (s.label, () => go(() => _severity(s)))]),
          const SizedBox(height: 8),
          NomadText(
            'Severe: it could be dangerous. Swelling, trouble breathing.',
            spec: NomadTypeTokens.bodyS,
            color: context.nomadColors.inkSecondary,
          ),
        ];
      case _Step.conditions:
        final known = _r.conditions.map((c) => c.name.toLowerCase()).toSet();
        return [
          _chips([
            for (final x in _conditions)
              if (!known.contains(x.toLowerCase())) (x, () => _toggle(x)),
          ], selected: _picked),
          const SizedBox(height: 12),
          _field('Something else', 'Thyroid', () => go(_conditionsDone)),
          const SizedBox(height: 12),
          NomadButton(
            label: _picked.isEmpty ? 'None' : 'That is all',
            expand: true,
            onPressed: () => go(_conditionsDone),
          ),
        ];
      case _Step.medicine:
        return [
          _chips([
            (
              'Yes',
              () => go(() async {
                _you('Yes');
                _ask(_Step.medicineName);
              }),
            ),
            if (widget.onReadPrescription != null)
              (
                'Read a prescription',
                () {
                  _you('Read a prescription');
                  widget.onReadPrescription!(context);
                  go(() async => _ask(_Step.contact));
                },
              ),
            (
              _r.medications.isEmpty ? 'No' : 'No more',
              () => go(() async {
                _you(_r.medications.isEmpty ? 'No' : 'No more');
                _ask(_Step.contact);
              }),
            ),
          ]),
        ];
      case _Step.medicineName:
        return [
          _field('Medicine', 'Ventolin', () => go(_medicineName)),
          const SizedBox(height: 12),
          NomadButton(label: 'Next', expand: true, onPressed: () => go(_medicineName)),
        ];
      case _Step.medicineWhen:
        return [
          _chips([
            for (final w in _whens) (w, () => go(() => _medicineWhen(w))),
            ('It varies', () => go(() => _medicineWhen(null))),
          ]),
        ];
      case _Step.contact:
        return [
          _field('Name', 'Sami Ben Salah', () => go(_nameGiven)),
          const SizedBox(height: 12),
          NomadButton(label: 'Next', expand: true, onPressed: () => go(_nameGiven)),
          NomadButton.ghost(
            label: 'Skip',
            expand: true,
            onPressed: () => go(() async {
              _you('Skip');
              _ask(_Step.note);
            }),
          ),
        ];
      case _Step.contactPhone:
        return [
          _field('Phone', '+216 55 000 418', () => go(_phoneGiven), keyboard: TextInputType.phone, words: false),
          const SizedBox(height: 12),
          NomadButton(label: 'Next', expand: true, onPressed: () => go(_phoneGiven)),
        ];
      case _Step.relation:
        return [
          _chips([
            for (final x in _relations) (x, () => go(() => _relation(x))),
            ('Skip', () => go(() => _relation(null))),
          ]),
        ];
      case _Step.note:
        return [
          _field('For a doctor', 'I wear contact lenses', () => go(() => _note(skip: false))),
          const SizedBox(height: 12),
          NomadButton(label: 'Save it', expand: true, onPressed: () => go(() => _note(skip: false))),
          NomadButton.ghost(label: 'Nothing else', expand: true, onPressed: () => go(() => _note(skip: true))),
        ];
      case _Step.done:
        return [NomadButton(label: 'Done', expand: true, onPressed: () => Navigator.of(context).maybePop())];
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(m, 8, m, 4),
              child: Row(
                children: [
                  NomadButton.ghost(
                    label: 'Close',
                    icon: NomadGlyphs.back,
                    compact: true,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  // The SOS key sits top right, over every screen: nothing else goes there.
                  Semantics(header: true, label: 'Your card, with Iroh', child: const SizedBox.shrink()),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(m, 4, m, 16),
                children: [
                  for (final (i, s) in _said.indexed)
                    _Line(
                      key: ValueKey(i),
                      said: s,
                      avatar: s.iroh && (i == 0 || !_said[i - 1].iroh)
                          ? IrohArt.smile.provider(cacheWidth: (64 * dpr).round())
                          : null,
                    ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: c.surfaceRaised,
                border: Border(top: BorderSide(color: c.lineHairline)),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(m, 14, m, 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _answers()),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A line of the conversation: Iroh's on the left (his face on the first of
/// a run), the person's on the right. Rises in once; still with reduced motion.
class _Line extends StatelessWidget {
  const _Line({super.key, required this.said, this.avatar});

  final _Said said;
  final ImageProvider? avatar;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final iroh = said.iroh;
    final bubble = Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        mainAxisAlignment: iroh ? MainAxisAlignment.start : MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (iroh)
            SizedBox(
              width: 40,
              child: avatar == null
                  ? null
                  : ExcludeSemantics(
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: CircleAvatar(radius: 16, backgroundImage: avatar),
                      ),
                    ),
            ),
          Flexible(
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
              decoration: BoxDecoration(
                color: iroh ? c.surfaceCard : c.stateSelectedBg,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(iroh ? 4 : 18),
                  bottomRight: Radius.circular(iroh ? 18 : 4),
                ),
                border: iroh ? Border.all(color: c.lineHairline) : null,
              ),
              child: Semantics(
                label: iroh ? 'Iroh: ${said.text}' : 'You: ${said.text}',
                liveRegion: iroh,
                excludeSemantics: true,
                child: NomadText(
                  said.text,
                  spec: NomadTypeTokens.bodyM.withSize(15.5),
                  color: iroh ? c.inkPrimary : c.stateSelectedFg,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (NomadMotion.of(context).reduced) return bubble;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, 10 * (1 - v)), child: child),
      ),
      child: bubble,
    );
  }
}
