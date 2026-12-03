import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../services/emergency_numbers.dart';
import '../services/location_reader.dart';
import '../services/shell_services.dart';
import 'emergency_style.dart';
import 'responder_card_screen.dart';

/// Emergency (Still) — handoff §3.3. Opens in the first frame, renders only
/// local data, never animates, works in airplane mode. Emergency numbers always
/// open the dialer. The emergency contact is called or texted by the screen
/// itself when the person turned that on in Settings (after a 5-second
/// countdown they can cancel); otherwise the dialer or a draft opens.
class EmergencyScreen extends StatefulWidget {
  const EmergencyScreen({super.key});

  @override
  State<EmergencyScreen> createState() => _EmergencyScreenState();
}

class _EmergencyScreenState extends State<EmergencyScreen> with WidgetsBindingObserver {
  late ShellScope _scope;
  bool _initialised = false;

  // Read once, synchronously, in the first frame.
  EmergencyContact? _contact;
  MedicalCard? _medical;
  EmergencyPlan? _plan;
  StayAddress? _stay;

  LocationAccess _access = LocationAccess.unknown;
  LocationFix? _fix;
  StreamSubscription<LocationFix>? _fixes;
  Timer? _tick;
  bool _copied = false;
  Timer? _copiedReset;

  /// "Calling Sami in 5": what's about to happen by itself, and its seconds left.
  ({bool call, int left})? _countdown;
  Timer? _counting;

