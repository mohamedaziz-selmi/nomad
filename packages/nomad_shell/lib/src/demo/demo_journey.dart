import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// Journey states the demo can show.
enum DemoScenario { travelling, incomplete, preparing, completed, none, firstLaunch }

/// Prototype mock data for the Journey (handoff §8 states), behind
/// `--dart-define=NOMAD_DEMO=true`. Lives in the shell so no module package
/// carries fake data. Times are relative to app start so Now always lands
/// mid-line. Long-press the Journey title to switch scenario or change data.
class DemoJourney extends ChangeNotifier implements TimelineSource, CarryProvider {
  DemoJourney({required DateTime Function() clock, DemoScenario? scenario})
    : _anchor = _round(clock()),
      _scenario = scenario ?? _fromEnv();

  static const moduleId = 'demo';

  static DemoScenario _fromEnv() {
    const name = String.fromEnvironment('NOMAD_SCENARIO', defaultValue: 'travelling');
    return DemoScenario.values.where((s) => s.name == name).firstOrNull ?? DemoScenario.travelling;
  }

  static DateTime _round(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 5);

  final DateTime _anchor;
  DemoScenario _scenario;
  bool dinnerCancelled = false;
  bool dinnerEarlier = false;
  bool extraStop = false;
  final _changes = StreamController<List<TimelineEntry>>.broadcast();

  DemoScenario get scenario => _scenario;

  void setScenario(DemoScenario s) {
    _scenario = s;
    dinnerCancelled = dinnerEarlier = extraStop = false;
    _emit();
  }

  void toggleDinnerCancelled() => _change(() => dinnerCancelled = !dinnerCancelled);
  void toggleDinnerEarlier() => _change(() => dinnerEarlier = !dinnerEarlier);
  void toggleExtraStop() => _change(() => extraStop = !extraStop);

  void _change(VoidCallback f) {
    f();
    _emit();
  }

  void _emit() {
    _changes.add(entries());
    notifyListeners();
  }

  @override
  Stream<List<TimelineEntry>> entriesBetween(DateTime from, DateTime to) => Stream.multi((c) {
    c.add(entries());
    final sub = _changes.stream.listen(c.add);
    c.onCancel = sub.cancel;
  });

  TimelineEntry _e(
    String id,
    String title,
    String domain,
    Duration from, {
    Duration? length,
    String? sub,
    String? place,
    String link = '/journey',
    bool carry = false,
    EntryAction? action,
    TimelineStatus status = TimelineStatus.confirmed,
    DateTime? at,
  }) {
    final start = at ?? _anchor.add(from);
    return TimelineEntry(
      id: '$moduleId:$id',
      moduleId: moduleId,
      title: title,
      subtitle: sub,
      domainLabel: domain,
      start: start,
      end: length == null ? null : start.add(length),
      status: status,
      place: place,
      deepLink: link,
      carryRef: carry ? CarryRef(moduleId, id) : null,
      primaryAction: action,
    );
  }

  TimelineEntry _undated(String id, String title, String domain, String link) =>
      TimelineEntry(id: '$moduleId:$id', moduleId: moduleId, title: title, domainLabel: domain, deepLink: link);

