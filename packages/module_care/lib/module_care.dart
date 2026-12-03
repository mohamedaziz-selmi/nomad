/// Medical assistance module (Care): each person's medical card (blood type,
/// allergies, conditions, medicines), emergency contacts and care plans,
/// stored on this phone under their account, and fed to the SOS screen.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'src/care_carry.dart';
import 'src/care_emergency.dart';
import 'src/data/appointments.dart';
import 'src/data/care_store.dart';
import 'src/iroh/care_tools.dart';
import 'src/iroh/iroh_art.dart';
import 'src/iroh/iroh_moments.dart';
import 'src/iroh/iroh_music.dart';
import 'src/iroh/iroh_screen.dart';
import 'src/iroh/iroh_settings.dart';
import 'src/iroh/iroh_voice.dart';
import 'src/iroh/iroh_wake_word.dart';
import 'src/medical_lock.dart';
import 'src/reminders.dart';
import 'src/data/card_translation.dart';
import 'src/ui/card_language_sheet.dart';
import 'src/ui/care_home.dart';
import 'src/ui/lock_screen_card.dart';
import 'src/ui/prescription_sheet.dart';

export 'src/care_emergency.dart' show CareEmergencyInfo, PlanReader;
export 'src/data/care_models.dart';
export 'src/data/care_store.dart';
export 'src/data/care_cipher.dart' show CareCipher;
export 'src/data/appointments.dart';
export 'src/data/incidents.dart';
export 'src/iroh/iroh_brain.dart' show IrohProvider;
export 'src/iroh/iroh_device_voice.dart';
export 'src/iroh/iroh_gradium_voice.dart';
export 'src/iroh/iroh_heygen_voice.dart';
export 'src/iroh/iroh_music.dart';
export 'src/iroh/iroh_settings.dart';
export 'src/iroh/iroh_voice.dart';
export 'src/reminders.dart' show DeviceReminders, Reminders;

