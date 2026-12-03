import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/care_models.dart';
import '../care_carry.dart';
import '../data/card_translation.dart';
import '../data/care_store.dart';
import '../reminders.dart';
import '../ui/incident_screen.dart';
import '../ui/card_language_sheet.dart';
import '../ui/care_sheets.dart';
import '../ui/lock_screen_card.dart';
import '../ui/medical_card_screen.dart';
import 'care_tools.dart';
import 'iroh_agent.dart';
import 'iroh_art.dart';
import 'iroh_history.dart';
import '../data/nearby.dart';
import '../medical_lock.dart';
import 'iroh_brain.dart';
import 'iroh_moments.dart';
import 'iroh_music.dart';
import 'iroh_offline.dart';
import 'iroh_settings.dart';
import 'iroh_settings_sheet.dart';
import 'iroh_voice.dart';
import 'iroh_wake_word.dart';
import 'iroh_widgets.dart';
import 'iroh_wisdom.dart';

/// Opens Iroh above everything: the quick panel over the current screen, or
/// straight into his tea room ([room]).
Future<void> showIroh(BuildContext context, {required WidgetBuilder builder}) =>
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 380),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (context, _, _) => builder(context),
      ),
    );

/// Uncle Iroh, NOMAD's assistant (the handoff's "Alfred", recast as an agent).
/// Talk or type: he answers from the person's own data and acts through the
/// tools the shell and the person's modules registered (never a teammate's
/// module), asking before any change. Online with a free model when there's a
/// key and consent; otherwise his offline mind.
///
/// Two sizes, one conversation. The **panel** (his button, a long press,
/// "Hey Iroh") rises over whatever screen the person is on, so they keep their
/// place and see his changes happen behind him. Drag it up, or tap ⌃, and it
/// becomes his **tea room**: his portrait, and quiet music when the app has a
/// track. Drag the portrait down for the panel again; drag the panel down, tap
/// outside or press back to close.
///
/// He opens with a thought fitted to the moment ([IrohWisdom]): where the
/// person is, their journey, the hour, their Care record.
///
/// Composure motion (handoff §7): a 6 s idle breath under 0.6 % scale; each
/// reply rises 6 dp after a 300 ms pause, whole (no typing effect); tea steam
/// while he thinks; listening = a 1.5° lean and a hairline level meter.
/// Reduced motion: cuts. Never rendered in an emergency: the SOS key removes
/// him at once, with no exit animation, and his music stops.
class IrohScreen extends StatefulWidget {
  const IrohScreen({
    super.key,
    required this.store,
    required this.settings,
    required this.session,
    this.host,
    this.voice,
    this.wake,
    this.music,
    this.listen = false,
    this.room = false,
    this.clock = DateTime.now,
    this.lock,
  });

  final CareStore store;
  final IrohSettings settings;
  final NomadSession session;

  /// The shell (tools, SOS teardown, where the person is). He opens above it,
  /// so it's passed in.
  final ShellHost? host;
  final IrohVoice? voice;

  /// "Hey Iroh": held while he's open (one user of the microphone at a time).
  final IrohWakeWord? wake;

  /// His tea room's music.
  final IrohMusic? music;

  /// Start listening at once (opened by "Hey Iroh" or a long press).
  final bool listen;

  /// The fingerprint before medical details (null: no lock).
  final MedicalLock? lock;

  /// Open as his tea room rather than the panel (from Care's Iroh card).
  final bool room;
  final DateTime Function() clock;

  @override
  State<IrohScreen> createState() => _IrohScreenState();
}

class _IrohScreenState extends State<IrohScreen> with TickerProviderStateMixin, WidgetsBindingObserver {
  IrohAgent? _agent;
  late final IrohVoice _voice = widget.voice ?? SilentVoice();

  /// Everything he says aloud: whole replies, in order.
  late final SpeechQueue _speech = SpeechQueue(_voice);
  final _input = TextEditingController();
  final _scroll = ScrollController();
  VoidCallback? _stopListening;
  bool _listening = false;
  late bool _canListen = _voice.available;

  late final AnimationController _breath = AnimationController(vsync: this, duration: const Duration(seconds: 6));