  List<TimelineEntry> entries() {
    const h = Duration(hours: 1);
    Duration m(int minutes) => Duration(minutes: minutes);
    final day = DateTime(_anchor.year, _anchor.month, _anchor.day);
    switch (_scenario) {
      case DemoScenario.firstLaunch:
        return const [];
      case DemoScenario.none:
        return [
          _e(
            'marrakech',
            'Flight to Marrakech',
            'BOOKINGS',
            const Duration(days: 20),
            length: h * 3,
            place: 'Marrakech',
            link: '/bookings',
          ),
        ];
      case DemoScenario.completed:
        return [
          _e('porto', 'Port cellar tasting', 'EVENTS', -h * 30, length: h, place: 'Porto', link: '/events'),
          _e(
            'home',
            'Train home to Lisbon airport',
            'BOOKINGS',
            -h * 6,
            length: h * 3,
            place: 'Lisbon',
            link: '/bookings',
          ),
        ];
      case DemoScenario.preparing:
        return [
          _e(
            'flight',
            'Flight TU 0712 to Lisbon',
            'BOOKINGS',
            h * 17,
            length: m(160),
            sub: 'Tunis TUN – Lisbon LIS · seat 14C',
            place: 'Lisbon',
            link: '/bookings',
            carry: true,
          ),
          _e(
            'checkin',
            'Check in · Casa do Alecrim',
            'BOOKINGS',
            h * 21,
            sub: 'R. do Alecrim 21',
            place: 'Lisbon',
            link: '/bookings',
          ),
          _e(
            'dinner1',
            'Dinner · Taberna da Rua das Flores',
            'BOOKINGS',
            h * 23,
            length: m(90),
            place: 'Lisbon',
            link: '/bookings',
          ),
          _e(
            'tour1',
            'Alfama walking tour',
            'EVENTS · GROUPS',
            h * 40,
            length: m(150),
            place: 'Lisbon',
            link: '/events',
          ),
        ];
      case DemoScenario.travelling:
      case DemoScenario.incomplete:
        final incomplete = _scenario == DemoScenario.incomplete;
        final dinnerFrom = dinnerEarlier ? m(60) : m(320);
        var train = DateTime(day.year, day.month, day.day + 1, 7, 40);
        if (train.difference(_anchor) < h * 12) train = train.add(const Duration(days: 1));
        return [
          _e('med', 'Morning medication · marked taken', 'CARE', -m(310), place: 'Lisbon', link: '/care'),
          _e(
            'lunch',
            'Lunch · Taberna da Rua das Flores',
            'BOOKINGS',
            -m(100),
            length: h,
            place: 'Lisbon',
            link: '/bookings',
          ),
          _e(
            'tour',
            'Alfama walking tour',
            'EVENTS · GROUPS',
            m(110),
            length: m(150),
            sub: 'Largo do Chafariz de Dentro · Inês + 8',
            place: 'Lisbon',
            link: '/events',
            carry: true,
            action: const EntryAction(label: 'Show ticket', route: '/events'),
          ),
          if (extraStop)
            _e(
              'graca',
              'Miradouro da Graça at sunset',
              'EVENTS',
              m(275),
              length: m(40),
              sub: 'Free · 20 min walk',
              place: 'Lisbon',
              link: '/events',
            ),
          _e(
            'dinner',
            'Dinner · Cervejaria Ramiro',
            'BOOKINGS',
            dinnerFrom,
            length: m(90),
            sub: 'Table for 2 · ref RM-2231',
            place: 'Lisbon',
            link: '/bookings',
            carry: true,
            status: dinnerCancelled ? TimelineStatus.cancelled : TimelineStatus.confirmed,
          ),
          if (incomplete) ...[
            _e(
              'fado',
              'Fado at Clube de Fado',
              'EVENTS',
              dinnerFrom + m(30),
              length: m(90),
              sub: '2 tickets',
              place: 'Lisbon',
              link: '/events',
            ),
            _e(
              'kayak',
              'Tagus kayak',
              'EVENTS',
              m(290),
              length: m(45),
              place: 'Lisbon',
              link: '/events',
              status: TimelineStatus.cancelled,
            ),
            _undated('sintra', 'Sintra day trip', 'BOOKINGS', '/bookings'),
          ],
          _e(
            'train',
            'Train to Porto',
            'BOOKINGS',
            Duration.zero,
            at: train,
            length: m(175),
            sub: 'Santa Apolónia · coach 4, seat 52',
            place: 'Porto',
            link: '/bookings',
            carry: true,
          ),
          _e(
            'cellar',
            'Port cellar tasting',
            'EVENTS',
            Duration.zero,
            at: train.add(h * 6),
            length: m(90),
            sub: 'Vila Nova de Gaia',
            place: 'Porto',
            link: '/events',
          ),
        ];
    }
  }

  // CarryProvider -----------------------------------------------------------

