/// Events and activities module registration and navigation destination.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'src/budget.dart';
import 'src/events_experience.dart';
import 'src/events_timeline.dart';
import 'src/event_reminders.dart';
import 'src/repository.dart';

export 'src/models.dart';
export 'src/event_reminders.dart';
export 'src/repository.dart';
export 'src/conflicts.dart';
export 'src/scheduling.dart';
export 'src/discovery.dart';
export 'src/events_map.dart';
export 'src/budget.dart';
export 'src/budget_screens.dart';
export 'src/receipt_cipher.dart';

/// [repository]: the app passes its own when events sync, so sync can refresh screens.
/// [reminders]: phone notifications an hour before each event (null: none).
NomadModule eventsModule({
  ValueListenable<NomadSession?>? session,
  EventsRepository? repository,
  DatedReminders? reminders,
}) {
  final events = repository ?? EventsRepository(NomadDatabase.instance.raw);
  if (reminders != null && session != null) EventReminders(events, reminders, session).start();
  final budgets = BudgetRepository(NomadDatabase.instance.raw);
  // Receipt photos are encrypted with a key derived from the phone's Keystore key.
  unawaited(budgets.useDeviceKey());
  return NomadModule(
    id: 'events',
    navigation: NavDestination(
      label: (l) => l.languageCode == 'fr' ? 'Événements' : 'Events',
      shortLabel: (l) => l.languageCode == 'fr' ? 'Événements' : 'Events',
      icon: const NomadIcon(NomadGlyphs.events),
      routePath: '/events',
      rootBuilder: (_) => EventsExperience(
        repository: events,
        budgets: budgets,
        session: session ?? ValueNotifier<NomadSession?>(null),
      ),
      order: 2,
    ),
    // Planned events and activities appear on the Journey line.
    timelineSource: EventsTimeline(events, session: session),
    eraseUserData: (userId) async {
      await events.init();
      await budgets.init();
      await budgets.eraseUserData(userId);
      await events.eraseUserData(userId);
    },
  );
}
