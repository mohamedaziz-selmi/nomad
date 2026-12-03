import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'data/care_models.dart';
import 'data/care_store.dart';

/// Where a safety check-in stands.
enum CheckInState { waiting, due, sent }

@immutable
class CheckIn {
  const CheckIn({
    required this.deadline,
    required this.graceMinutes,
    required this.contact,
    this.state = CheckInState.waiting,
    this.sentAt,
    this.problem,
  });

  /// "Back by": when the phone asks "Are you safe?".
  final DateTime deadline;

  /// Minutes after [deadline] before the contact is texted.
  final int graceMinutes;
  final String contact;
  final CheckInState state;
  final DateTime? sentAt;

  /// Why the text could not be sent, when it could not.
  final String? problem;

  DateTime get textAt => deadline.add(Duration(minutes: graceMinutes));
}

/// The phone's side of the check-in (`nomad/checkin`, `SafetyCheckIn.kt`):
/// alarms that fire with the app closed, and the text itself.
abstract interface class CheckInService {
  Future<CheckIn?> current();

  Future<void> start({
    required DateTime deadline,
    required int graceMinutes,
    required String number,
    required String contact,
    required String message,
  });

  Future<void> safe();
  Future<void> extend(int minutes);

  /// May texts and notifications be sent; asks when they may not yet.
  Future<bool> allowed();
}

class DeviceCheckIn implements CheckInService {
  const DeviceCheckIn();

  static const _channel = MethodChannel('nomad/checkin');

