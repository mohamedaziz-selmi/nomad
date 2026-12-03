/// Groups module: travel groups, meeting points, polls, chat, guides and nearby places.
library;

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'src/group_alerts.dart';
import 'src/group_chat.dart';
import 'src/groups_experience.dart';
import 'src/repository.dart';

export 'src/models.dart';
export 'src/repository.dart';
export 'src/services.dart';
export 'src/qr_scanner.dart';
export 'src/group_alerts.dart';
export 'src/group_chat.dart' show GroupTranslator;
export 'src/group_links.dart';

/// [translate] turns chat messages into the phone's language (online); null hides it.
NomadModule groupsModule({
  ValueListenable<NomadSession?>? session,
  GroupTranslator? translate,
  GroupsRepository? repository,
  DatedReminders? reminders,
}) {
  // The app passes its own when groups sync, so sync can refresh the screens.
  final repo = repository ?? GroupsRepository(NomadDatabase.instance.raw);
  // Meeting reminders.
  if (session != null) GroupAlerts(repo, session, reminders: reminders).start();
  return NomadModule(
    id: 'groups',
    navigation: NavDestination(
      label: (l) => l.languageCode == 'fr' ? 'Groupes' : 'Groups',
      shortLabel: (l) => l.languageCode == 'fr' ? 'Groupes' : 'Groups',
      icon: const NomadIcon(NomadGlyphs.groups),
      routePath: '/groups',
      rootBuilder: (_) => GroupsExperience(repository: repo, session: session, translate: translate),
      order: 3,
    ),
    eraseUserData: repo.eraseUserData,
  );
}