  /// 0 = panel, 1 = tea room.
  late final AnimationController _size = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: widget.room ? 1 : 0,
  );
  late bool _room = widget.room;

  /// How far the panel is pulled down towards closing.
  double _pull = 0;

  bool _hasMusic = false;
  bool _resumed = true;
  late final IrohWisdom _wisdom = IrohWisdom(recent: widget.settings.recentSayings);

  String get _userId => widget.session.userId;

  /// This conversation's id in his memory.
  late final String _conversation = widget.store.newId();
  ShellHost? get _host => widget.host ?? ShellHost.maybeOf(context);

  @override
  void initState() {
    super.initState();
    unawaited(widget.wake?.hold());
    WidgetsBinding.instance.addObserver(this);
    _voice.speaking.addListener(_syncMusic);
    _voice.trouble.addListener(_onTrouble);
    widget.settings.addListener(_syncMusic);
    unawaited(
      widget.music?.available.then((yes) {
        if (!mounted) return;
        setState(() => _hasMusic = yes);
        _syncMusic();
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stopListening?.call();
    final host = _host;
    _stopListening = host?.onEmergency(_tearDown);
    _syncBreath();
    if (_agent != null) return;
    final record = widget.store.recordFor(_userId);
    _agent = IrohAgent(
      // The shell's tools plus every module's that opted in (Care, Me); in a
      // bare screen (tests), Care's own. His sayings are his own tool.
      tools: [
        ...(host?.assistantTools ?? careAssistantTools(widget.store)),
        _wisdomTool(),
        _recallTool(),
        _nearbyTool(),
      ],
      offline: OfflineBrain(
        medicines: () => [for (final m in widget.store.recordFor(_userId).medications) m.name],
        plans: () => [for (final p in widget.store.recordFor(_userId).plans) p.title],
        now: widget.clock,
      ),
      online: () => widget.settings.onlineFor(_userId),
      session: widget.session,
      contextOf: () => context,
      now: widget.clock,
      situation: () => _moment().describe(),
      memory: widget.settings.remember ? widget.store.conversations : null,
      conversationId: _conversation,
      remembered: _remembered,
      suggestOffline: _offlineSuggestions,
      unlockMedical: () =>
          widget.lock?.unlockOnce('Iroh would like to read your medical details') ?? Future.value(true),
      onSpeak: (t) {
        if (widget.settings.voice) unawaited(_speech.say(t));
      },
    )..addListener(_onAgent);
    if (widget.settings.thoughts) _agent!.share(_saying().text);
    final hello = _greeting(record);
    _agent!.greet(hello);
    if (_checkup() case final c?) _agent!.checklist(c);
    if (!widget.listen) {
      if (widget.settings.voice) unawaited(_speech.say(hello));
    } else {
      // Opened by voice ("Hey Iroh"): he greets, then listens once he has
      // finished (the microphone would hear his own voice otherwise). Muted,
      // or interrupted by a tap on Talk: no waiting.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (widget.settings.voice) {
          final finished = await _speech.say(hello).timeout(const Duration(seconds: 25), onTimeout: () => true);
          if (!finished) return;
        }
        if (mounted && !_listening) unawaited(_listen());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _syncMusic();
  }

  @override
  void dispose() {
    unawaited(widget.wake?.release());
    WidgetsBinding.instance.removeObserver(this);
    _voice.speaking.removeListener(_syncMusic);
    _voice.trouble.removeListener(_onTrouble);
    widget.settings.removeListener(_syncMusic);
    // Settles away after he's gone (the player outlives this screen).
    unawaited(widget.music?.fadeTo(0));
    _stopListening?.call();
    unawaited(_speech.silence());
    unawaited(_voice.stopListening());
    _agent?.removeListener(_onAgent);
    unawaited(_agent?.finish());
    _agent?.dispose();
    _input.dispose();
    _scroll.dispose();
    _breath.dispose();
    _size.dispose();
    super.dispose();
  }

  void _tearDown() {
    unawaited(widget.music?.fadeTo(0, now: true));
    unawaited(_speech.silence());
    final route = ModalRoute.of(context);
    if (mounted && route != null && route.isActive) Navigator.of(context).removeRoute(route);
  }

  void _close() => unawaited(Navigator.of(context).maybePop());

  String? _toldTrouble;

  /// His own voice failed: say why once, then he speaks with the phone's.
  void _onTrouble() {
    final t = _voice.trouble.value;
    if (t == null || t == _toldTrouble || !mounted) return;
    _toldTrouble = t;
    _agent?.aside('$t Using my other voice.');
  }

  /// His idle breath, only where his portrait shows.
  void _syncBreath() {
    if (!_room || NomadMotion.of(context).reduced) {
      _breath.stop();
    } else if (!_breath.isAnimating) {
      unawaited(_breath.repeat(reverse: true));
    }
  }

  // Music ---------------------------------------------------------------------

  /// Very gentle: a tenth of the phone's media volume, less under his voice.
  static const teaRoom = 0.10, underVoice = 0.04;

  /// Only in the tea room; silent while he listens (the microphone would hear
  /// it); dipped while he speaks; paused when the app is in the background.
  void _syncMusic() {
    final music = widget.music;
    if (music == null || !mounted) return;
    final on = _room && _hasMusic && widget.settings.music && !_listening && _resumed;
    unawaited(music.fadeTo(!on ? 0 : (_voice.speaking.value ? underVoice : teaRoom)));
  }

  // Panel ⇄ tea room ----------------------------------------------------------

  void _settle(bool room) {
    if (room != _room) setState(() => _room = room);
    _syncBreath();
    if (NomadMotion.of(context).reduced) {
      _size.value = room ? 1 : 0;
    } else {
      unawaited(_size.animateTo(room ? 1 : 0, curve: Curves.easeOutCubic));
    }
    _syncMusic();
  }

  void _drag(DragUpdateDetails d, double travel) {
    final dy = d.primaryDelta ?? 0;
    if (!_room && _size.value == 0 && (dy > 0 || _pull > 0)) {
      setState(() => _pull = math.max(0, _pull + dy));
    } else {
      _size.value -= dy / travel;
    }
  }

  void _dragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (_pull > 0) {
      if (_pull > 90 || v > 700) return _close();
      setState(() => _pull = 0);
      return;
    }
    _settle(v < -500 || (v.abs() <= 500 && _size.value > 0.4));
  }

  // Wisdom --------------------------------------------------------------------

  IrohMoment _moment({bool upset = false}) {
    final host = _host;
    return IrohMoment(
      now: widget.clock(),
      place: host?.place,
      journey: host?.journey,
      record: widget.store.recordFor(_userId),
      lastTool: _agent?.lastTool,
      upset: upset,
    );
  }

  IrohSaying _saying({bool upset = false}) {
    final s = _wisdom.pick(_moment(upset: upset));
    widget.settings.recentSayings = _wisdom.recent;
    return s;
  }

  AssistantTool _wisdomTool() => AssistantTool(
    name: 'iroh_wisdom',
    description: "Gives one of Iroh's sayings, fitted to what the person is doing (their screen, their journey, the hour). Use when they ask for wisdom, advice or encouragement, or say they feel low. With kind 'quote': one of his real lines from the show, when they ask for a quote, a famous line, or something he really said. Give it exactly as it is, and nothing else from the show.",
    parameters: const {
      'kind': {
        'type': 'string',
        'enum': ['saying', 'quote'],
        'description': "'quote' for a real line from the show; default 'saying'.",
      },
      'feeling': {
        'type': 'string',
        'enum': ['low', 'fine'],
        'description': "'low' when they said they feel sad, tired, lonely or lost.",
      },
    },
    run: (args, _) async {
      final low = args['feeling'] == 'low';
      if (args['kind'] == 'quote') {
        final line = _wisdom.quote(comfort: low);
        return AssistantResult('From the show, word for word: "$line"', display: line);
      }
      return AssistantResult(_saying(upset: low).text);
    },
  );

  /// What he remembers: the digests of the last few conversations.
  String _remembered() {
    if (!widget.settings.remember) return '';
    // Conversations about their health only once this one is unlocked.
    final medical = _agent?.medicalUnlocked ?? false;
    final past = [
      for (final c in widget.store.conversations.forUser(_userId))
        if (c.id != _conversation && c.digest != null && (medical || !c.medical)) c,
    ].take(5).toList();
    if (past.isEmpty) return '';
    final now = widget.clock();
    return [
      'What you remember from earlier conversations with them (newest first). Use it naturally when it helps; never recite it; to find more, use iroh_recall:',
      for (final c in past) '- ${conversationWhen(c.startedAt, now)}: ${c.digest}',
    ].join('\n');
  }

  AssistantTool _recallTool() => AssistantTool(
    name: 'iroh_recall',
    description: 'Searches your earlier conversations with this person by words ("ankle", "pharmacy Lisbon"). Use when they refer to something they told you before, or ask what they said.',
    parameters: const {
      'about': {'type': 'string', 'description': 'A few words to look for.'},
    },
    run: (args, _) async {
      final memory = widget.store.conversations;
      final anyMedical = memory.forUser(_userId).any((c) => c.medical && c.id != _conversation);
      // Earlier talks about their health open with the fingerprint, as in Care.
      final medical = anyMedical && (_agent?.medicalUnlocked == true || await _agent!.unlockForConversation());
      final hits = memory.search(_userId, '${args['about'] ?? ''}', except: _conversation, medical: medical);
      if (hits.isEmpty) return const AssistantResult('Nothing about that in earlier conversations.');
      final now = widget.clock();
      return AssistantResult(
        hits
            .map(
              (h) =>
                  '${conversationWhen(h.line.at, now)}, ${h.line.fromIroh ? 'you said' : 'they said'}: "${h.line.text}"',
            )
            .join('\n'),
      );
    },
  );

  AssistantTool _nearbyTool() => AssistantTool(
    name: 'care_find_nearby',
    description: "Finds pharmacies, hospitals or doctors near the person, with today's opening hours when known, and shows them as a list they can tap to open in maps. Uses the phone's position, rounded to about 100 m and sent to OpenStreetMap only for this search. Tell them what is open; never promise hours (they come from volunteers).",
    parameters: const {
      'kind': {
        'type': 'string',
        'enum': ['pharmacy', 'hospital', 'doctor'],
      },
      'open_now': {'type': 'boolean', 'description': 'They asked for places open now.'},
    },
    run: (args, _) async {
      final kind = PlaceKind.parse(args['kind']);
      final host = _host;
      if (host == null) return const AssistantResult.failed('Places nearby need the app around me.');
      final here = await host.locate();
      if (here == null) {
        return const AssistantResult.failed(
          "The phone couldn't say where they are (location off or not allowed). Care, Find help nearby, opens the maps app instead.",
        );
      }
      List<Place> places;
      try {
        places = await NearbyFinder(client: widget.settings.client)
            .find(latitude: here.latitude, longitude: here.longitude, kind: kind);
      } on Object {
        unawaited(host.openMap(kind.one));
        return AssistantResult('OpenStreetMap could not be reached; the maps app was opened on "${kind.one}" instead.');
      }
      final now = widget.clock();
      if (places.isEmpty) {
        return AssistantResult('No ${kind.many} found within ${kind.radius ~/ 1000} km in OpenStreetMap.');
      }
      final openNow = args['open_now'] == true;
      final open = [
        for (final p in places)
          if (p.openAt(now).state == OpenState.open) p,
      ];
      final unknown = [
        for (final p in places)
          if (p.openAt(now).state == OpenState.unknown) p,
      ];
      final shown = (openNow ? [...open, ...unknown] : places).take(5).toList();
      _agent?.show(PlacesCard(kind, shown, now));
      String line(Place p) {
        final o = p.openAt(now);
        return [
          p.name,
          p.distance,
          switch (o.state) {
            OpenState.open => o.until == null ? 'open now' : 'open until ${o.until}',
            OpenState.closed => o.opens == null ? 'closed today' : 'closed, opens ${o.opens}',
            OpenState.unknown => 'hours unknown',
          },
          if (p.emergency) 'has an emergency department',
          ?p.address,
        ].join(', ');
      }

      return AssistantResult(
        [
          'Shown to them as a list (nearest first):',
          ...shown.map(line),
          if (openNow && open.isEmpty) 'None is known to be open now; the others have no hours in OpenStreetMap.',
        ].join('\n'),
      );
    },
  );

  /// After an offline reply: what fits what was just done.
  List<String> _offlineSuggestions(String? lastTool) => switch (lastTool) {
    'care_log_dose' => ['What else do I take?', 'A word of wisdom'],
    'care_note_incident' => ['Make a report for a doctor', 'Pharmacies near me'],
    'care_breathing' => ['A word of wisdom', 'Walk me through my plan'],
    'care_show_doctor_card' => ['Hospitals near me', 'Make a report for a doctor'],
    _ => ["What's next on my journey?", 'Pharmacies near me', 'Note something that happened'],
  };

  void _openHistory() => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IrohHistoryScreen(
          memory: widget.store.conversations,
          userId: _userId,
          clock: widget.clock,
          unlock: widget.lock == null
              ? null
              : () => widget.lock!.unlockOnce('To open a conversation about your health'),
        ),
      ),
    ),
  );

  int _seen = 0;

  void _onAgent() {
    if (!mounted) return;
    final agent = _agent!;
    // He opened a place in the app: step aside so it can be seen.
    if (agent.used != _seen) {
      _seen = agent.used;
      if (agent.lastTool == 'app_open' || agent.lastTool == 'account_sign_out') {
        // Remove this screen, not whatever opened on top (Settings is a sheet).
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final route = ModalRoute.of(context);
          if (mounted && route != null && route.isActive) Navigator.of(context).removeRoute(route);
        });
      }
    }
    setState(() {});
    // Keep the newest line in view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        unawaited(
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOut,
          ),
        );
      }
    });
  }

  /// The moment Iroh brings up when he opens (once each): a journey within
  /// two days, a new country, coming home. Built from the person's own data,
  /// each line with a one-tap fix that ticks itself.
  Checklist? _checkup() {
    final host = _host;
    if (host == null) return null;
    final moment = momentFor(host);
    if (moment == null) return null;
    final uid = _userId;
    CareRecord r() => widget.store.recordFor(uid);
    late final Checklist list;
    var ticked = 0;
    void again() {
      if (!mounted) return;
      setState(() {});
      // The vibration language: a line ticked, or the whole list.
      final todo = list.items.where((i) => i.icon == null);
      final now = todo.where((i) => i.done()).length;
      if (now > ticked) now == todo.length ? NomadHaptics.allDone() : NomadHaptics.ticked();
      ticked = now;
    }

    Future<void> sheet(Future<Object?> open) => open.then((_) => again());
    final cardTranslated = CheckItem(
      'Your card in the local language, for a doctor abroad',
      done: () => moment.country == null
          ? widget.store.translationsFor(uid).isNotEmpty
          : widget.store.translation(uid, CardLanguage.forCountry(moment.country)?.code ?? '') != null,
      action: 'Prepare it',
      onAction: () =>
          unawaited(sheet(showCardLanguageSheet(context, store: widget.store, settings: widget.settings, userId: uid))),
    );
    final lockScreen = CheckItem(
      'Your medical card on your lock screen, for a paramedic',
      done: () =>
          widget.settings.lockScreenFor(uid) == lockScreenSignature(r(), widget.store.translationsFor(uid).firstOrNull),
      action: widget.settings.lockScreenFor(uid) == null ? 'Put it there' : 'Update it',
      onAction: () => unawaited(
        sheet(
          showLockScreenSheet(
            context,
            store: widget.store,
            settings: widget.settings,
            userId: uid,
            name: widget.session.offline ? null : widget.session.displayName,
          ),
        ),
      ),
    );

    switch (moment.kind) {
      case MomentKind.leaving:
        final meds = r().medications;
        final start = host.journey.start;
        const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
        list = Checklist(start == null ? 'Before you leave' : 'Before you leave on ${days[start.weekday - 1]}', [
          if (meds.isNotEmpty)
            CheckItem(
              'Pack your medicines: ${meds.map((m) => m.name).join(', ')}',
              done: () => r().medications.every((m) => host.isCarried(CareCarry.refFor(m))),
              action: 'Put them in the Kit',
              onAction: () {
                for (final m in r().medications) {
                  host.carry(CareCarry.refFor(m));
                }
                again();
              },
            ),
          if (r().primaryContact case final c?)
            CheckItem(
              "${c.name}'s number has its country code, so it works abroad",
              done: () => r().primaryContact?.phone.trim().startsWith('+') ?? false,
              action: 'Fix the number',
              onAction: () => unawaited(
                sheet(showContactSheet(context, store: widget.store, userId: uid, existing: r().primaryContact)),
              ),
            )
          else
            CheckItem(
              'An emergency contact the SOS screen can call',
              done: () => r().primaryContact != null,
              action: 'Add one',
              onAction: () => unawaited(sheet(showContactSheet(context, store: widget.store, userId: uid))),
            ),
          if (r().isEmpty)
            CheckItem(
              'Your medical card, for a responder',
              done: () => !r().isEmpty,
              action: 'Fill it in',
              onAction: () => unawaited(
                sheet(
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => MedicalCardScreen(store: widget.store, userId: uid),
                    ),
                  ),
                ),
              ),
            )
          else ...[
            cardTranslated,
            lockScreen,
          ],
        ]);
      case MomentKind.arrived:
        final lang = CardLanguage.forCountry(moment.country);
        final ingredients = [
          for (final m in r().medications)
            if (m.ingredient case final i?) '$i (${m.name})',
        ];
        // Reminders follow the phone's clock, which moved here: the same hours
        // as at home instead (a pill every 12 h stays 12 h apart)?
        final ringing = [
          for (final m in r().medications)
            if (reminds(m)) m,
        ];
        final home = widget.settings.homeZone;
        final homeCity = home?.split('/').last.replaceAll('_', ' ');
        list = Checklist('Welcome to ${moment.countryName ?? 'a new country'}', [
          if (moment.emergencyNumber case final n?) CheckItem.info('Emergency number here: $n', NomadGlyphs.phone),
          if (lang != null && lang.code != 'en')
            CheckItem.info('A pharmacy here: "${lang.pharmacy}"', NomadGlyphs.care),
          if (ingredients.isNotEmpty)
            CheckItem.info('Brands differ here: ask for the ingredient. ${ingredients.join(', ')}', NomadGlyphs.tag),
          if (ringing.isNotEmpty && home != null)
            CheckItem(
              'Your medicine reminders on $homeCity time, the same hours as at home',
              done: () => r().medications.where(reminds).every((m) => m.homeZone != null),
              action: 'Keep $homeCity time',
              onAction: () => unawaited(() async {
                for (final m in r().medications.where(reminds)) {
                  await widget.store.saveMedication(m.copyWith(homeZone: home));
                }
                again();
              }()),
            ),
          if (!r().isEmpty && lang != null && lang.code != 'en') cardTranslated,
          if (!r().isEmpty) lockScreen,
        ]);
      case MomentKind.home:
        final carried = [
          for (final m in r().medications)
            if (host.isCarried(CareCarry.refFor(m))) m,
        ];
        final over = [
          for (final m in r().medications)
            if (m.endDate != null
                ? widget.clock().isAfter(m.endDate!.add(const Duration(days: 1)))
                : courseOver(m.schedule, m.createdAt, widget.clock()))
              m,
        ];
        list = Checklist('Welcome home', [
          if (carried.isNotEmpty)
            CheckItem(
              'Take your medicines out of the Kit',
              done: () => !r().medications.any((m) => host.isCarried(CareCarry.refFor(m))),
              action: 'Unpack them',
              onAction: () {
                for (final m in r().medications) {
                  host.uncarry(CareCarry.refFor(m));
                }
                again();
              },
            ),
          for (final m in over)
            CheckItem(
              m.schedule == null
                  ? '${m.name}: the course should be over'
                  : '${m.name}: the course (${m.schedule!.toLowerCase()}) should be over',
              done: () => widget.store.medicationById(m.id) == null,
              action: 'Remove it from your card',
              onAction: () => unawaited(widget.store.deleteMedication(m.id).then((_) => again())),
            ),
          CheckItem(
            'Anything happen to your health on the trip? Note it for a doctor later',
            done: () => widget.store
                .incidentsFor(uid)
                .any((i) => host.journey.start == null || !i.happenedAt.isBefore(host.journey.start!)),
            action: 'Note it',
            onAction: () => unawaited(sheet(openIncident(context, store: widget.store, userId: uid))),
          ),
        ]);
    }
    // Nothing to do (only things to know count when there's something else)?
    final todo = list.items.where((i) => i.icon == null);
    ticked = todo.where((i) => i.done()).length;
    if (moment.kind != MomentKind.arrived && todo.isNotEmpty && todo.every((i) => i.done())) return null;
    if (list.items.isEmpty) return null;
    widget.settings.markSeen('$uid:${moment.id}');
    return list;
  }

  String _greeting(CareRecord r) {
    final now = widget.clock();
    final hello = switch (now.hour) {
      < 5 => 'You are up late',
      < 12 => 'Good morning',
      < 18 => 'Good afternoon',
      _ => 'Good evening',
    };
    final name = widget.session.offline ? '' : ', ${widget.session.displayName.split(' ').first}';
    // Locked: nothing medical is named before the fingerprint.
    final locked = widget.lock?.enabled ?? false;
    final notes = <String>[
      if (r.isEmpty)
        'Your medical card is still empty; say "add an allergy" or "my blood type is O+" and I will note it.',
      if (!r.isEmpty && r.contacts.isEmpty) 'You have no emergency contact yet.',
      for (final p in r.plans)
        if (!p.reviewed)
          locked
              ? 'One of your care plans is not reviewed, so the SOS screen does not offer it yet.'
              : 'Your plan "${p.title}" is not reviewed, so the SOS screen does not offer it yet.',
    ];
    return ['$hello$name. What can I do for you?', if (notes.isNotEmpty) notes.take(2).join(' ')].join(' ');
  }

  Future<void> _send([String? text]) async {
    final t = (text ?? _input.text).trim();
    if (t.isEmpty) return;
    _input.clear();
    await _speech.silence();
    await _agent!.say(t);
  }

  Future<void> _listen() async {
    if (_listening) return _voice.stopListening();
    // First Talk: Android asks for the microphone here, not on opening.
    if (!await _voice.prepare()) {
      if (mounted) {
        setState(() => _canListen = false);
        _agent!.greet('I cannot hear you: the microphone is not allowed. You can still type to me.');
      }
      return;
    }
    await _speech.silence();
    setState(() => _listening = true);
    _syncMusic();
    await _voice.listen(
      onWords: (w) {
        if (mounted) _input.text = w;
      },
      onDone: (w) {
        if (!mounted) return;
        setState(() => _listening = false);
        _syncMusic();
        if (w.trim().isNotEmpty) unawaited(_send(w));
      },
    );
  }

  IrohArt _art(BuildContext context) => switch (_agent?.lastTool) {
    'care_log_dose' || 'care_add_medicine' || 'care_remove_medicine' => IrohArt.tea,
    'care_breathing' => IrohArt.meditate,
    _ => IrohArt.talking(Theme.of(context).brightness),
  };

  void _toggleVoice() => setState(() {
    widget.settings.voice = !widget.settings.voice;
    if (!widget.settings.voice) unawaited(_speech.silence());
  });

  /// The mode button: his offline mind (nothing leaves the phone) or the online one.
  void _toggleMode() {
    final settings = widget.settings;
    final agent = _agent!;
    final wasOnline = settings.onlineFor(_userId) != null && !agent.offlineNow;
    setState(() {
      if (wasOnline) {
        settings.offlineOnly = true;
        agent.note(
          'Offline mode: I answer from this phone, and nothing you say leaves it. I understand less this way.',
        );
        return;
      }
      settings.offlineOnly = false;
      agent.offlineNow = false;
      if (!settings.hasKey) {
        agent.note('This copy of NOMAD was built without an online service, so I can only answer offline.');
      } else if (settings.consent(_userId) != true) {
        // What is sent, and to whom, is said before anything leaves the phone.
        settings.clearConsent(_userId);
      } else {
        agent.note('Online mode: I answer through ${settings.provider.label} from your next message.');
      }
    });
    NomadHaptics.done();
  }

  void _openSettings() => unawaited(
    showNomadSheet<void>(
      context: context,
      expand: true,
      builder: (_) => IrohSettingsSheet(
        settings: widget.settings,
        userId: _userId,
        wakeWord: widget.wake != null,
        music: _hasMusic,
        askMicrophone: widget.wake?.askMicrophone,
        wake: widget.wake,
      ),
    ).then((_) {
      if (mounted) setState(() {});
    }),
  );

  @override
  Widget build(BuildContext context) => LiveNomadTheme(child: Builder(builder: _frame));

  Widget _frame(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    final mq = MediaQuery.of(context);
    final reduced = NomadMotion.of(context).reduced;
    final route = ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    final agent = _agent!;
    final settings = widget.settings;
    final consent = settings.consent(_userId);
    final online = settings.onlineFor(_userId) != null && !agent.offlineNow;

    final full = mq.size.height;
    final keyboard = mq.viewInsets.bottom;
    // The panel: a little over half the screen, never under the status bar or the keyboard.
    final panel = math.max(240.0, math.min(math.min(full * 0.58, 560.0), full - keyboard - mq.padding.top - 24));
    // The portrait yields to the keyboard and to large text.
    final portrait = !l.largeText && full >= 640 ? full * 0.26 * (1 - (keyboard / 280).clamp(0.0, 1.0)) : 0.0;
    final travel = math.max(1.0, full - panel);

    final conversation = CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(l.screenMargin, 4, l.screenMargin, 16),
          sliver: SliverList.list(
            children: [
              if (_room)
                _Header(
                  online: online,
                  providerName: settings.provider.label,
                  voiceOn: settings.voice,
                  onMode: _toggleMode,
                  onVoice: _toggleVoice,
                  onSettings: _openSettings,
                  onHistory: _openHistory,
                ),
              if (settings.hasKey && consent == null)
                _ConsentCard(
                  provider: settings.provider,
                  onAnswer: (yes) => setState(() => settings.setConsent(_userId, yes)),
                ),
              for (final item in agent.items) _ItemView(item: item, agent: agent, lock: widget.lock),
              if (agent.thinking)
                const Padding(padding: EdgeInsets.only(left: 44, top: 6), child: SteamIndicator(visible: true)),
            ],
          ),
        ),
      ],
    );

    final input = _InputBar(
      controller: _input,
      listening: _listening,
      canListen: _canListen,
      level: _voice.level,
      busy: agent.thinking,
      suggestions: agent.thinking
          ? const []
          : agent.items.whereType<SaidByPerson>().isEmpty
          ? _suggestions()
          : agent.suggestions,
      onSend: () => unawaited(_send()),
      onSuggestion: (s) => unawaited(_send(s)),
      onMic: () => unawaited(_listen()),
    );

    final sheet = AnimatedBuilder(
      animation: _size,
      builder: (context, _) {
        final t = _size.value;
        final radius = NomadRadiusTokens.sheet * (1 - t);
        return Transform.translate(
          offset: Offset(0, _pull),
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboard * (1 - t)),
            child: SizedBox(
              height: lerpDouble(panel, full, t),
              child: Material(
                color: c.surfaceGround,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(radius))),
                child: Column(
                  children: [
                    // The top drags: up for the tea room, down for the panel or to close.
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragUpdate: (d) => _drag(d, travel),
                      onVerticalDragEnd: _dragEnd,
                      child: Column(
                        children: [
                          if (t < 1)
                            ClipRect(
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                heightFactor: 1 - t,
                                child: Opacity(
                                  opacity: 1 - t,
                                  child: _PanelHeader(
                                    online: online,
                                    providerName: settings.provider.label,
                                    voiceOn: settings.voice,
                                    onVoice: _toggleVoice,
                                    onHistory: _openHistory,
                                    onRoom: () => _settle(true),
                                    onClose: _close,
                                  ),
                                ),
                              ),
                            ),
                          if (t > 0 && portrait > 0)
                            SizedBox(
                              height: portrait * t,
                              child: ClipRect(
                                child: OverflowBox(
                                  alignment: Alignment.bottomCenter,
                                  minHeight: portrait,
                                  maxHeight: portrait,
                                  child: Opacity(
                                    opacity: t,
                                    child: Transform.rotate(
                                      // Listening: a 1.5° lean towards you.
                                      angle: _listening && !reduced ? -0.026 : 0,
                                      child: IrohStage(
                                        art: _art(context),
                                        breath: _breath,
                                        height: portrait,
                                        backLabel: 'Back',
                                        onBack: _close,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else if (t > 0)
                            SizedBox(height: mq.padding.top * t + 8),
                        ],
                      ),
                    ),
                    Expanded(child: conversation),
                    Padding(
                      padding: EdgeInsets.only(bottom: math.max(keyboard * t, keyboard > 0 ? 0 : mq.padding.bottom)),
                      child: input,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    return DockKit(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            // Tap outside the panel to close; the screen behind stays visible.
            Positioned.fill(
              child: Semantics(
                label: 'Close Iroh',
                button: true,
                child: GestureDetector(
                  onTap: _close,
                  child: FadeTransition(
                    opacity: reduced ? kAlwaysCompleteAnimation : route,
                    child: ColoredBox(color: c.scrim.withValues(alpha: c.scrim.a * 0.6)),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: SlideTransition(
                position: reduced
                    ? const AlwaysStoppedAnimation(Offset.zero)
                    : route.drive(
                        Tween(
                          begin: const Offset(0, 1),
                          end: Offset.zero,
                        ).chain(CurveTween(curve: Curves.easeOutCubic)),
                      ),
                child: sheet,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<String> _suggestions() {
    final r = widget.store.recordFor(_userId);
    return [
      "What's next on my journey?",
      'A word of wisdom',
      'A quote from Uncle Iroh',
      if (r.medications.isNotEmpty)
        widget.lock?.enabled ?? false ? 'I took my medicine' : 'I took my ${r.medications.first.name}',
      if (r.plans.isNotEmpty) 'Walk me through my plan',
      'Breathe with me',
      if (r.hasMedicalCard) 'Show my medical card to a doctor' else 'My blood type is O+',
    ];
  }
}

/// The panel's top: grabber, who he is, and three small controls.
class _PanelHeader extends StatelessWidget {
  const _PanelHeader({
    required this.online,
    required this.providerName,
    required this.voiceOn,
    required this.onVoice,
    required this.onHistory,
    required this.onRoom,
    required this.onClose,
  });

  final bool online;
  final String providerName;
  final bool voiceOn;
  final VoidCallback onVoice;
  final VoidCallback onHistory;
  final VoidCallback onRoom;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(l.screenMargin, 0, l.screenMargin - 8, 4),
      child: Column(
        children: [
          const NomadSheetGrabber(),
          Row(
            children: [
              ExcludeSemantics(
                child: CircleAvatar(
                  radius: 18,
                  backgroundImage: IrohArt.smile.provider(cacheWidth: (72 * mq.devicePixelRatio).round()),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(header: true, child: const NomadText('Uncle Iroh', spec: NomadTypeTokens.titleM)),
                    NomadText(
                      online ? 'Online · $providerName' : 'Offline mind',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkTertiary,
                    ),
                  ],
                ),
              ),
              _IconTap(
                glyph: voiceOn ? NomadGlyphs.sound : NomadGlyphs.soundOff,
                label: voiceOn ? 'Mute Iroh' : 'Let Iroh speak',
                onTap: onVoice,
              ),
              _IconTap(glyph: NomadGlyphs.clock, label: 'Past conversations', onTap: onHistory),
              _IconTap(glyph: NomadGlyphs.up, label: "Open Iroh's tea room", onTap: onRoom),
              _IconTap(glyph: NomadGlyphs.close, label: 'Close Iroh', onTap: onClose),
            ],
          ),
        ],
      ),
    );
  }
}

/// A 48 dp round touch target around a glyph.
class _IconTap extends StatelessWidget {
  const _IconTap({required this.glyph, required this.label, required this.onTap});

  final NomadGlyph glyph;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: InkResponse(
      onTap: onTap,
      radius: 22,
      child: SizedBox.square(
        dimension: 48,
        child: Center(child: NomadIcon(glyph, size: 22, color: context.nomadColors.inkSecondary)),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.online,
    required this.providerName,
    required this.voiceOn,
    required this.onMode,
    required this.onVoice,
    required this.onSettings,
    required this.onHistory,
  });

  /// Switches between his online and offline minds.
  final VoidCallback onMode;

  final bool online;
  final String providerName;
  final bool voiceOn;
  final VoidCallback onVoice;
  final VoidCallback onSettings;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    // Wraps at narrow widths and large text instead of overflowing.
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        NomadText('Uncle Iroh', spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
        Semantics(
          button: true,
          label: online ? 'Online mode. Switch to offline.' : 'Offline mode. Switch to online.',
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onMode,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Center(
                widthFactor: 1,
                child: NomadPill(online ? 'Online · $providerName  ⇄' : 'Offline  ⇄', strong: online),
              ),
            ),
          ),
        ),
        NomadButton.ghost(label: voiceOn ? 'Voice on' : 'Muted', compact: true, onPressed: onVoice),
        NomadButton.ghost(label: 'Past conversations', compact: true, onPressed: onHistory),
        NomadButton.ghost(label: 'Settings', compact: true, onPressed: onSettings),
      ],
    );
  }
}

/// Asked once per person, before anything leaves the phone.
class _ConsentCard extends StatelessWidget {
  const _ConsentCard({required this.provider, required this.onAnswer});

  final IrohProvider provider;
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: NomadCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const NomadText('Use Iroh online?', spec: NomadTypeTokens.titleM),
            const SizedBox(height: 4),
            NomadText(
              'Online, Iroh understands anything you say. Your messages, and what he looks up to answer (for example your allergies), are sent to ${provider.label}. ${provider.privacy} Offline, nothing leaves this phone.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                NomadButton(label: 'Use online', compact: true, onPressed: () => onAnswer(true)),
                NomadButton.secondary(label: 'Stay offline', compact: true, onPressed: () => onAnswer(false)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ItemView extends StatelessWidget {
  const _ItemView({required this.item, required this.agent, this.lock});

  final IrohItem item;
  final IrohAgent agent;
  final MedicalLock? lock;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final mq = MediaQuery.of(context);
    Widget bubble(String text, {required bool iroh, bool generated = false}) => _Rise(
      key: ObjectKey(item),
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          mainAxisAlignment: iroh ? MainAxisAlignment.start : MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (iroh) ...[
              ExcludeSemantics(
                child: CircleAvatar(
                  radius: 16,
                  backgroundImage: IrohArt.smile.provider(cacheWidth: (64 * mq.devicePixelRatio).round()),
                ),
              ),
              const SizedBox(width: 8),
            ],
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
                  label: iroh ? 'Iroh: $text${generated ? '. AI-generated, not medical advice.' : ''}' : 'You: $text',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      NomadText(
                        text,
                        spec: NomadTypeTokens.bodyM.withSize(15.5),
                        color: iroh ? c.inkPrimary : c.stateSelectedFg,
                      ),
                      // Cahier FR-29: an AI answer says so; the SOS key is always above.
                      if (generated)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: NomadText(
                            'AI-generated · not medical advice',
                            spec: NomadTypeTokens.bodyS.withSize(11.5),
                            color: c.inkTertiary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return switch (item) {
      SaidByIroh(:final text, :final generated) => bubble(text, iroh: true, generated: generated),
      SaidByPerson(:final text) => bubble(text, iroh: false),
      final Checklist list => Padding(
        padding: const EdgeInsets.only(top: 12, left: 40),
        child: NomadCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText(list.title, spec: NomadTypeTokens.titleM),
              const SizedBox(height: 6),
              for (final i in list.items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: i.icon != null
                              ? NomadIcon(i.icon!, size: 18, color: c.inkSecondary)
                              : i.done()
                              ? NomadIcon(NomadGlyphs.check, size: 18, color: c.accentMeadow)
                              : Container(
                                  width: 16,
                                  height: 16,
                                  margin: const EdgeInsets.all(1),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(color: c.inkTertiary, width: 1.5),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              NomadText(
                                i.text,
                                spec: NomadTypeTokens.bodyM,
                                color: i.icon == null && i.done() ? c.inkTertiary : c.inkPrimary,
                              ),
                              if (!i.done() && i.action != null)
                                NomadButton.ghost(label: i.action!, compact: true, onPressed: i.onAction),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      final Question q => Padding(
        padding: const EdgeInsets.only(top: 10, left: 40),
        child: NomadCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText(q.text, spec: NomadTypeTokens.titleM),
              const SizedBox(height: 10),
              if (q.answer == null)
                Wrap(
                  spacing: 8,
                  children: [
                    NomadButton(label: 'Yes', compact: true, onPressed: () => agent.answer(q, true)),
                    NomadButton.secondary(label: 'No', compact: true, onPressed: () => agent.answer(q, false)),
                  ],
                )
              else
                NomadText(
                  q.answer! ? 'You said yes.' : 'You said no.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
            ],
          ),
        ),
      ),
      Did(:final text, :final ok) => Padding(
        padding: const EdgeInsets.only(top: 8, left: 40),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadIcon(ok ? NomadGlyphs.check : NomadGlyphs.close, size: 16, color: ok ? c.accentMeadow : c.inkTertiary),
            const SizedBox(width: 6),
            Expanded(
              child: NomadText(text, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
            ),
          ],
        ),
      ),
      Thought(:final text) => _Rise(
        key: ObjectKey(item),
        child: Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 2),
          child: Semantics(
            label: "Iroh's thought: $text",
            excludeSemantics: true,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: c.accentMeadow, width: 2)),
              ),
              child: NomadText('“$text”', spec: NomadTypeTokens.bodyM.withSize(15.5), color: c.inkSecondary),
            ),
          ),
        ),
      ),
      final UnlockCard card => Padding(
        padding: const EdgeInsets.only(top: 12, left: 40),
        child: NomadCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText(
                card.done ? 'Medical details unlocked for this conversation' : 'Your medical details are locked',
                spec: NomadTypeTokens.titleM,
              ),
              if (!card.done) ...[
                const SizedBox(height: 4),
                NomadText(
                  'Your fingerprint, face or phone PIN. Once is enough for this conversation.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
                if (lock?.problem case final p?) ...[
                  const SizedBox(height: 8),
                  NomadNotice("The phone's lock didn't open: $p", problem: true),
                ],
                const SizedBox(height: 10),
                NomadButton(
                  label: 'Unlock',
                  compact: true,
                  onPressed: agent.thinking ? null : () => unawaited(agent.unlockAndRetry(card)),
                ),
              ],
            ],
          ),
        ),
      ),
      PlacesCard(:final kind, :final places, :final at) => Padding(
        padding: const EdgeInsets.only(top: 12, left: 40),
        child: NomadCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText(
                '${kind.many[0].toUpperCase()}${kind.many.substring(1)} near you',
                spec: NomadTypeTokens.titleM,
              ),
              for (final p in places)
                Builder(
                  builder: (context) {
                    final o = p.openAt(at);
                    final (status, color) = switch (o.state) {
                      OpenState.open => (o.until == null ? 'Open now' : 'Open until ${o.until}', c.accentMeadow),
                      OpenState.closed => (o.opens == null ? 'Closed today' : 'Closed · opens ${o.opens}', c.signalSos),
                      OpenState.unknown => ('Hours unknown', c.inkTertiary),
                    };
                    return InkWell(
                      onTap: () =>
                          unawaited(ShellHost.maybeOf(context)?.openMap('${p.latitude},${p.longitude}(${p.name})')),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: MergeSemantics(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              NomadText(p.name, spec: NomadTypeTokens.bodyM),
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: status,
                                      style: TextStyle(color: color, fontWeight: FontWeight.w600),
                                    ),
                                    TextSpan(
                                      text: [' · ${p.distance}', if (p.emergency) ' · emergency department'].join(),
                                    ),
                                  ],
                                ),
                                style: NomadTypography.styleFor(NomadTypeTokens.bodyS, color: c.inkSecondary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              NomadText(
                'From OpenStreetMap; hours are added by volunteers. Tap one to open it in maps.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkTertiary,
              ),
            ],
          ),
        ),
      ),
      Aside(:final text) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Center(
          child: NomadText(text, spec: NomadTypeTokens.bodyS, color: c.inkTertiary, textAlign: TextAlign.center),
        ),
      ),
    };
  }
}

/// A reply arrives: 300 ms pause, then it rises 6 dp, whole.
class _Rise extends StatefulWidget {
  const _Rise({super.key, required this.child});

  final Widget child;

  @override
  State<_Rise> createState() => _RiseState();
}

class _RiseState extends State<_Rise> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  Timer? _pause;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_in.value > 0 || _pause != null) return;
    if (NomadMotion.of(context).reduced) {
      _in.value = 1;
    } else {
      _pause = Timer(const Duration(milliseconds: 300), () {
        if (mounted) unawaited(_in.forward());
      });
    }
  }

  @override
  void dispose() {
    _pause?.cancel();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _in,
    builder: (context, child) {
      final t = Curves.easeInOutSine.transform(_in.value);
      return Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 6 * (1 - t)), child: child),
      );
    },
    child: widget.child,
  );
}

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.listening,
    required this.canListen,
    required this.level,
    required this.busy,
    required this.suggestions,
    required this.onSend,
    required this.onSuggestion,
    required this.onMic,
  });

  final TextEditingController controller;
  final bool listening;
  final bool canListen;
  final ValueListenable<double> level;
  final bool busy;
  final List<String> suggestions;
  final VoidCallback onSend;
  final ValueChanged<String> onSuggestion;
  final VoidCallback onMic;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    return Container(
      decoration: BoxDecoration(
        color: c.surfaceGround,
        border: Border(top: BorderSide(color: c.lineHairline)),
      ),
      padding: EdgeInsets.fromLTRB(l.screenMargin, 8, l.screenMargin, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (suggestions.isNotEmpty)
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: suggestions.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => NomadButton.secondary(
                  label: suggestions[i],
                  compact: true,
                  onPressed: busy ? null : () => onSuggestion(suggestions[i]),
                ),
              ),
            ),
          if (listening)
            // The hairline level meter (Composure "listening").
            ValueListenableBuilder<double>(
              valueListenable: level,
              builder: (context, v, _) => Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: 0.08 + 0.92 * v.clamp(0.0, 1.0),
                    child: Container(height: 2, color: c.accentMeadow),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: NomadTextField(
                  label: listening ? 'Listening…' : 'Ask Iroh',
                  controller: controller,
                  hint: 'Type or tap Talk',
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                ),
              ),
              const SizedBox(width: 8),
              if (canListen) ...[
                NomadButton.secondary(
                  label: listening ? 'Stop' : 'Talk',
                  compact: true,
                  semanticLabel: listening ? 'Stop listening' : 'Talk to Iroh',
                  onPressed: onMic,
                ),
                const SizedBox(width: 6),
              ],
              NomadButton(label: 'Send', compact: true, onPressed: busy ? null : onSend),
            ],
          ),
        ],
      ),
    );
  }
}