  /// What happened: "Text sent to Sami at 14:20", or why not.
  ({String text, bool ok})? _outcome;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialised) return;
    _initialised = true;
    _scope = ShellScope.of(context);
    _scope.emergency.screenMounted();
    final info = _scope.registry.emergencyInfo;
    _contact = info.emergencyContact();
    _medical = info.medicalCard();
    final plan = info.emergencyPlan();
    _plan = plan?.reviewedAt == null ? null : plan;
    _stay = info.stayAddressFor(_scope.services.clock());
    WidgetsBinding.instance.addObserver(this);
    // Ages ("9 s ago") and the 2-minute Current → Last known boundary move with time.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    unawaited(_readLocation());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _copiedReset?.cancel();
    _counting?.cancel();
    unawaited(_fixes?.cancel());
    _scope.emergency.screenUnmounted();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from system settings: re-check access and start reading again.
    if (state == AppLifecycleState.resumed) unawaited(_readLocation());
  }

  Future<void> _readLocation() async {
    final reader = _scope.services.location;
    final access = await reader.access();
    if (!mounted) return;
    setState(() => _access = access);
    await _fixes?.cancel();
    _fixes = null;
    if (access == LocationAccess.granted || access == LocationAccess.serviceOff) {
      _offer(await reader.lastKnown());
    }
    if (access == LocationAccess.granted && mounted) {
      _fixes = reader.fixes().listen(_offer);
    }
  }

  void _offer(LocationFix? f) {
    if (f == null || !mounted) return;
    if (_fix == null || f.timestamp.isAfter(_fix!.timestamp)) setState(() => _fix = f);
  }

  void _close() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final now = _scope.services.clock();
    final number = EmergencyNumber.resolve(_scope.emergency.country);
    final location = EmergencyLocation.derive(access: _access, fix: _fix, now: now);
    final margin = NomadLayout.of(context).screenMargin;

    return Theme(
      data: NomadTheme.dark(),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: const Color(0x00000000),
          systemNavigationBarColor: Em.ground,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
        child: Material(
          color: Em.ground,
          child: SafeArea(
            child: ListView(
              padding: EdgeInsets.fromLTRB(margin, 8, margin, 26),
              children: [
                _header(),
                const SizedBox(height: 10),
                _callAction(number),
                const SizedBox(height: 10),
                _nearby(),
                const SizedBox(height: 10),
                _locationCard(location, now),
                if (_stay case final stay?) ...[const SizedBox(height: 10), _stayCard(stay)],
                if (_contact case final contact?) ...[const SizedBox(height: 10), _contactCard(contact, location)],
                if (_medical case final card? when !card.isEmpty) ...[const SizedBox(height: 10), _medicalCard(card)],
                if (_plan case final plan?) ...[const SizedBox(height: 10), _planCard(plan, now)],
                const SizedBox(height: 14),
                Text(
                  _scope.settings.sosAutomatic
                      ? 'Call and Text reach your contact by themselves after a 5-second countdown. '
                            'Emergency numbers always open your dialer.'
                      : 'This screen can open your dialer, messaging or maps app and show saved information. '
                            'It does not send alerts or share your location.',
                  style: Em.body(Em.muted, size: 12.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        Expanded(
          child: Semantics(header: true, child: Text('EMERGENCY · WORKS OFFLINE', style: Em.label(Em.call))),
        ),
        const SizedBox(width: 10),
        EmButton(label: 'Close', style: EmButtonStyle.outline, onPressed: _close),
      ],
    );
  }

  Widget _callAction(EmergencyNumber number) {
    final device = _scope.services.device;
    switch (number) {
      case KnownNumber(:final entry, :final source):
        final from = switch (source) {
          NumberSource.network => "from your phone's network",
          NumberSource.sim => "from your SIM card's country, not the network. If you're abroad it may differ",
        };
        return EmButton(
          label: 'Call ${entry.number}. Opens your dialer.',
          style: EmButtonStyle.call,
          minHeight: 72,
          expand: true,
          onPressed: () => device.openDialer(entry.number),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                child: Text('Call ${entry.number}', style: Em.callTitle),
              ),
              const SizedBox(height: 3),
              Text(
                'Local emergency number · ${entry.country} · $from. Opens your dialer.',
                style: Em.body(Em.callInk.withValues(alpha: 0.92), size: 12.5, weight: 500),
              ),
            ],
          ),
        );
      case SplitNumbers(:final services, :final source):
        Widget call(String service, String n, {bool first = false}) => EmButton(
          label: 'Call $service, $n. Opens your dialer.',
          style: first ? EmButtonStyle.call : EmButtonStyle.outline,
          minHeight: first ? 64 : 52,
          expand: true,
          onPressed: () => device.openDialer(n),
          child: first
              ? Text('Ambulance · $n', style: Em.callTitle.copyWith(fontSize: 26))
              : Center(child: _btnText('$service · $n', Em.ink)),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            call('Ambulance', services.ambulance, first: true),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: call('Police', services.police)),
                const SizedBox(width: 10),
                Expanded(child: call('Fire', services.fire)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Emergency numbers · ${services.country} · '
              '${source == NumberSource.network ? "from your phone's network" : "from your SIM card's country; abroad they may differ"}. '
              'Each opens your dialer.',
              style: Em.body(Em.muted, size: 12.5),
            ),
          ],
        );
      case UnknownNumber():
        return EmSection(
          fill: const Color(0xFF1A1A1A),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Emergency number not known here', style: Em.strong(Em.ink, size: 18)),
              const SizedBox(height: 6),
              Text(
                "NOMAD couldn't confirm this country's number, so it won't guess one. "
                "Your phone's dialer can still place emergency calls.",
                style: Em.body(Em.muted, size: 13),
              ),
              const SizedBox(height: 10),
              EmButton(
                label: 'Open phone dialer',
                style: EmButtonStyle.call,
                minHeight: 56,
                expand: true,
                onPressed: () => device.openDialer(null),
                child: Center(child: Text('Open phone dialer', style: Em.strong(Em.callInk, size: 16))),
              ),
            ],
          ),
        );
    }
  }

  /// The nearest hospital and pharmacy, in the maps app (it finds them from
  /// where the phone is; NOMAD sends nothing).
  Widget _nearby() {
    final device = _scope.services.device;
    Widget find(String what, String query) => Expanded(
      child: EmButton(
        label: '$what nearby. Opens your maps app.',
        style: EmButtonStyle.outline,
        minHeight: 52,
        expand: true,
        onPressed: () => device.openMap(query),
        child: Center(child: _btnText('$what nearby', Em.ink)),
      ),
    );
    return Row(children: [find('Hospitals', 'hospital'), const SizedBox(width: 10), find('Pharmacies', 'pharmacy')]);
  }

  Widget _locationCard(EmergencyLocation location, DateTime now) {
    final reader = _scope.services.location;
    final (label, labelColor, border) = switch (location) {
      CurrentLocation() => ("CURRENT LOCATION · FROM THIS PHONE'S GPS", Em.live, Em.live.withValues(alpha: 0.45)),
      LastKnownLocation() => ('LAST KNOWN LOCATION · NOT LIVE', Em.stale, Em.stale.withValues(alpha: 0.5)),
      LocationUnavailable() => ('LOCATION UNAVAILABLE', Em.muted, Em.line),
    };

    final children = <Widget>[];
    switch (location) {
      case CurrentLocation(:final fix, :final age):
        children.add(Text(_coords(fix), style: Em.mono(Em.ink)));
        if (fix.accuracyMeters case final acc?) {
          children.add(
            Text(
              'Accuracy reported by the device: ±${acc.round()} m · updated ${_ago(age)}',
              style: Em.body(Em.muted, size: 12.5),
            ),
          );
        }
      case LastKnownLocation(:final fix, :final age, :final access):
        children
          ..add(Text(_coords(fix), style: Em.mono(Em.muted)))
          ..add(
            Text(
              'Recorded ${_time(fix.timestamp)} · ${_ago(age)}. You may have moved since.',
              style: Em.body(Em.muted, size: 12.5),
            ),
          );
        if (access == LocationAccess.serviceOff) {
          children
            ..add(const SizedBox(height: 4))
            ..add(Text('Location is off on this phone.', style: Em.body(Em.muted, size: 12.5)))
            ..add(const SizedBox(height: 4))
            ..add(
              Align(
                alignment: Alignment.centerLeft,
                child: EmButton(label: 'Open location settings', onPressed: reader.openLocationSettings),
              ),
            );
        }
      case LocationUnavailable(:final reason):
        children.add(Text('—', style: Em.mono(Em.muted)));
        final (why, action, onAction) = switch (reason) {
          UnavailableReason.locationOff => (
            'Location is off. No coordinates are shown rather than guessed ones.',
            'Open location settings',
            reader.openLocationSettings,
          ),
          UnavailableReason.permissionNotGiven => (
            'Permission not given. No coordinates are shown rather than guessed ones.',
            'Allow location',
            () async {
              await reader.requestPermission();
              await _readLocation();
            },
          ),
          UnavailableReason.permissionBlocked => (
            'Permission not given. You can allow it in this app\'s settings.',
            'Open location settings',
            reader.openAppSettings,
          ),
          UnavailableReason.noFixYet => ('No fix yet. This updates as soon as the phone has one.', null, null),
        };
        children.add(Text(why, style: Em.body(Em.muted, size: 12.5)));
        if (action != null && onAction != null) {
          children
            ..add(const SizedBox(height: 6))
            ..add(
              Align(
                alignment: Alignment.centerLeft,
                child: EmButton(label: action, onPressed: () => onAction()),
              ),
            );
        }
    }

    final fix = switch (location) {
      CurrentLocation(:final fix) || LastKnownLocation(:final fix) => fix,
      LocationUnavailable() => null,
    };

    return EmSection(
      borderColor: border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (location is LastKnownLocation) ...[
                const NomadIcon(NomadGlyphs.clock, size: 14, color: Em.stale),
                const SizedBox(width: 6),
              ],
              Expanded(child: Text(label, style: Em.label(labelColor))),
              if (fix != null)
                EmButton(label: _copied ? 'Copied' : 'Copy', style: EmButtonStyle.subtle, onPressed: () => _copy(fix)),
            ],
          ),
          const SizedBox(height: 5),
          ...children,
        ],
      ),
    );
  }

  Future<void> _copy(LocationFix fix) async {
    await Clipboard.setData(ClipboardData(text: _coords(fix, plain: true)));
    _copiedReset?.cancel();
    setState(() => _copied = true);
    _copiedReset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Widget _stayCard(StayAddress stay) {
    return EmSection(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("WHERE YOU'RE STAYING · SAVED IN BOOKINGS · NOT YOUR LOCATION", style: Em.label(Em.muted)),
          const SizedBox(height: 4),
          Text('${stay.name}, ${stay.address}', style: Em.strong(Em.ink, size: 14.5)),
        ],
      ),
    );
  }

  /// Call or Text: by itself after five seconds (Settings), or the dialer / a draft.
  Future<void> _reach(EmergencyContact contact, EmergencyLocation location, {required bool call}) async {
    final device = _scope.services.device;
    if (!_scope.settings.sosAutomatic || !await device.sosAllowed()) {
      if (call) {
        await device.openDialer(contact.phone);
      } else {
        await device.openMessageDraft(contact.phone, _message(location));
      }
      return;
    }
    if (!mounted) return;
    _counting?.cancel();
    setState(() {
      _outcome = null;
      _countdown = (call: call, left: 5);
    });
    NomadHaptics.ticked();
    _counting = Timer.periodic(const Duration(seconds: 1), (t) {
      final c = _countdown;
      if (!mounted || c == null) return t.cancel();
      if (c.left > 1) {
        NomadHaptics.ticked();
        setState(() => _countdown = (call: c.call, left: c.left - 1));
        return;
      }
      t.cancel();
      setState(() => _countdown = null);
      unawaited(_act(contact, _locationNow(), call: c.call));
    });
  }

  EmergencyLocation _locationNow() =>
      EmergencyLocation.derive(access: _access, fix: _fix, now: _scope.services.clock());

  Future<void> _act(EmergencyContact contact, EmergencyLocation location, {required bool call}) async {
    final device = _scope.services.device;
    final at = _time(_scope.services.clock());
    if (call) {
      final ok = await device.callNow(contact.phone);
      if (!ok) await device.openDialer(contact.phone);
      if (mounted) setState(() => _outcome = (text: ok ? 'Calling ${contact.name}' : 'Opened the dialer', ok: ok));
      return;
    }
    final r = await device.sendText(contact.phone, _message(location));
    if (!mounted) return;
    NomadHaptics.done();
    setState(
      () => _outcome = r.ok
          ? (text: 'Text sent to ${contact.name} at $at', ok: true)
          : (text: "Couldn't send the text (${r.reason ?? 'unknown reason'})", ok: false),
    );
  }

  void _cancel() {
    _counting?.cancel();
    setState(() {
      _countdown = null;
      _outcome = (text: 'Cancelled', ok: true);
    });
  }

  Widget _contactCard(EmergencyContact contact, EmergencyLocation location) {
    final device = _scope.services.device;
    final countdown = _countdown;
    if (countdown != null) {
      final what = countdown.call ? 'Calling' : 'Texting';
      return EmSection(
        fill: Em.card,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$what ${contact.name} in', style: Em.body(Em.cardInk, size: 14, weight: 600)),
                    Text('${countdown.left}', style: Em.callTitle.copyWith(color: Em.cardInk, fontSize: 40)),
                  ],
                ),
              ),
            ),
            EmButton(
              label: 'Cancel ${what.toLowerCase()} ${contact.name}',
              // Dark on the white card: the one thing to find quickly.
              style: EmButtonStyle.dark,
              minHeight: 56,
              onPressed: _cancel,
              child: _btnText('Cancel', Em.card),
            ),
          ],
        ),
      );
    }
    final outcome = _outcome;
    return EmSection(
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 140),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('EMERGENCY CONTACT · SAVED IN CARE', style: Em.label(Em.muted)),
                const SizedBox(height: 3),
                Text(
                  '${contact.name} · ${contact.displayPhone ?? contact.phone}',
                  style: Em.strong(Em.ink, size: 14.5),
                ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmButton(
                label: _scope.settings.sosAutomatic
                    ? 'Call ${contact.name}. Calls by itself after 5 seconds; you can cancel.'
                    : 'Call ${contact.name}',
                onPressed: () => unawaited(_reach(contact, location, call: true)),
                child: _btnText('Call', Em.cardInk),
              ),
              const SizedBox(width: 8),
              EmButton(
                label: _scope.settings.sosAutomatic
                    ? 'Text ${contact.name}. Sends by itself after 5 seconds; you can cancel.'
                    : 'Text ${contact.name}. Opens your messaging app with a draft; you send it.',
                style: EmButtonStyle.outline,
                onPressed: () => unawaited(_reach(contact, location, call: false)),
                child: _btnText('Text', Em.ink),
              ),
            ],
          ),
          if (outcome != null)
            Semantics(
              liveRegion: true,
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(outcome.text, style: Em.body(outcome.ok ? Em.live : Em.call, size: 12.5, weight: 600)),
                  if (!outcome.ok) ...[
                    EmButton(
                      label: 'Open the text as a draft instead',
                      style: EmButtonStyle.subtle,
                      onPressed: () => device.openMessageDraft(contact.phone, _message(location)),
                      child: _btnText('Open as a draft', Em.ink),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _btnText(String t, Color c) => Text(t, style: Em.body(c, size: 14, weight: 600));

  Widget _medicalCard(MedicalCard card) {
    final strong = Em.body(Em.cardInk, size: 13.5, weight: 700);
    final normal = Em.body(Em.cardInk, size: 13.5);
    final parts = <InlineSpan>[];
    void add(String label, String value) {
      if (parts.isNotEmpty) parts.add(TextSpan(text: ' · ', style: normal));
      parts
        ..add(TextSpan(text: '$label ', style: normal))
        ..add(TextSpan(text: value, style: strong));
    }

    if (card.allergies.isNotEmpty) add('Allergies', card.allergies.join(', '));
    if (card.conditions.isNotEmpty) {
      add(card.conditions.length == 1 ? 'Condition' : 'Conditions', card.conditions.join(', '));
    }
    if (card.medications.isNotEmpty) add('Medication', card.medications.join(', '));
    if (card.bloodType case final b?) add('Blood', b);

    return EmSection(
      fill: Em.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text('Medical card', style: Em.strong(Em.cardInk, size: 16))),
              Text('FROM CARE', style: Em.label(const Color(0xFF555555))),
            ],
          ),
          const SizedBox(height: 6),
          if (parts.isNotEmpty) Text.rich(TextSpan(children: parts)),
          if (card.translation case final t?) ...[
            const SizedBox(height: 4),
            Text('Also in ${t.language}: shown first to a responder.', style: normal),
          ],
          const SizedBox(height: 8),
          EmButton(
            label: 'Show to a responder',
            style: EmButtonStyle.dark,
            expand: true,
            onPressed: () => Navigator.of(context).push(
              PageRouteBuilder<void>(
                transitionDuration: Duration.zero,
                reverseTransitionDuration: Duration.zero,
                pageBuilder: (_, _, _) => ResponderCardScreen(card: card),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _planCard(EmergencyPlan plan, DateTime now) {
    final days = now.difference(plan.reviewedAt!).inDays;
    final reviewed = switch (days) {
      <= 0 => 'reviewed today',
      1 => 'reviewed yesterday',
      _ => 'reviewed $days days ago',
    };
    final reader = plan.reader;
    return EmSection(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('EMERGENCY PLAN · SAVED IN CARE', style: Em.label(Em.muted)),
                const SizedBox(height: 3),
                Text(plan.title, style: Em.strong(Em.ink, size: 14.5)),
                Text(reviewed, style: Em.body(Em.muted, size: 12.5)),
              ],
            ),
          ),
          if (reader != null)
            EmButton(
              label: 'Open ${plan.title}',
              onPressed: () => Navigator.of(context).push(
                PageRouteBuilder<void>(
                  transitionDuration: Duration.zero,
                  reverseTransitionDuration: Duration.zero,
                  pageBuilder: (context, _, _) => reader(context),
                ),
              ),
              child: _btnText('Open', Em.cardInk),
            ),
        ],
      ),
    );
  }

  /// The person's SOS text (Settings), with {name}, {location} and {time} filled in.
  String _message(EmergencyLocation location) {
    final session = _scope.auth?.session.value;
    final name = session == null || session.offline ? 'a NOMAD user' : session.displayName;
    final where = _where(location);
    return _scope.settings.sosMessage
        .replaceAll('{name}', name)
        .replaceAll('{location}', where.isEmpty ? 'My location is not known.' : '$where.')
        .replaceAll('{time}', _time(_scope.services.clock()))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _where(EmergencyLocation location) {
    final buffer = StringBuffer();
    switch (location) {
      case CurrentLocation(:final fix):
        final acc = fix.accuracyMeters == null ? '' : ', about ±${fix.accuracyMeters!.round()} m';
        buffer.write('My location$acc: ${_coords(fix, plain: true)} ${_mapLink(fix)}');
      case LastKnownLocation(:final fix):
        buffer.write(
          'My last known location (recorded ${_time(fix.timestamp)}, may be out of date): '
          '${_coords(fix, plain: true)} ${_mapLink(fix)}',
        );
      case LocationUnavailable():
        break;
    }
    return buffer.toString();
  }
}

String _mapLink(LocationFix f) =>
    'https://maps.google.com/?q=${f.latitude.toStringAsFixed(5)},${f.longitude.toStringAsFixed(5)}';

/// 5 decimals (handoff §3.3). Display uses a true minus sign; copied text stays ASCII.
String _coords(LocationFix f, {bool plain = false}) {
  String n(double v) {
    final s = v.abs().toStringAsFixed(5);
    return v < 0 ? '${plain ? '-' : '−'}$s' : s;
  }

  return '${n(f.latitude)}, ${n(f.longitude)}';
}

String _time(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _ago(Duration d) {
  if (d.isNegative || d.inSeconds < 1) return 'just now';
  if (d.inSeconds < 60) return '${d.inSeconds} s ago';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) {
    final m = d.inMinutes % 60;
    return m == 0 ? '${d.inHours} h ago' : '${d.inHours} h $m min ago';
  }
  final days = d.inDays;
  return days == 1 ? '1 day ago' : '$days days ago';
}
