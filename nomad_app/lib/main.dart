import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:module_bookings/module_bookings.dart';
import 'package:module_care/module_care.dart';
import 'package:module_events/module_events.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:module_groups/module_groups.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_shell/nomad_shell.dart';

import 'firebase_options.dart';
import 'payments/stripe_payment_gateway.dart';
import 'platform/document_scanner.dart';
import 'platform/mrz_scanner.dart';
import 'platform/qr_scanner.dart';
import 'platform/visa_scanner.dart';
import 'sync/nomad_sync_client.dart';
import 'sync/push_setup.dart';
import 'sync/sync_setup.dart';

/// The only place that imports every module (handoff §9).
///
/// QA switches (compile-time):
///   --dart-define=NOMAD_DEMO=true     prototype mock data (emergency contact, medical card…)
///   --dart-define=NOMAD_THEME=dark    force dark / light (default: follow the system)
///   --dart-define=NOMAD_LOCALE=fr     force a locale (long French nav labels)
///   --dart-define-from-file=stripe_keys.json   online payment (see stripe_keys.example.json)
///   --dart-define-from-file=sync_server.json   accounts, groups and events online (NOMAD_SYNC_URL)
///   --dart-define=NOMAD_COUNTRY=PT    the phone's network in another country (arriving abroad, the
///                                     local emergency number and card language) while the SIM stays home
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase (payments) starts alongside the local loads; SQLite stays the source of truth.
  final firebase = _initFirebase();
  // One local database, loaded before the first frame (the native splash covers it)
  // so settings, the session and the Kit are read synchronously.
  final db = await NomadDatabase.open();
  final travelData = await TravelDataStore.open(db.raw);
  // Accounts (user module): online on the NOMAD sync server when NOMAD_SYNC_URL is set,
  // with a copy on this phone so signing in works offline; phone-only without it.
  const syncUrl = String.fromEnvironment('NOMAD_SYNC_URL');
  final syncClient = syncUrl.isEmpty ? null : NomadSyncClient(Uri.parse(syncUrl.endsWith('/') ? syncUrl : '$syncUrl/'));
  final accounts = await LocalAccounts.open(db.raw, db.keyValue, remote: syncClient);
  // Groups and events: on this phone, kept in step with the server for online accounts.
  final groups = GroupsRepository(db.raw);
  final events = EventsRepository(db.raw);
  // Reviews and complaints (Feedback): on this phone, and in step with the server like groups and events.
  final feedback = SqliteFeedbackRepository(db.raw);
  final sync = NomadSync.start(
    client: syncClient,
    db: db,
    accounts: accounts,
    groups: groups,
    events: events,
    feedback: feedback,
  );
  // Chat alerts while the app is closed (Firebase Cloud Messaging): only a short line, never the message.
  if (sync != null) unawaited(NomadPush.start(sync, accounts, firebaseReady: firebase));
  // Medical details per account (Care), in memory too: the SOS screen reads them instantly.
  // Encrypted at rest with a key from the Android Keystore (no fingerprint needed: SOS reads it at once).
  final care = await CareStore.open(db.raw, cipher: await CareCipher.fromDevice());
  // Travelers, companions and the document wallet (Profile), encrypted with a key derived
  // from the same Keystore-wrapped data key. No key: the wallet stays off, never unencrypted.
  // Trips belong to the account that created them (older trips belong to no one), and
  // other accounts don't see them. Profile reads only the signed-in account's own trips.
  travelData.currentOwner = () => accounts.session.value?.userId;
  final travelers = await TravelersStore.open(
    db.raw,
    cipher: await ProfileCipher.fromDevice(),
    tripAccess: TravelDataTripAccess(travelData),
    // Expiry alerts 6, 3 and 1 month ahead, through Care's reminder service.
    reminders: const DeviceDatedReminders(),
  );
  // "Scan MRZ" in the document form: on-device OCR (ML Kit), reviewed before use.
  documentMrzScanner = scanMrzFromPhoto;
  // "Scan pages": Google's on-device document scanner (edges, crop, clean-up, several pages).
  documentPageScanner = scanDocumentPages;
  // "Scan vaccination QR" and "Scan visa" in the document form: read on the phone, reviewed before use.
  documentQrScanner = scanQrCode;
  documentVisaScanner = scanVisaFromPhoto;
  const theme = String.fromEnvironment('NOMAD_THEME');
  const locale = String.fromEnvironment('NOMAD_LOCALE');
  // Online payment for catalogue bookings (off unless stripe_keys.json is passed at build time).
  final payments = await StripePaymentGateway.fromEnvironment(firebaseReady: await firebase);
  runApp(
    NomadApp(
      modules: [
        bookingsModule(
          payments: payments,
          session: accounts.session,
          paymentAdmin: payments,
          assistant: payments,
          currencyConverter: payments,
          // Nomad Rewards: points, ranks and discounts at checkout.
          loyalty: payments,
          // Trips, transport and stays on the Journey line.
          travelData: travelData,
        ),
        // Reminders: an hour before each event, 30 minutes before a meeting point.
        eventsModule(session: accounts.session, repository: events, reminders: const DeviceDatedReminders()),
        groupsModule(
          session: accounts.session,
          repository: groups,
          reminders: const DeviceDatedReminders(),
          // Chat messages in the phone's language (the NOMAD server's translation service).
          translate: payments.serverReady
              ? (text, code) async => (await payments.translate([text], _feedbackLanguage(code))).texts.first
              : null,
        ),
        careModule(
          appointmentReminders: const DeviceDatedReminders(),
          session: accounts.session,
          store: care,
          // His own voice: HeyGen first, Gradium if it can't, the phone's last.
          voice: HeygenVoice(fallback: GradiumVoice(phone: DeviceVoice())),
          hearsWakeWord: true,
          music: DeviceMusic(),
          reminders: const DeviceReminders(),
        ),
        profileModule(accounts: accounts, travelers: travelers, sync: sync?.engine),
        feedbackSupportModule(
          session: accounts.session,
          repository: feedback,
          permissions: const _StaffByRole(),
          // AI review writing, complaint replies and quality insights (Groq, via the NOMAD server).
          assistant: payments.serverReady ? payments : null,
        ),
      ],
      storage: db.keyValue,
      travelData: travelData,
      auth: accounts,
      themeMode: switch (theme) {
        'dark' => ThemeMode.dark,
        'light' => ThemeMode.light,
        _ => null,
      },
      locale: locale.isEmpty ? null : Locale(locale),
    ),
  );
}

/// The translation language for a phone language code; English otherwise.
FeedbackLanguage _feedbackLanguage(String code) => switch (code) {
  'fr' => FeedbackLanguage.french,
  'ar' => FeedbackLanguage.arabic,
  'es' => FeedbackLanguage.spanish,
  'de' => FeedbackLanguage.german,
  'it' => FeedbackLanguage.italian,
  _ => FeedbackLanguage.english,
};

/// Firebase is configured for Android and web only (see firebase_options.dart).
/// It never blocks startup: the app, SOS included, works offline and without it.
/// Returns whether Firebase is ready.
Future<bool> _initFirebase() async {
  final supported = kIsWeb || defaultTargetPlatform == TargetPlatform.android;
  if (!supported) return false;
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    return true;
  } catch (error, stackTrace) {
    debugPrint('NOMAD Firebase init failed, continuing offline: $error\n$stackTrace');
    return false;
  }
}

/// Feedback's quality management (dashboard, complaints, review moderation)
/// opens to admins only (roles come from the user module, carried in the session).
class _StaffByRole implements FeedbackPermissionService {
  const _StaffByRole();

  @override
  bool canManageQuality(NomadSession? session) => session?.isAdmin ?? false;
}
