import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'ai/feedback_assistant.dart';
import 'feedback_home.dart';
import 'feedback_permissions.dart';
import 'feedback_repository.dart';
import 'speech/feedback_dictation.dart';
import 'speech/feedback_speech.dart';
import 'sqlite_feedback_repository.dart';

/// Creates the Feedback & Support navigation tab, repository and authorization seam.
///
/// [repository] defaults to SQLite in the app's shared NOMAD database.
/// [assistant]: AI review writing, complaint replies and quality insights.
/// [speaker]: reads feedback aloud; the phone's text-to-speech by default.
/// [dictation]: dictating into the forms; the phone's speech recognition by default.
NomadModule feedbackSupportModule({
  required ValueListenable<NomadSession?> session,
  FeedbackPermissionService permissions = const DenyFeedbackStaffAccess(),
  FeedbackRepository? repository,
  FeedbackAssistant? assistant,
  FeedbackSpeaker? speaker,
  FeedbackDictation? dictation,
}) {
  final voice = speaker ?? DeviceFeedbackSpeaker();
  final ears = dictation ?? DeviceFeedbackDictation();
  final data = repository ?? SqliteFeedbackRepository(NomadDatabase.instance.raw);
  return NomadModule(
    id: 'feedback',
    navigation: NavDestination(
      label: (locale) => locale.languageCode == 'fr' ? 'Avis & aide' : 'Feedback & Support',
      shortLabel: (locale) => locale.languageCode == 'fr' ? 'Avis' : 'Feedback',
      icon: const NomadIcon(NomadGlyphs.message),
      routePath: '/feedback',
      rootBuilder: (_) => FeedbackSupportHome(
        session: session,
        repository: data,
        permissions: permissions,
        assistant: assistant,
        speaker: voice,
        dictation: ears,
      ),
      order: 4,
    ),
  );
}