/// [session] says whose records to show (its `userId` keys every row);
/// [store] is opened once in main() with `CareStore.open(db.raw)`. [settings]
/// keeps Iroh's settings (default: the app's key-value store); [voice] gives
/// him ears and a voice ([DeviceVoice]); [hearsWakeWord] adds "Hey Iroh"
/// (off until the person turns it on in his settings); [music] plays quietly
/// in his tea room ([DeviceMusic], when `assets/music/` has a track);
/// [reminders] rings at the medicines' times ([DeviceReminders]);
/// [appointmentReminders] the day and the hour before a medical appointment.
NomadModule careModule({
  required ValueListenable<NomadSession?> session,
  required CareStore store,
  KeyValueStore? settings,
  IrohVoice? voice,
  bool hearsWakeWord = false,
  IrohMusic? music,
  Reminders? reminders,
  DatedReminders? appointmentReminders,
}) {
  final iroh = IrohSettings(settings ?? NomadDatabase.instance.keyValue);
  // The fingerprint before medical details, in Care and to Iroh (never on the SOS screen).
  final lock = MedicalLock(settings: iroh);
  if (reminders != null) ReminderKeeper(store: store, session: session, settings: iroh, reminders: reminders);
  if (appointmentReminders != null) AppointmentKeeper(store: store, session: session, reminders: appointmentReminders);

  // Where the phone is (its mobile network's country; no location, no
  // network request): picks the language of the card on the SOS screen.
  String? country;
  Future<void> readCountry() async {
    try {
      final c = await const MethodChannel('nomad/device').invokeMapMethod<String, Object?>('countries');
      // `--dart-define=NOMAD_COUNTRY=PT`: the same QA / demo switch as the shell's.
      const fake = String.fromEnvironment('NOMAD_COUNTRY');
      final network = fake.isNotEmpty ? fake : '${c?['network'] ?? ''}', sim = '${c?['sim'] ?? ''}';
      country = network.isNotEmpty ? network : (sim.isNotEmpty ? sim : null);
    } catch (_) {}
  }

  unawaited(readCountry());
  final wake = hearsWakeWord ? IrohWakeWord(enabled: iroh.wake) : null;

  /// Above the bar and the Kit (like a phone assistant): the quick panel over
  /// the current screen, or his tea room ([room]). The caller's ShellHost gives
  /// him the app's tools, where the person is, and the SOS teardown.
  void open(BuildContext context, {bool listen = false, bool room = false}) {
    final s = session.value;
    if (s == null) return;
    final host = ShellHost.maybeOf(context);
    unawaited(
      showIroh(
        context,
        builder: (_) => IrohScreen(
          store: store,
          settings: iroh,
          session: s,
          host: host,
          voice: voice,
          wake: wake,
          music: music,
          listen: listen,
          room: room,
          lock: lock,
        ),
      ),
    );
  }

  /// The medical card on the lock screen, for a paramedic.
  void lockScreen(BuildContext context) {
    final s = session.value;
    if (s == null) return;
    unawaited(
      showLockScreenSheet(
        context,
        store: store,
        settings: iroh,
        userId: s.userId,
        name: s.offline ? null : s.displayName,
      ),
    );
  }

  /// The card in another language, for a doctor abroad.
  void cardAbroad(BuildContext context) {
    final s = session.value;
    if (s == null) return;
    unawaited(showCardLanguageSheet(context, store: store, settings: iroh, userId: s.userId));
  }

  /// Photo of a prescription → medicines to check → Care.
  void readPrescription(BuildContext context) {
    final s = session.value;
    if (s == null) return;
    unawaited(showPrescriptionSheet(context, store: store, settings: iroh, userId: s.userId));
  }

  return NomadModule(
    id: 'care',
    navigation: NavDestination(
      label: (l) => l.languageCode == 'fr' ? 'Soins' : 'Care',
      shortLabel: (l) => l.languageCode == 'fr' ? 'Soins' : 'Care',
      icon: const NomadIcon(NomadGlyphs.care),
      routePath: '/care',
      rootBuilder: (_) => CareHome(
        store: store,
        session: session,
        onIroh: (c) => open(c, room: true),
        onReadPrescription: readPrescription,
        onCardAbroad: cardAbroad,
        onLockScreen: lockScreen,
        changes: iroh,
        lock: lock,
        // An empty line: stop talking (the page he was reading was left).
        speak: (line) {
          if (line.isEmpty) {
            unawaited(voice?.silence());
          } else if (iroh.voice) {
            unawaited(voice?.speak(line));
          }
        },
        lockScreenState: (userId) {
          final set = iroh.lockScreenFor(userId);
          if (set == null) return null;
          return set == lockScreenSignature(store.recordFor(userId), store.translationsFor(userId).firstOrNull);
        },
      ),
      order: 4,
    ),
    emergencyProvider: CareEmergencyInfo(store: store, session: session, country: () => country),
    eraseUserData: store.eraseUser,
    assistantTools: [
      ...careAssistantTools(
        store,
        // The breathing exercise, said aloud (unless he's muted).
        // An empty line: stop talking (the page he was reading was left).
        speak: (line) {
          if (line.isEmpty) {
            unawaited(voice?.silence());
          } else if (iroh.voice) {
            unawaited(voice?.speak(line));
          }
        },
        warm: (lines) {
          if (iroh.voice && voice is WarmableVoice) unawaited((voice as WarmableVoice).warm(lines));
        },
      ),
      AssistantTool(
        name: 'care_translate_card',
        description:
            "Prepares the person's medical card in another language (labels built in, their entries translated "
            'online once), so the SOS screen and the doctor card show it to a doctor or paramedic who does not '
            'read their language. Use before a trip abroad.',
        parameters: {
          'language': {
            'type': 'string',
            'description': 'One of: ${CardLanguage.all.where((l) => l.code != 'en').map((l) => l.english).join(', ')}.',
          },
        },
        required: const ['language'],
        confirm: (a) =>
            'Prepare your medical card in ${CardLanguage.named(a['language'] as String?)?.english ?? a['language']}? '
            'Your entries are sent once to be translated.',
        run: (args, c) async {
          final lang = CardLanguage.named(args['language'] as String?);
          if (lang == null || lang.code == 'en') {
            return AssistantResult.failed('Not a language the card can be prepared in: ${args['language']}.');
          }
          final translator = iroh.translatorFor(c.session.userId);
          if (translator == null) return const AssistantResult.failed('Preparing the card needs Iroh online.');
          try {
            final t = await prepareCard(store: store, translator: translator, userId: c.session.userId, lang: lang);
            return AssistantResult(
              'Prepared the medical card in ${lang.english} (${t.values.length} entries). The SOS screen shows it '
              'to a responder, and "show my card to a doctor" shows it too.',
            );
          } on TranslationError catch (e) {
            return AssistantResult.failed(e.message);
          }
        },
      ),
      AssistantTool(
        name: 'care_read_prescription',
        description: 'Opens the prescription reader: the person photographs a prescription or a medicine box, and the medicines on it are read and added to their medical card after they check them. Use when they want to add medicines from a prescription or a box.',
        run: (_, c) async {
          final ctx = c.buildContext;
          if (!ctx.mounted) return const AssistantResult.failed('The prescription reader cannot open from here.');
          readPrescription(ctx);
          return const AssistantResult('Opened the prescription reader.');
        },
      ),
    ],
    // Medicines, the doctor card and emergency contacts can be packed in the Kit.
    carryProvider: CareCarry(store, session: session),
    assistant: AssistantEntry(
      name: 'Uncle Iroh',
      avatar: IrohArt.smile.provider(cacheWidth: 160),
      open: open,
      wakeWord: wake,
      // A dot on his button for a moment he hasn't brought up yet.
      attention: (host) {
        final s = session.value;
        final m = s == null ? null : momentFor(host);
        return m != null && !iroh.seen('${s!.userId}:${m.id}');
      },
    ),
  );
}