  static const _items = {
    'tour': ('Alfama ticket', 'EV-0716', CarrySection.today),
    'dinner': ('Dinner reservation', 'RM-2231', CarrySection.today),
    'train': ('Train to Porto', 'CP-5241', CarrySection.tomorrow),
    'flight': ('Flight TU 0712', 'TU0712', CarrySection.today),
    'hotel': ('Casa do Alecrim', 'NMD-48K2', CarrySection.today),
    'passport': ('Passport', 'TN •••• 4821', CarrySection.always),
    'medcard': ('Medical card', '2 allergies', CarrySection.always),
  };

  /// Pre-carried in demo builds, as in the prototype.
  static const seedCarried = [
    CarryRef(moduleId, 'tour'),
    CarryRef(moduleId, 'hotel'),
    CarryRef(moduleId, 'passport'),
    CarryRef(moduleId, 'medcard'),
  ];

  @override
  Future<CarryItem?> resolve(CarryRef ref) async {
    final item = _items[ref.localId];
    if (item == null) return null;
    final referenceOnly = ref.localId == 'tour' && _scenario == DemoScenario.incomplete;
    return CarryItem(
      ref: ref,
      title: item.$1,
      tokenLabel: item.$1,
      referenceCode: item.$2,
      section: item.$3,
      availability: referenceOnly ? CarryAvailability.referenceOnly : CarryAvailability.storedOnDevice,
    );
  }

  /// A real module opens its own ticket / booking screen here.
  @override
  void show(BuildContext context, CarryRef ref) {
    final item = _items[ref.localId];
    if (item == null) return;
    final m = NomadLayout.of(context).screenMargin;
    unawaited(
      showNomadSheet<void>(
        context: context,
        builder: (context) => Padding(
          padding: EdgeInsets.fromLTRB(m, 8, m, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              NomadText(
                'Demo item · shown by its module',
                spec: NomadTypeTokens.labelMicro,
                color: context.nomadColors.inkTertiary,
              ),
              const SizedBox(height: 8),
              NomadText(item.$1, spec: NomadTypeTokens.displayS),
              const SizedBox(height: 16),
              KitToken(label: item.$1, referenceCode: item.$2, variant: KitTokenVariant.journey),
              const SizedBox(height: 16),
              NomadButton.secondary(label: 'Close', onPressed: () => Navigator.of(context).pop()),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Stream<CarryItem?> watch(CarryRef ref) async* {
    yield await resolve(ref);
  }

  @override
  void dispose() {
    unawaited(_changes.close());
    super.dispose();
  }
}

/// QA sheet: long-press the Journey title in demo builds.
Future<void> showDemoControls(BuildContext context, DemoJourney demo) {
  return showNomadSheet<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: demo,
      builder: (context, _) {
        final c = context.nomadColors;
        final m = NomadLayout.of(context).screenMargin;
        Widget chip(String label, bool on, VoidCallback tap) => on
            ? NomadButton(label: label, compact: true, onPressed: tap)
            : NomadButton.secondary(label: label, compact: true, onPressed: tap);
        final live = demo.scenario == DemoScenario.travelling || demo.scenario == DemoScenario.incomplete;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(m, 8, m, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText('Demo controls · mock data', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
              const SizedBox(height: 10),
              const NomadText('Journey state', spec: NomadTypeTokens.titleM),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (s, label) in [
                    (DemoScenario.travelling, 'Travelling'),
                    (DemoScenario.incomplete, 'Incomplete data'),
                    (DemoScenario.preparing, 'Preparing'),
                    (DemoScenario.completed, 'Completed'),
                    (DemoScenario.none, 'Between journeys'),
                    (DemoScenario.firstLaunch, 'First launch'),
                  ])
                    chip(label, demo.scenario == s, () => demo.setScenario(s)),
                ],
              ),
              if (live) ...[
                const SizedBox(height: 16),
                const NomadText('Simulate a module change', spec: NomadTypeTokens.titleM),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    chip('Cancel dinner', demo.dinnerCancelled, demo.toggleDinnerCancelled),
                    chip('Move dinner earlier', demo.dinnerEarlier, demo.toggleDinnerEarlier),
                    chip('Add a stop', demo.extraStop, demo.toggleExtraStop),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    ),
  );
}