  @override
  Future<CheckIn?> current() async {
    try {
      final s = await _channel.invokeMapMethod<String, Object?>('status');
      if (s == null || s['active'] != true) return null;
      DateTime at(Object? ms) => DateTime.fromMillisecondsSinceEpoch((ms! as num).toInt());
      return CheckIn(
        deadline: at(s['deadline']),
        graceMinutes: (s['grace'] as num?)?.toInt() ?? 5,
        contact: '${s['contact'] ?? ''}',
        state: CheckInState.values.where((v) => v.name == s['state']).firstOrNull ?? CheckInState.waiting,
        sentAt: s['sentAt'] == null ? null : at(s['sentAt']),
        problem: s['problem'] as String?,
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> start({
    required DateTime deadline,
    required int graceMinutes,
    required String number,
    required String contact,
    required String message,
  }) => _channel.invokeMethod<void>('start', {
    'deadline': deadline.millisecondsSinceEpoch,
    'grace': graceMinutes,
    'number': number,
    'contact': contact,
    'message': message,
  });

  @override
  Future<void> safe() => _channel.invokeMethod<void>('safe');

  @override
  Future<void> extend(int minutes) => _channel.invokeMethod<void>('extend', {'minutes': minutes});

  @override
  Future<bool> allowed() async {
    try {
      return await _channel.invokeMethod<bool>('allow') ?? false;
    } on MissingPluginException {
      return false;
    }
  }
}

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The text the contact gets when the person doesn't confirm they're safe.
String checkInMessage({
  required String? name,
  required DateTime deadline,
  required DateTime setAt,
  String? note,
  ({double latitude, double longitude})? place,
}) => [
  'Automatic message from NOMAD: ${name ?? 'a NOMAD user'} set a safety check-in and has not confirmed being safe by ${_hm(deadline)}.',
  if (note != null && note.trim().isNotEmpty) 'They said: "${note.trim()}".',
  if (place != null)
    'Where they were at ${_hm(setAt)}, when they set it: https://maps.google.com/?q=${place.latitude.toStringAsFixed(5)},${place.longitude.toStringAsFixed(5)}'
  else
    'Their location is not known.',
  'Please try to reach them.',
].join(' ');

/// Starts a check-in for the signed-in person's primary contact. Returns why
/// it could not start, or null when it did.
Future<String?> startCheckIn({
  required CheckInService service,
  required CareRecord card,
  required NomadSession session,
  required Duration after,
  required DateTime now,
  String? note,
  ShellHost? host,
}) async {
  final contact = card.primaryContact;
  if (contact == null) return 'Add an emergency contact first: they are the one who is texted.';
  if (!await service.allowed()) {
    return 'NOMAD needs permission to send texts and show notifications for this. Allow both, then try again.';
  }
  final place = await host?.locate();
  final deadline = now.add(after);
  await service.start(
    deadline: deadline,
    // A short timer is a short walk: don't wait five minutes after ten.
    graceMinutes: after.inMinutes <= 15 ? 1 : 5,
    number: contact.phone,
    contact: contact.name,
    message: checkInMessage(
      name: session.offline ? null : session.displayName,
      deadline: deadline,
      setAt: now,
      note: note,
      place: place,
    ),
  );
  return null;
}

Future<void> showCheckInSheet(
  BuildContext context, {
  required CareStore store,
  required NomadSession session,
  CheckInService service = const DeviceCheckIn(),
}) => showNomadSheet<void>(
  context: context,
  expand: true,
  builder: (_) => CheckInSheet(store: store, session: session, service: service, host: ShellHost.maybeOf(context)),
);

/// "Safety check-in": going somewhere alone? Say when you'll be back. If you
/// don't tap "I'm safe" by then, your emergency contact is texted where you
/// last were. For when you can't press SOS at all.
class CheckInSheet extends StatefulWidget {
  const CheckInSheet({
    super.key,
    required this.store,
    required this.session,
    required this.service,
    this.host,
    this.clock = DateTime.now,
  });

  final CareStore store;
  final NomadSession session;
  final CheckInService service;
  final ShellHost? host;
  final DateTime Function() clock;

  @override
  State<CheckInSheet> createState() => _CheckInSheetState();
}

class _CheckInSheetState extends State<CheckInSheet> {
  CheckIn? _current;
  bool _loaded = false, _busy = false;
  Duration _after = const Duration(hours: 2);
  final _note = TextEditingController();
  String? _problem;
  Timer? _tick;

  static const _choices = [
    (Duration(minutes: 15), '15 min'),
    (Duration(hours: 1), '1 hour'),
    (Duration(hours: 2), '2 hours'),
    (Duration(hours: 4), '4 hours'),
    (Duration(hours: 8), '8 hours'),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    // The countdown, and what the phone did meanwhile.
    _tick = Timer.periodic(const Duration(seconds: 15), (_) => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _tick?.cancel();
    _note.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final c = await widget.service.current();
    if (mounted) {
      setState(() {
        _current = c;
        _loaded = true;
      });
    }
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final problem = await startCheckIn(
      service: widget.service,
      card: widget.store.recordFor(widget.session.userId),
      session: widget.session,
      after: _after,
      now: widget.clock(),
      note: _note.text,
      host: widget.host,
    );
    if (!mounted) return;
    if (problem == null) NomadHaptics.done();
    setState(() {
      _busy = false;
      _problem = problem;
    });
    await _refresh();
  }

  Future<void> _safe() async {
    await widget.service.safe();
    NomadHaptics.allDone();
    await _refresh();
  }

  String _left(DateTime until) {
    final d = until.difference(widget.clock());
    if (d.isNegative) return 'now';
    if (d.inMinutes < 1) return 'in less than a minute';
    return d.inHours >= 1 ? 'in ${d.inHours} h ${d.inMinutes % 60} min' : 'in ${d.inMinutes} min';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final contact = widget.store.recordFor(widget.session.userId).primaryContact;
    final now = _current;
    return ListView(
      padding: EdgeInsets.fromLTRB(m, 8, m, 32),
      children: [
        Semantics(header: true, child: const NomadText('Safety check-in', spec: NomadTypeTokens.displayS)),
        const SizedBox(height: 4),
        NomadText(
          'Going somewhere alone? Say when you will be back. If you do not tap "I\'m safe" by then, '
          'your emergency contact is texted where you last were. It works with NOMAD closed.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkSecondary,
        ),
        const SizedBox(height: 20),
        if (!_loaded)
          const SizedBox.shrink()
        else if (now != null) ...[
          NomadCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText(
                  switch (now.state) {
                    CheckInState.waiting => 'Back by ${_hm(now.deadline)}',
                    CheckInState.due => 'Are you safe?',
                    CheckInState.sent => now.problem == null ? '${now.contact} was texted' : 'The text was not sent',
                  },
                  spec: NomadTypeTokens.displayS,
                  color: now.state == CheckInState.waiting ? c.inkPrimary : c.signalSos,
                ),
                const SizedBox(height: 4),
                NomadText(switch (now.state) {
                  CheckInState.waiting =>
                    'The phone asks you ${_left(now.deadline)}. With no answer, ${now.contact} is texted at ${_hm(now.textAt)}.',
                  CheckInState.due => '${now.contact} is texted ${_left(now.textAt)} unless you answer.',
                  CheckInState.sent =>
                    now.problem == null
                        ? 'At ${_hm(now.sentAt ?? now.textAt)}, with where you were when you set it. Call them when you can.'
                        : '${now.problem}. Call ${now.contact}, or press SOS.',
                }, spec: NomadTypeTokens.bodyM),
                const SizedBox(height: 14),
                NomadButton(label: "I'm safe", expand: true, onPressed: () => unawaited(_safe())),
                if (now.state != CheckInState.sent) ...[
                  const SizedBox(height: 4),
                  NomadButton.ghost(
                    label: '30 more minutes',
                    expand: true,
                    onPressed: () => unawaited(widget.service.extend(30).then((_) => _refresh())),
                  ),
                ],
              ],
            ),
          ),
        ] else if (contact == null)
          const NomadNotice('Add an emergency contact in Care first: they are the one who is texted.')
        else ...[
          const NomadText('I will be back in', spec: NomadTypeTokens.titleM),
          const SizedBox(height: 8),
          NomadChoiceRow<Duration>(value: _after, options: _choices, onChanged: (d) => setState(() => _after = d)),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Where, or what',
            controller: _note,
            hint: 'Hiking to Cabo da Roca',
            helper: 'Optional. Sent with the text, so they know where to look.',
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 16),
          NomadText(
            '${contact.name} (${contact.phone}) is texted ${_after.inMinutes <= 15 ? 1 : 5} minutes after ${_hm(widget.clock().add(_after))} if you have not answered. '
            'An ordinary text from your phone: your operator may charge for it.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
          if (_problem case final p?) ...[const SizedBox(height: 12), NomadNotice(p, problem: true)],
          const SizedBox(height: 16),
          NomadButton(label: 'Start', expand: true, loading: _busy, onPressed: () => unawaited(_start())),
        ],
      ],
    );
  }
}
