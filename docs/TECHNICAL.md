# NOMAD

Flutter monorepo for NOMAD, built from the frozen handoff in [`docs/handoff/`](handoff/NOMAD%20Handoff.md) (v1.0, Concept 4 — The Living Journey).
This covers **Phase 0 (foundation), Phase 1 (shell) and Phase 2 (Journey)**: design system, contracts, router, bottom bar, Kit tag, SOS key, Emergency screen, and the Journey home (hero art, derived journey state, the timeline with P2 motion). Module screens are placeholders that each owner replaces.

## Layout

```
nomad_app/                 app entry: registers modules, no UI of its own (+ Android native bridge)
packages/
  nomad_ui/                tokens (generated), ThemeExtensions, components, motion, fonts, icons
  nomad_core/              contracts + models: NomadModule, NavDestination, TimelineSource,
                           CarryProvider, EmergencyInfoProvider, ShellHost, registry
  nomad_shell/             router, NomadShell (bar, Kit tag, Kit sheet), Journey home,
                           SOS key, Emergency screen, device/location services
  module_bookings | module_events | module_groups | module_care | module_profile | module_feedback
tool/check_no_hex.dart     CI guard: no raw colours in module code
docs/handoff/              the frozen spec and tokens
```

Dependency rule (enforced by pubspecs): modules → `nomad_ui` + `nomad_core` only. `nomad_shell` never imports a module; it gets them from the registry. Only `nomad_app` imports everything.

It's a [pub workspace](https://dart.dev/tools/pub/workspaces): one `flutter pub get` at the root resolves every package.

## Install on a phone

APKs are in `Downloads\NOMAD APK\`, one per phone processor (a phone only needs its own; the all-in-one is 138 MB because of the on-device speech engine):

- `NOMAD.apk`: the real app for almost every phone since 2017 (64-bit ARM, `arm64-v8a`).
- `NOMAD-demo.apk`: the same with a clearly labelled mock Lisbon to Porto trip on the Journey (long-press the title to switch journey states). Care and accounts are always real.
- `NOMAD-old-32bit-phones.apk`: only for old 32-bit phones (`armeabi-v7a`), if `NOMAD.apk` refuses to install.

All have the same app id, so installing one replaces another. Android 7.0+. Allow "Install unknown apps" for your file manager. Rebuild with:

```bash
cd nomad_app && flutter build apk --release --split-per-abi
```

## Run

```bash
flutter pub get
```

```bash
cd nomad_app && flutter run --dart-define=NOMAD_DEMO=true
```

## Run in Android Studio

Open the repository root (the folder containing this README), not `nomad_app/android`.
The shared **NOMAD Android** Flutter run configuration targets
`nomad_app/lib/main.dart`; opening the root also lets Dart resolve the local pub-workspace
packages.

Install the Flutter and Dart plugins, then set the Flutter SDK path in Android Studio's
Flutter settings. In **SDK Manager**, install Android SDK Platform 36 and **Android SDK
Command-line Tools (latest)**. Accept the SDK licenses from Android Studio's terminal:

```powershell
flutter doctor --android-licenses
flutter doctor
```

Use an Android emulator or a USB-connected device as the run target. The app targets Java
and Kotlin 17; use Android Studio's embedded JDK (17 or newer) for Gradle. Leave
`nomad_app/android/local.properties` to Flutter: it contains machine-specific SDK paths
and is regenerated for each development environment.

## Travel CRUD prototype

The Bookings tab now has temporary create, view, edit and delete screens for transport
reservations, Airbnb stays, trip plans (including itinerary items), and travel packs.
Trip plans and reservations can be linked, and a trip estimate sums its active linked
bookings and unbooked itinerary costs. The Journey home shows a trip-plan summary and
links to Bookings. Transport reservations, Airbnb reservations, trip plans,
itinerary items, and travel packs are stored in the shared SQLite database and
remain available after the app restarts. The two published sample packs are
seeded once on first launch; deleting them does not restore them on later launches.
Booking, trip and pack cards include bundled demo destination photos and remain usable offline.
The bundled sample photos are from Unsplash and are used under the
[Unsplash License](https://unsplash.com/license): [air travel](https://images.unsplash.com/photo-1436491865332-7a61a109cc05),
[accommodation](https://images.unsplash.com/photo-1566073771259-6a8506099945),
[nature](https://images.unsplash.com/photo-1476514525535-07fb3b4ae5f1),
[Lisbon](https://images.unsplash.com/photo-1585208798174-6cedd86e019a), and
[Porto](https://images.unsplash.com/photo-1513735492246-483525079686).

## Feedback & Support prototype

Open the **Feedback & Support** bottom-navigation tab to rate an existing stay,
transport reservation, trip plan, or travel pack; submit and follow up on a
complaint; or, when authorized by the role seam, view quality statistics and
manage complaints and review moderation. Service pickers read the existing
`TravelDataStore` and retain each record's stable ID. The feature is a separate
`module_feedback` package. Reviews, complaints, public replies, internal notes,
and complaint history are stored in the shared SQLite database using
`feedback_reviews`, `feedback_complaints`, `feedback_messages`, and
`feedback_history` tables.

The booking/planning store and feedback module create their own tables and
indexes in the shared database. All these records persist on the device between
app launches. This is local-only storage; it does not sync to a server or
another device. In-memory stores remain available for isolated tests.

There is no staff role in the current placeholder account system. Quality
Management is therefore hidden and denied by default; connect a trusted
account-role or permission service to `FeedbackPermissionService` before
enabling staff access. Employee assignment stays unavailable until employee
accounts exist. No completion status is available for the prototype
reservations, so reviews are not artificially restricted by a fabricated
completion state.

Pack CRUD is shown as a **mock admin screen** because the handoff assigns pack catalogue
creation and maintenance to an Administrator. It is not a real security boundary and
must be role-protected before release. The PDF/QR, Stripe, search, flight-status and price
prediction actions, real transport/accommodation inventory, pack option associations,
and synchronization of trip itinerary items onto the Journey timeline remain follow-up work.

QA switches: `NOMAD_DEMO=true` (prototype mock data: a Lisbon → Porto journey and a stay address — off by default so release builds never show invented data; Care never shows mock medical data, since a stranger's allergies on your SOS screen would be dangerous), `NOMAD_SCENARIO=travelling|incomplete|preparing|completed|none|firstLaunch` (demo start state), `NOMAD_THEME=dark|light`, `NOMAD_LOCALE=fr`.

In demo builds, **long-press the Journey title** for demo controls: switch journey state, or simulate module changes (cancel dinner, move it earlier, add a stop) to see the P2 reorganisation.

Tests (per package):@
.
```bash
cd packages/nomad_shell && flutter test
```

Tokens: `packages/nomad_ui/tokens/nomad-tokens.json` is the source of truth. After an approved change:

```bash
cd packages/nomad_ui && dart run tool/gen_tokens.dart && dart format lib/src/tokens
```

## Accounts and Care (user module + Care module)

### How each record belongs to a person

1. **Accounts** live in `profile_users` (user module, `packages/module_profile`). Every account has a permanent `id` (`u_…`).
2. Signing in puts that id in the session (`NomadSession.userId`), along with the name, email and **role**.
3. **Every personal record stores that id**: Care's tables have a `user_id` column, Feedback's reviews and complaints have `user_id`, and the Journey plan and Kit are kept under `…@<userId>`. A module shows only the rows whose `user_id` matches the session, so two people on one phone never see each other's data.
4. **Deleting an account** announces its id (`AccountEvents.deletedAccounts`). The shell asks every module to erase it (`NomadModule.eraseUserData`). Care deletes its rows, and the shell drops that person's Journey plan and Kit.

"Continue offline" is a session with the fixed id `offline`, so offline data works the same way.

### User module (`module_profile`)

| Table | Holds |
|---|---|
| `profile_users` | email (unique, case-insensitive), name, phone, home city, role (`traveller` / `staff` / `admin`), turned off, **password hash**, **recovery-code hash**, failed tries, lock time, created / updated / last sign-in |
| `profile_account_events` | Per-account history: sign-ins, wrong passwords, locks, password and role changes, admin actions (with who did it) |

- **Passwords are never stored**, only salted PBKDF2-HMAC-SHA256 hashes (120 000 rounds, computed off the UI thread). The cost is stored per hash, so it can be raised later; older hashes are upgraded at the next sign-in.
- **Five wrong tries in a row lock the account for a minute.** An unknown email still runs a full hash, so timing doesn't reveal which emails have accounts.
- **Forgot password:** there's no email server, so sign-up shows a one-time **recovery code** (`K7QF-3MZP-X2LD`). Only its hash is stored. Using it resets the password and issues a new code. Case, spaces, dashes and look-alikes (O/0, I/L/1) don't matter when typing it.
- **Roles:** the first account on the phone is the **admin**. Admins manage everyone else in Me → People on this phone: search and filter, change roles, turn accounts off or on, set a temporary password, see activity, delete. The phone always keeps at least one active admin. Your own account is managed from Me, where your password is asked again.
- **Me:** profile (name, phone, home city), change password, new recovery code, sign out, delete account.
- **Staff and admins** get Feedback's quality management. `main.dart` passes `_StaffByRole` to `feedbackSupportModule(permissions:)`; the Feedback module itself is unchanged.

### Care module (`module_care`)

| Table | Holds |
|---|---|
| `care_medical_basics` | Blood type (checked by the database), a note for a responder |
| `care_health_items` | Allergies (with severity) and conditions |
| `care_incidents` + `care_incident_photos` | The health journal: what happened, when, symptoms, severity, treatment, status, where (coordinates and place); its photos as BLOBs, read when shown |
| `care_medications` | Name, dose, when, what for, active ingredient; the daily times, first and last day, "when needed", reminders on, the time zone kept abroad |
| `care_contacts` | Emergency contacts; exactly one is primary |
| `care_plans` + `care_plan_steps` | Care plans and their ordered steps, review date, which one the SOS screen offers |

- The Care tab opens on **"Ready for an emergency · N of 3"**: medical card, emergency contact and a reviewed plan, each with its next step.
- **The SOS screen reads Care synchronously** (everything is kept in memory as well as SQLite): the primary contact (Call / Text), the medical card ("Penicillin (severe) · Blood O+") and the chosen plan.
- **A plan reaches the SOS screen only after it's reviewed.** Editing a reviewed plan takes it off until it's reviewed again (handoff §3.4).
- Removing an allergy or condition shows **Undo** in its place for a few seconds.
- **Fill it in with Iroh** (Care → Medical card, the medical card screen, or "help me fill in my card" to Iroh): the card as a conversation, beside the forms (not instead of them). One question at a time, answered with a tap: blood type, allergies (common ones as chips, anything else typed) and how bad each gets, conditions, medicines and when they're taken (or read a prescription), an emergency contact (number checked), a note. Each answer is saved as it's given; a card already filled in is checked ("Your card says blood type O+. Is that right?") and only what's missing is asked. Offline: nothing is sent (`iroh_interview.dart`).

### Health journal and finding help (cahier §9, FR-25, FR-28, FR-29, FR-30)

- **Incident records** (Care → Health journal, Iroh's "home again" check-up, or "I fell on the stairs" to Iroh): the cahier's second Care entity, full CRUD. What happened, how you feel, how bad (mild / moderate / severe), when (date and time), where (the phone's position on request through the new `ShellHost.locate()`, and a place, pre-filled with the country), what was done, its status (ongoing / being treated / resolved), photos (camera or gallery, shrunk to 1600 px) and notes. On this phone only; deleting it deletes its photos; an account's deletion takes the journal with it. **Told to Iroh**: he asks what's missing, one short question at a time (when, how you feel, how bad, what was done, how it is now), then shows a summary to confirm ("Save to your health journal: Twisted ankle (moderate) · "swollen" · done: ice?") and writes it on Yes (`care_note_incident`). Offline, or to add photos, he opens the form filled in instead (`care_open_incident`). Nothing is saved behind the person's back.
- **A report for a doctor (PDF, cahier FR-31)**: on an entry, on the journal, in Care, or "make a report for my doctor" to Iroh. The medical card, then the entries with when, where, how it felt, what was done, warning signs and up to four photos each; written by the person and saying so ("not a medical record, not a diagnosis"). The app's own fonts are embedded (accents, other scripts); saved to Downloads and opened in the phone's PDF viewer (`pdf` package, pure Dart).
- **Warning signs, as it's written** (`assessIncident`, decision support, never a diagnosis): the usual first-aid red flags (trouble breathing, chest pain, fainting, stroke signs, heavy bleeding, swelling or tightness in the face or throat, seizure, a head injury with vomiting or confusion, thoughts of self-harm) and the person's own **severe allergies** named in what happened ("ate a cake with peanuts") → "This can be serious. Call 112 now, or open SOS", with an Open SOS button. Lesser signs (fever, vomiting, a sprain, a bite…) → see a pharmacist or doctor, with hospitals and pharmacies nearby. English and French; the card always says "It is not a diagnosis". Rule-based on purpose: the cahier allows rule-based emergency thresholds, and a trained model couldn't be validated here.
- **Nearest hospital and pharmacy** (SOS screen, Care → Find help nearby, and the warning card): the phone's maps app searching around where it is (`geo:0,0?q=hospital`); no API, no key, NOMAD sends nothing. Checked on the emulator: Google Maps opens on the search.
- **Iroh's online answers are labelled** "AI-generated · not medical advice" (his built-in offline words are not); he never diagnoses and sends anything serious to the SOS key.
- **"Is there a pharmacy open near me?"** (Iroh, online or offline): pharmacies, hospitals or doctors around the person from **OpenStreetMap** (the Overpass API: free, no key, no account), nearest first, as a card: "Farmácia Estácio · Open until 19:00 · 350 m", "Closed · opens 09:00", or "Hours unknown". Today's hours are read from OpenStreetMap's `opening_hours` (weekdays, lunch breaks, 24/7, past midnight; anything rarer reads as unknown rather than a guess). Tap a place to open it in maps. The position is rounded to about 100 m before it leaves the phone, and only when asked; three public Overpass servers are tried in turn (the main one is often busy: it answered 502 during testing, the mail.ru mirror answered with 39 pharmacies around Lisbon, 20 with hours); if none answers, the maps app opens on the search instead.
- **Emergency numbers, by country** (SOS screen, Iroh's arrival check-up, and "what's the emergency number here / in Spain?"): one number where there is one (112, 999, 911…); where services each have their own, all three: **Tunisia: ambulance 190, police 197, fire 198**, and Morocco, Algeria, Egypt, Japan, China, Brazil. Read from the phone's network country, offline. Never dialled by the app: the call button opens the dialer. (Like the rest of the table: a draft to check against official lists.)

### Medicines on time: times, days and reminders

- **Each medicine has its times and days** (Care → a medicine): the daily times as chips (tap to change, × to remove, "Add a time" opens a 24 h picker), from / until (ongoing by default), or "when needed" (no times). The times **fill themselves in** from what "When" says (`medicine_times.dart`): "3 times a day, for 5 days" → 08:00 · 14:00 · 20:00, until the 5th day; "every 8 hours", "at night", "morning and evening, for 2 weeks"… Nothing is guessed from what it doesn't say. A prescription read by the vision model and a medicine added through Iroh get their times the same way. Care's list shows "08:00 · 20:00 · until 7 Nov (reminds you)".
- **Remind me**: a notification at each time ("Time for Doliprane · 1000 mg, 1 tablet · 08:00") with **Taken** and **In 10 minutes**. Android keeps the plan (`MedicineReminders.kt`: one alarm per medicine and time, for its next occurrence only; set again when it rings, after a restart, a time change or an app update), so reminders ring with the app closed; on the minute (`USE_EXACT_ALARM`, granted at install on Android 13+; without it Android may let an alarm drift by an hour, so the fallback is a 10-minute window). Turning it on asks for the notification permission (Android 13+) at that moment, not at install. "Taken" is written down natively and logged as a dose (the same log as telling Iroh "I've taken it") the next time the app opens (`ReminderKeeper`). Only the signed-in person's medicines ring; signing out silences them. Checked on the emulator (Android 16): permission prompt, alarm set, notification at the minute.
- **Abroad**: reminders follow the phone's clock, which moves with the time zone. On arrival Iroh offers to **keep them on home time** instead ("Keep Tunis time": a pill every 12 h stays 12 h apart); the notification then says both ("08:00 at home (09:00 here)").

### Care abroad: prescriptions, the card in the local language, the check-up before a trip

- **Read a prescription** (Care → Medicines, or ask Iroh): photograph a prescription or a medicine box, or choose a picture (Android's camera app and photo picker through `nomad/photos`, `PhotoPicker.kt`: no permission; the photo is shrunk to 1600 px and turned upright). One request to the provider's vision model (Groq: `qwen/qwen3.8-27b`, JSON mode) reads each medicine as written, its **active ingredient** (international name: Doliprane → paracetamol), strength, dose, how often and for how long, in English whatever the prescription's language, plus the doctor and the date. Nothing is guessed: hard-to-read lines are flagged and left unticked; the person checks every line before it's added. The photo is sent once and never kept. Tested on a French prescription: 3 / 3 medicines right in 0.9 s, ~2,500 tokens (the free tier allows ~7,000 a minute, so a second reading may wait a few seconds; the reader waits and retries once).
- **Medicines know their ingredient** (new `ingredient` column, added to existing databases with `ALTER TABLE` once): brands differ between countries, ingredients don't.
- **Your card in another language** (Care → Medical card → In another language, or "get my card ready in Portuguese" to Iroh): 11 languages. Labels are built in (offline); the person's own entries are translated once online and kept (`care_card_translations`), so it works offline after. Medicine brands stay, with the ingredient's local name beside them ("Ventoline (salbutamol) · 2 inalações · quando necessário"). The **SOS screen** shows it to a responder first, in the language of the country the phone's network is in (else the one prepared last), with the person's own below; the doctor card has one language on each side (below).
- **Before you leave** (Iroh, within 48 h of a journey): a checklist from the person's own data, each line with a one-tap fix that ticks itself: pack your medicines (they go in the **Kit**: Care is the first module with a `CarryProvider`; a medicine's token shows its name, its reference the ingredient), an emergency contact whose number has a country code, the medical card filled in, the card ready in another language.

### For a responder: the lock screen, and handing the phone over

- **On your lock screen** (Care → Medical card → On your lock screen; also offered in Iroh's check-ups): the medical card drawn into a lock-screen wallpaper (blood type, allergies with severe ones first and in red, conditions, medicines with their ingredient, the emergency contact; in the prepared language too). Paramedics look at a locked phone's screen; this needs no unlocking and no app. Previewed exactly as set; only the lock screen changes (`nomad/wallpaper`, `LockScreenCard.kt`, `WallpaperManager.FLAG_LOCK`; `SET_WALLPAPER` is a normal permission). Placed low, above the unlock icon: the clock and notifications use the top and middle (checked on a real Android lock screen). Care shows when it's out of date (the card changed since) and offers to update it; "Take it off" restores the usual lock screen. Setting or removing it changes the phone's Material You colours (with a lock-screen-only wallpaper Android takes them from it), and Android relaunches every app's activity for that, at once or at the next screen-off. NOMAD keeps one Flutter engine for the app's life (`MainActivity.provideFlutterEngine`; destroyed only when the app is really closed), and the tea-room music and Iroh's voice live with the app, so a relaunch keeps the current screen, sheet and sound instead of restarting on Journey (checked on the emulator, both ways).
- **A QR code on the lock-screen card**: the whole card as plain text (every allergy, medicine, dose and when, the note, the contact: what the card has no room for). Any phone's camera reads it offline, with no app, and can translate it. Drawn by a `CustomPainter` from the `qr` package (pure Dart, version 3: `pdf` needs it); text is written as UTF-8, which phone cameras (Google Lens, iOS) read as such (decoded with OpenCV in a check). Labelled "Scan for the full card" in the card's language too.
- **The doctor card turns over**: English on the front, the local language on the back (when the card is prepared in one). Tap the card or the language button: it turns in 3D (560 ms, ease-in-out); with reduced motion the other side fades in instead.
- **Hand over** (SOS → Show to a responder, and the doctor card): Android's app pinning (`startLockTask`): after the system's "Got it", the phone stays on that card, nothing else can be opened, and leaving asks for the PIN when the phone has one. Closing the card unpins it. Checked on the emulator: `PINNED` after "Got it", `NONE` after Close.

### SOS that calls and texts by itself (Settings → SOS)

- **Call and Text reach the emergency contact without a second tap**: one tap on the SOS screen, a 5-second countdown in large type with **Cancel**, then the call is placed or the text is sent by the app itself (`SosDirect.kt`: `SmsManager`, `ACTION_CALL`). The screen says what happened: "Text sent to Sami at 14:20" once the network took it, or why not ("no signal") with **Open as a draft** instead. **Emergency numbers are never dialled by the app**: their buttons open the dialer, as before (Android doesn't let apps call them anyway).
- Off until turned on in **Settings → SOS**, which asks Android for permission to call and send texts there, calmly, never during an emergency. Without it, Call and Text open the dialer and a draft, as before.
- **The text is the person's own**: editable in Settings, with `{name}`, `{location}` (coordinates, accuracy and a map link; "last known, may be out of date" when it is) and `{time}` filled in. Default: "I need help. This is {name}. {location} Sent at {time} from NOMAD."
- Checked on the emulator: the permission prompts, the countdown, and the text received on the emulated number with the right name, location link and time.

### Iroh remembers, and suggests

- **Conversations are kept** on this phone (Iroh's settings → Privacy → "Remember our conversations", on by default; the clock at the top of his panel, or "Past conversations" in his tea room, lists them; each can be forgotten, or all). At the end of each, a short summary is made on the phone from what was said and done (no model call, nothing extra sent).
- **He uses them**: the last five summaries go with each new conversation; when the person refers to something older ("what did I tell you about my ankle?"), he searches the transcripts (`iroh_recall`) instead of re-sending them all, which keeps each request small (the free tier's limits) and doesn't resend every past health conversation.
- **He says his greeting aloud** when he opens (in his own voice when online, the phone's otherwise; not when opened by "Hello Nomad", where he listens straight away). Greetings repeat, so his voice cache answers most of them without a new Gradium request.
- **His voice, in three steps**: the voice made on HeyGen first (`HeygenVoice`: HeyGen Voice, audio only, `POST /v3/models/audio/tts`; the free model, then the paid one if the voice needs it), his Gradium voice if HeyGen can't, the phone's own voice last. Each sentence said once is kept on the phone and replayed free and offline. Keys at build time (`IROH_HEYGEN_KEY`, `IROH_GRADIUM_KEY` in `nomad_app/iroh_keys.json`).
- **The breathing exercise is spoken**: "Breathe in.", "Hold.", "And breathe out, slowly.", then "Well done."; the four lines are fetched ahead when the exercise opens, so each falls on the beat.
- **Suggestions after every reply**: two or three things to say next, as buttons. Online, the model adds them on a last line of the same reply (no extra request); offline, they follow what was just done (after a dose: "What else do I take?").

### Encryption and the fingerprint lock (cahier NFR-S3, §21, UC-08)

- **Encrypted at rest** (AES-256-GCM, `cryptography` package): names, free text, phone numbers, coordinates, translations, Iroh's conversations and incident photos. The key is made once and kept wrapped by a key that never leaves the **Android Keystore** (`MedicalLock.kt`). It needs no fingerprint on purpose: the SOS screen and the lock-screen card read the card at once, in an emergency. Codes the database checks (blood type, severity, status) and times stay readable. Records written before this were encrypted once, on the first start with the key (checked by reading the raw database in a test).
- **The fingerprint lock** (on by default; Care → Privacy): the phone's own prompt (fingerprint, face, or its PIN; Android's `BiometricPrompt`, no extra library) before Care shows medical details; open until the app has been in the background for two minutes. **Iroh asks once per conversation**, the first time it touches medical details (the card, medicines, the journal, a report…), then not again in that conversation; a new conversation asks again, and so does opening a past conversation about health (or his recalling one). Turning the lock off asks for the fingerprint first. **Never on the SOS screen or the lock-screen card.**
- **Iroh asks in place**: when a question needs medical details, the phone's prompt opens over his conversation; if it's dismissed, an **Unlock** card stays under his reply, and after unlocking there he answers the question at once (it isn't asked again).
- If Android's biometric prompt can't open on a phone (no fingerprint enrolled, a combination of methods that phone doesn't support…), the phone's own screen-lock check (PIN, pattern, or its fingerprint) opens instead; if that fails too, Care and Iroh say why instead of doing nothing.
- On a phone with no screen lock there's nothing to check the owner with: Care stays open and says so ("set a screen lock to use it").
- Decision: Iroh's travel check-ups (packing medicines, ingredients abroad) still name medicines before the fingerprint; they're the help itself, offered at the right moment. His greeting and suggestions don't.
- `local_auth` was approved but not kept: it needs the app's activity and theme changed (an AppCompat theme, an extra library) to avoid crashes on Android 7–8; the platform's own prompt does the same here without either.

### Medical appointments (Care only)

- **Care → Appointments** (`data/appointments.dart`, `ui/appointments.dart`, table `care_appointments`, encrypted like the card): what for, when, who with, where, what to bring. A notification the day before and an hour before (`AppointmentKeeper`, through the phone's dated reminders). Iroh saves and reads them (`care_add_appointment`, `care_appointments`). Medicines and medical appointments are no longer event types in Events.
- **Profile picture** (Me → tap the picture): take a photo, choose one, or remove it. Kept in SQLite on this phone (`profile_photos`), never sent to the server.

### Staying safe: check-in, first aid, and the medicine guard

- **Safety check-in** (Care → Staying safe, or "check on me in 2 hours" to Iroh): for when SOS can't be pressed at all. The person says when they'll be back (15 min to 8 h) and, optionally, where they're going. At that time the phone asks "Are you safe?" (a notification with **I'm safe** and **30 more minutes**); with no answer after 5 minutes (1 minute for a 15-minute timer), the emergency contact is texted who, since when, the note, and a map link to where the person was when they set it. Native (`SafetyCheckIn.kt`: exact alarms, a receiver, `SmsManager`), so it works with the app closed and after a restart; the position is the one read when the timer was set (Android doesn't give a closed app the location without the background-location permission, which NOMAD doesn't ask for). Needs an emergency contact; the text permission is asked when the first check-in is started.
- **First aid, until help arrives** (Care → Staying safe, the locked Care screen too, or "how do I do CPR" to Iroh): six guides (CPR, choking, heavy bleeding, burns, severe allergic reaction, unresponsive but breathing), one short step at a time in large type, read aloud in Iroh's voice, each with "Open SOS to call 112". **CPR has the beat**: 110 compressions a minute as a click, a vibration and a pulse on screen, counted 1 to 30. The allergic-reaction guide shows the card's own severe allergies and an adrenaline injector if one is listed. The steps follow the common ground of public guidance for adults (Red Cross, ERC, NHS); a reminder, not training, and never behind the fingerprint lock.
- **Medicine and allergy guard** (`medicine_guard.dart`): adding a medicine (the form as you type, each line of a scanned prescription, or through Iroh) checks it against the card: an allergy to the same substance or its family (Augmentin with a penicillin allergy; ibuprofen with an aspirin allergy), and the same ingredient twice under two brands (Doliprane and Efferalgan: paracetamol). About twenty common brands and three families are known; silence is not a clearance, and every warning says to ask a pharmacist.

### The vibration language

Each kind of moment has its own feel, so the hand learns what happened without looking (`NomadHaptics` in nomad_ui, `Haptics.kt` through `nomad/haptics`; amplitude waveforms, gentle; follows the phone's touch-feedback setting; Flutter's haptics off the phone):

| Moment | Feel |
|---|---|
| A dose logged, a medicine saved | soft double tap |
| Into the Kit | one low thud |
| A checklist line ticked | one crisp tick |
| The whole checklist | three rising ticks |
| Medicines added from a prescription | two rising taps |
| The doctor card turned over | a light click |
| The SOS screen opens | two strong pulses |

**Breathing you can feel**: in Iroh's breathing exercise the phone swells as you breathe in (4 s), is still while you hold, and fades as you breathe out (6 s), so it can be followed with the eyes closed. On phones whose motor can't vary its strength, ticks come closer as the breath fills and further apart as it empties.

### Iroh at the right moment

He opens with what matters now (`iroh_moments.dart`), and a dot on his button says he has something:
- **Before you leave** (within 48 h of a journey): pack your medicines into the Kit, a contact with a country code, the card filled in, in the local language, on the lock screen.
- **Arrived abroad** (the phone's network country differs from its SIM's, even with nothing planned in the app): the local emergency number, what a pharmacy is called there ("Farmácia"), your medicines by ingredient ("brands differ here"), medicine reminders on home time or local time, your card in the local language, on the lock screen.
- **Home again**: unpack the medicines from the Kit; a finished course ("for 7 days", started 10 days ago) is offered for removal; anything to note about the trip.
Each moment is brought up once (remembered per person); its lines tick themselves as they're done.

### Uncle Iroh, the assistant (an agent; the handoff's "Alfred", recast)

Ask him by **tapping his round portrait** (bottom-right on every screen), **long-pressing it** to talk straight away, or saying **"Hello Nomad"** (turn it on in his settings; "Hey Iroh" works too). Type or talk; he answers aloud.

**Two sizes, one conversation** (like a phone assistant):

- **The panel** (button, long press, "Hey Iroh") rises over the screen you're on, so you keep your place and see his changes happen behind him ("dark mode", a new stop). Tap outside, drag it down or press back to close.
- **His tea room**: drag the panel up or tap ⌃, or open him from Care's Iroh card. His portrait, his breath, and quiet music when the app has a track. Drag the portrait down for the panel again; "Back" closes.

**What he can do: only your own areas.** Each module registers the actions it allows (`NomadModule.assistantTools`); teammates' modules register none, so Iroh can't see or change Bookings, Events, Groups or Feedback.

| Area | Actions |
|---|---|
| Journey (shell) | list your stops (today / upcoming), add a stop ("dinner at Ramiro tomorrow at 8pm"), remove one |
| Kit (shell) | what's in it |
| Settings (shell) | dark / light / system, English / French, reduced motion; open Journey, Care, Me or Settings |
| Account (user module) | read and edit your name, phone, home city; sign out. Never passwords, recovery codes, roles or deleting |
| Care | read the medical card; blood type; add / remove allergies (with severity), conditions, medicines; "I took my Ventolin" (time noted); add an emergency contact; walk a care plan step by step; breathing; show the card to a doctor |

- **Anything that changes data asks first** (Yes / No card). Reading never does.
- **Two minds, same actions.** Online: a free AI model through an OpenAI-compatible API (`iroh_brain.dart`), with a free key built into the app (below). Offline (no internet, no key, or no consent): `iroh_offline.dart` understands everyday requests in English and some French. If the online brain fails (no network, limit reached, key refused) he says why and that turn is answered offline; the next message tries online again. A tool call the provider rejects (Groq's 400 `tool_use_failed`, e.g. an invented field) is sent back to the model once with the reason so it corrects itself; only if that fails too does he fall back, quoting the provider's reason. His instructions say plainly what is sent online and when, so he describes himself correctly if asked.
- **Providers:** **Groq** is the default (free tier, fast, and per its terms it doesn't train on API data). **Google Gemini** is the alternative (better at languages, but its free-tier terms say not to send sensitive or personal data, and people at Google may review it). Each person agrees once before anything leaves the phone; the consent card names the provider and says this.
- **Safety:** never diagnoses; anything serious ("I can't breathe", "chest pain"…) → "press the red SOS key", from both minds. Removed instantly when SOS opens (`ShellHost.onEmergency`), and never shown on the emergency screen.
- **Voice:** he listens with the phone's own speech recognition (`speech_to_text`; the microphone is asked for on the first "Talk"). He speaks in **his own voice**, cloned on Gradium (voice `2KsaLq2HUgTyw1kK`), when the app is built with `IROH_GRADIUM_KEY` (`iroh_keys.json`): `iroh_gradium_voice.dart` posts the reply to `https://api.gradium.ai/api/post/speech/tts` (WAV) and plays it natively (`nomad/voice`, `IrohVoicePlayer.kt`). Gradium streams its WAV with "unknown length" in the header; the app writes the real lengths in before playing (`fixWavSizes`). To save credits, every sentence he has said is kept on the phone (the last 80) and replayed for free, and a reply is cut at ~420 characters. Without the key, offline or out of credits, he says why once and uses the phone's voice, now in the reply's language (English or French, no longer the phone's default) with a man's voice when the phone has one.
- **"Hello Nomad"** (the wake phrase; "Hey Iroh" still works but the model hears the name "Iroh" poorly, see `assets/kws/MODEL-README.md`) (off until turned on in his settings, which is when Android asks for the microphone; never at launch, never a surprise dialog): recognised **on the phone** with sherpa-onnx keyword spotting, model `kws-zipformer-zh-en-3M-2025-12-20`, chunk-16 (~5.5 MB in `module_care/assets/kws/`; audio from `record`, Android's speech-recognition microphone). Keywords are ARPAbet phones: "Hey Iroh" (`HH EY1 AY1 R OW1`), a softer "Hey I-roh", "Hi Iroh", "Hey uncle Iroh", and "eye-doh" (a tapped R, which the model hears as a D: how the owner says it, found from his own recordings). The microphone is **levelled** before the model hears it (`MicLeveller`): quiet speech is what a phone at arm's length gives, and it was the first build's blind spot (12 / 45 → 43 / 45 found in tests; overall 61 % → 80 %, still no false wake-ups; see `assets/kws/MODEL-README.md`). **Iroh → Settings → Try "Hello Nomad"** shows a live microphone meter, says when it hears the phrase, shows whether it caught "Hey" and "Iroh" on their own (a second, test-only spotter), and can **save the last 8 s it heard** to Downloads (`nomad/files`, `DownloadsSaver.kt`; MediaStore, no permission) so a real voice can be replayed through the same model on a PC. Nothing is kept unless that button is tapped. Audio is only matched in memory, never stored or sent. It listens only with the app open and in front, someone signed in and no emergency, and pauses while Iroh is open (Android lets no ordinary app listen in the background).
- **His sayings (`iroh_wisdom.dart`):** he opens with a thought fitted to the moment: where you are (Care, Bookings, Me…), your journey (preparing, travelling, the last day, just home), the hour (late night, morning), your Care record (empty card, no contact) and what he just did (a dose noted, a breath, a stop added). "A word of wisdom", "I feel lost", "je suis fatigué" get one too, online or offline (`iroh_wisdom` tool). He never repeats one of his last twelve, a saying about the night only comes at night, and the online model gets the same moment in a sentence. They are lines written for NOMAD in his spirit, not quotes from the show: add more in `IrohWisdom.sayings`, each with the topics it fits. Switch: Iroh → Settings → "A thought when he opens".
- **Tea-room music (`iroh_music.dart`, `MainActivity.kt` → `TeaRoomMusic.kt`):** the app ships *Leaves from the Vine* (`module_care/assets/music/leaves_from_the_vine.mp3`, the instrumental loop); any one audio file there is used. It plays on a loop at 10 % of the media volume (4 % while he speaks), fades in over 1.6 s and out over 0.6 s, is silent while he listens (the microphone would hear it), pauses with the app in the background, stops at once for SOS, and never starts over music you're already playing. Android's MediaPlayer over a platform channel (`nomad/music`), no extra package. With no file, no music and no switch. Use a track you have the right to use; don't publish an APK with a commercial soundtrack inside.
- **Motion (Composure, §7):** idle breath ≤ 0.6 % scale; replies rise 6 dp after a 300 ms pause; tea steam while he thinks; a 1.5° lean and a hairline level meter while listening. Reduced motion: cuts.
- **Plain words:** the online model is told not to use markdown, and any `**bold**`, headings or bullets that slip through are stripped before the bubble and the voice.
- **Groq free limits (measured):** 1000 requests a day and 8000 tokens a minute. A busy conversation can hit the per-minute cap; Iroh then waits for the time Groq asks (up to 12 s) and retries once, else continues offline.
- **Your key, built in (how this project is set up):** put your free Groq key in `nomad_app/iroh_keys.json` (copy of `iroh_keys.example.json`; git-ignored, never commit it), then build with `flutter build apk --release --split-per-abi --target-platform android-arm64 --dart-define-from-file=iroh_keys.json`. Keys are never typed into the app: Iroh's settings only hold this person's consent (and the choice of provider when the app was built with keys for both); anything typed into older builds is erased on start. A key inside an APK can be extracted by anyone who has the file: fine for a demo on your own phones, so don't share the APK publicly. A public release would keep the key on a small server instead.

### Artwork: what's used where, and why not the rest

Format never mattered (WebP, PNG, JPG and AVIF all convert); every picture is exported to WebP at phone size. What decides is quality, style, mood and the handoff's rule that illustrated art belongs to the Journey (module screens stay content-first, §6/§10). Assistant art is the exception the handoff itself makes.

**Iroh (7 of 9, one per moment, in `module_care/assets/iroh/`)**

| Moment | Picture |
|---|---|
| Care tab entry card | Iroh in the tea fields |
| Talking, dark theme | Flat Iroh with a lantern on deep green |
| Talking, light theme | Flat Iroh on warm yellow (same style as the lantern one) |
| Breathing | Meditating over a cup |
| Medicines | Holding a steaming cup |
| Goodbye | Tea and cake (shown whole, on its own mint background) |
| Large text (big art hidden) | His smiling face, as a small avatar |

Left out: the silhouette under the red tree (his grief scene, the wrong mood for a medical helper) and the close-up holding a mooncake (an awkward crop of a still).

**Care and Me slideshows (`NomadHeroSlides`)**: both open on a slideshow like Journey's hero: swipe it, or it moves on every 7 s (never with reduced motion, a finger down, or the tab hidden), then the page below. Care: Iroh meditating, Appa resting, tea and cake, the tea fields, the mooncake, Aang & Katara (dark: the lantern and Appa under the moon first). Me: the Aang scroll, the pixel gang, Aang & Katara, Appa across the sun (dark: the iceberg first). The Iroh mooncake close-up and the Aang scroll, left out before, are in now (cropped to fit). Hidden with very large text or on short screens, like Journey's.

**Aang folder (9 of 19 in the app)**: the 8 Journey and welcome pictures, plus the pixel-art gang as the "Only you so far" card in Me → People on this phone (the handoff's "companions empty state, profile module"). Not used:
- Low resolution: 6 pictures are 334–466 px wide, about 3× too small for a phone hero (blurry).
- Text baked into the image: the scroll.
- Another series: Aang with Korra.
- Landscape-only: the wide sunset, which the handoff reserved for tablet / landscape onboarding (NOMAD is phone, portrait).
- The glider AVIF: excluded in the handoff, and the file doesn't open as a valid image.

**Credits:** the Iroh pictures include fan art; at least one is signed ("Faby INU", tea and cake), and signatures are kept, never cropped out. Like the rest of the Avatar art, it's fine for a course prototype and needs the artists' permission (and Nickelodeon/Paramount licensing) before any public release.

### Contract changes (additive; teammates' code compiles unchanged)

- `NomadSession.role` (`UserRole.traveller / staff / admin`, default traveller), plus `isStaff` / `isAdmin`.
- `AuthGateway`: `signUp` returns the recovery code and does **not** sign in; `resetPassword(email, recoveryCode, newPassword)` replaces `sendPasswordReset`. New errors: `tooManyAttempts`, `accountDisabled`.
- `AccountEvents.deletedAccounts` and `NomadModule.eraseUserData(userId)`: **if your module stores anything per person, add `eraseUserData`** so a deleted account takes its data with it.
- New shared components in `nomad_ui`: `NomadPasswordField`, `NomadSecretCode`, `NomadSection`, `NomadLinkRow`, `NomadPill`, `NomadNotice`, `NomadChoiceRow`, `NomadHeroSlides` / `NomadSlide`.
- `NomadTextField` is now a `TextFormField` underneath: new optional `validator`, `onSaved`, `autovalidateMode` (works inside a `Form`); `error` still works as before (it's `forceErrorText`). Glyphs `up`, `sound`, `soundOff`.
- `nomad_app` turns off Android backup (`allowBackup="false"`, `data_extraction_rules.xml`): accounts and medical cards are never copied to Google Drive or to a new phone, as the app promises.
- `MedicalCard.translation` (`MedicalCardTranslation`): the card in another language, for the SOS and responder screens.
- `ShellHost.whereabouts` (network and SIM country, local emergency number), `AssistantEntry.attention` (the dot), `DeviceBridge.pinScreen`.
- `ShellHost.place` (the tab in front) and `ShellHost.journey` (the current `JourneySnapshot`), read by Iroh.

## For module owners

```dart
final NomadModule bookingsModule = NomadModule(
  id: 'bookings',
  navigation: NavDestination(
    label: (l) => l.languageCode == 'fr' ? 'Réservations' : 'Bookings',
    shortLabel: (l) => l.languageCode == 'fr' ? 'Réserv.' : 'Bookings', // ≤ 10 chars
    icon: const NomadIcon(NomadGlyphs.bookings),
    routePath: '/bookings',
    rootBuilder: (_) => const BookingsHome(),
    order: 1,
  ),
  emergencyProvider: const BookingsEmergencyInfo(), // synchronous, in-memory reads only
);
```

- Read tokens through `context.nomadColors / nomadType / nomadMotion / nomadSpace / nomadLayout`. Use `NomadText(spec: NomadTypeTokens.x)` for styles with a text-scale cap or upper-casing.
- Start screens with `NomadSliverAppBar` — it reserves the SOS corner and collapses to 56 dp.
- Push sub-screens with `Navigator.of(context).push(...)`: the bar, Kit tag and SOS stay, and each tab keeps its stack.
- Use `showNomadSheet` (never a raw bottom sheet) so the sheet stops below the SOS key.
- Dense list? Wrap it in `DockKit` to flatten the Kit tag into the bar.
- `EmergencyInfoProvider` methods must be synchronous field reads (< 50 ms). The shell times them and catches exceptions, but a slow provider still delays the emergency screen.

## Phase status

**Phase 0**
- [x] Monorepo (pub workspace), lints, CI workflow (analyze, tests, token drift, hex guard, debug APK)
- [x] Fonts bundled (see Typography below; the handoff's Bricolage / Geist were replaced in tokens v1.1.0); tokens as `ThemeExtension`s generated from the JSON; token-sheet golden (`test/goldens`)
- [x] `nomad_core` contracts — **need all six sign-offs** (see contract notes below)
- [ ] P1 token-flight spike on a mid-range device (not started)

**Phase 1**
- [x] go_router `StatefulShellRoute` with 5 tabs + Me; `NomadNavBar` with the label rule and `shortLabel`
- [x] SOS key in the root overlay; emergency route with no transition; three location states; number from network/SIM country; dialer / messaging intents
- [x] Keyboard hides bar + Kit tag; sheet max height; form state (and focus) preserved under emergency
- [x] Acceptance: SOS in one tap from every tab, with the keyboard open, with a module sheet and with the Kit open; emergency in the first frame — covered by `packages/nomad_shell/test/shell_test.dart` and checked on an Android 16 emulator
- [ ] Airplane-mode run on a physical phone; first-frame timing (< 100 ms) measured on a mid-range device

**Phase 2**
- [x] JourneyState derived from local dates (`nomad_core` `deriveJourney`); HeroRegion per state × theme × size (260 / 168 / hidden at text ≥ 1.3 or height < 640); hero art exported to WebP (§10, 7 files, 507 KB total)
- [x] Timeline rows: past, Now, stop, focus, undated (tether), overlap (two strands + badge on both), cancelled (stitched, struck, translated 8 dp), reference only, day divider, end; TimelineSource aggregation (`TimelineHub`); Now anchored ~40 % down on first open; tapping the Journey tab scrolls to Now
- [x] P2 focus (card expands, dashed current flows Now → stop 4 × 0.8 s, then static) and reorganisation (collapse / expand 450 ms, 35 ms stagger, reordered rows glide, Now headline crossfades); reduced-motion path (cuts + 1 s tint)
- [x] Accept: every state at 360 and 430 dp, dark and light, 200 % text, no clipping — `packages/nomad_shell/test/journey_test.dart`; checked on the emulator
- [ ] Preparing "readiness tokens" and Completed "Undo" need the Kit (Phase 3) and the journey fold (later)
- [ ] Location chip on the hero (§6) — not built: no contract field says what it should show without implying a live location (see open questions)

**Phase 3 (+ shared screens)**
- [x] Local storage: one SQLite DB (`NomadDatabase`, `core_kv`), `CarryStore`, `AppSettings`; preloaded before the first frame
- [x] Kit: tag states (rest · flash "Added · …" · lean 30 min before a carried stop · open), bump on landing; sheet sections Needed next · Today · Tomorrow · Always packed; Show / Open ↗; long-press → Remove; "No longer available"
- [x] P1 Carry: Carry button on rows, token flight (120 + 420 + 120 ms, arc, −8°, 0.7×), landing haptic, queueing, navigate-away completes, reduced motion; reverse "↳ on your line" (Kit closes, row scrolls in, token flies back, 2.8 s tint). Modules call `ShellHost.carry(ref, from: context)` and use `CarryButton` / `InKitMark` from nomad_ui
- [x] Login (contract addition — the handoff has none): welcome (3 pages, CTA morphs into "Create an account"), sign in, create account, forgot password, continue offline. `AuthGateway` in nomad_core; `PlaceholderAuthGateway` is now only for shell tests; the app uses the user module's `LocalAccounts` (below). SOS works before sign-in
- [x] Settings sheet (theme, reduce motion, language, sign out), opened via `ShellHost.openSettings()` from Me. It re-themes live while open: `LiveNomadTheme` reads the app's theme mode through `NomadThemeModeScope`, because a modal bottom sheet keeps the theme it was opened with
- [x] **Your own stops** ("Plan a journey" / "Add a stop" / long-press a stop of yours to edit or delete): what, city, type, day (or no date yet), start/end time (24 h, overnight allowed), note. `PlanStore` in `nomad_shell/lib/src/plan/` is a `TimelineSource` like any module's, stored in the local DB (`core.plan.stops`), offline. Rows read `My plan · Visit` etc.; deep link `plan:<id>` opens the editor
- [x] Empty states (first launch, between journeys, journey complete): the art takes ~60 % of the screen with a long eased fade, and the title and buttons sit low, above the Kit tag
- [x] Resources: adaptive launcher icon + monochrome, Android 12+ splash, launch background per theme, web icons
- [x] Shared component: `NomadRangeCalendar` / `showNomadDateRangeSheet` (adapted from Best-Flutter-UI-Templates, MIT)
- [x] Later-phase motion: P3 lift-off on the hero, Now compass
- [ ] Missing Kit items ("Travel insurance · Add") need a contract for expected items
- [ ] Strings are English only (FR nav labels exist); ARB localisation not set up

**Accounts + Care (user module, Phase 6 Care)**
- [x] Real local accounts (`LocalAccounts` replaces `PlaceholderAuthGateway` in the app): hashed passwords, lockout, recovery codes, roles, admin screens, account history, delete account. 14 tests (`module_profile/test`)
- [x] Care: medical card, emergency contacts, medicines, care plans with review, readiness card, SOS screen fed from Care. 86 tests with Iroh (`module_care/test`); checked on the emulator end to end (account → Care → SOS screen)
- [x] Iroh documents incidents by asking, a PDF report for a doctor, pharmacies and hospitals nearby with today's hours (OpenStreetMap), emergency numbers per service (Tunisia 190 / 197 / 198), SOS that calls and texts by itself after a 5-second countdown, Iroh's memory and suggestions, encryption at rest and the fingerprint lock. Checked on the emulator: startup with the key and the one-time encryption, the lock, the SOS permissions, countdown and the text received
- [x] Health journal (incident records with photos, place and status), warning signs with escalation to SOS, the nearest hospital and pharmacy, Iroh's AI label. Checked on the emulator: warning card while typing, Google Maps on "Hospitals nearby", the saved entry in Care
- [x] Medicines on time (times, days, reminders with Taken), the card interview with Iroh, the lock-screen QR code, the doctor card that turns over, the vibration language and breathing you can feel. Reminders checked on the emulator (Android 16): permission prompt, exact alarm, notification at the minute, Taken clears it and sets tomorrow's
- [x] Journey plan and Kit are per person; a plan or Kit from before accounts goes to the first person who signs in
- [x] Uncle Iroh as an agent (replaces Alfred): button on every screen, "Hey Iroh" (on-device), a panel over any screen and a full tea room with optional music, sayings fitted to the moment, voice in and out, online brain (Groq / Gemini, free) with an offline fallback, actions limited to your own modules with confirmation; never in an emergency. Tests: `module_care/test/iroh_test.dart`, `nomad_shell/test/assistant_test.dart`
- [ ] Bookings data (`bookings_*` tables) has no `user_id` yet, so reservations are shared by everyone on the phone (bookings team)

## How the course maps to the code

Where each session's topic lives in the parts I own (shell, user module, Care), and what goes past it.

| Session | In the course | Here |
|---|---|---|
| 2 · Widgets | `Scaffold`, `Row` / `Column`, `Container`, `Image`, buttons, `Card` | A design system on top of them (`nomad_ui`): tokens generated from JSON, `NomadButton`, `NomadCard`, `NomadTextField`, light and dark themes that switch live |
| 3 · Lists, Stateless / Stateful | `ListView`, `ListView.builder`, `GridView`, `setState` | Slivers (`CustomScrollView`, `SliverList`), `ListView.separated` for Iroh's suggestions; state with `setState`, `ChangeNotifier` / `ValueNotifier` + `ListenableBuilder`, `InheritedWidget` (`ShellHostScope`) |
| 4 · Forms and navigation | `Form` + `GlobalKey<FormState>`, `TextFormField` validators, `GestureDetector` / `InkWell`, `Navigator.push` / named routes with arguments, `BottomNavigationBar`, `TabBar`, `Drawer` | Sign in / sign up / reset, edit profile, change password, Care contact and medicine: `Form` + `GlobalKey<FormState>` + `validator`, errors shown after the first try then re-checked as you type (`AutovalidateMode.onUserInteraction`). Navigation: `go_router` (`StatefulShellRoute`, a stack per tab, redirects on the session), plus `Navigator.push` with arguments for Care and Me pages, and a custom transparent `PageRouteBuilder` for Iroh's panel. Drag gestures (`GestureDetector` vertical drag) on his panel |
| 5 · Local storage | `SharedPreferences`, `sqflite` + `path`, Hive, `Future` / `FutureBuilder`, `async` / `await` | One `sqflite` database for the whole app (`NomadDatabase`), tables per module, foreign keys by `userId`, a key-value table instead of SharedPreferences (one store, transactional). `FutureBuilder` for an account's history (Me → People); password hashing (PBKDF2) in a background isolate (`Isolate.run`) |
| 6 · HTTP | `http` get / post, `dart:convert` `jsonEncode` / `jsonDecode`, `fromJson` / `toJson`, security, packaging | Iroh's online brain: `http.post` to an OpenAI-compatible API with tool calling, JSON in and out, `429` retry-after handling, fallback offline; keys from `--dart-define-from-file`, never in the code. Security: salted PBKDF2, lockout after 5 tries, roles, last admin protected, consent before data leaves the phone. Packaging: split APKs per processor |
| Beyond | — | Platform channels to Kotlin (`nomad/device`, `nomad/music`), on-device speech (`speech_to_text`, `flutter_tts`), on-device keyword spotting (sherpa-onnx), an agent loop with confirmation, tests on every package (`flutter test`, 180+) |

## Typography (changed from the handoff: team decision, tokens v1.1.0)

| Job | Typeface | Why |
|---|---|---|
| Titles, city names, small upper-case labels | **Barlow Condensed** 600/700 | Drawn from highway and rail signage, reads like a departures board; condensed so long city names fit |
| Everything read or tapped | **Atkinson Hyperlegible Next** (variable) | Made by the Braille Institute for low-vision readers; holds up on the medical and emergency screens |
| Booking references, times, coordinates | **Atkinson Hyperlegible Mono** (variable) | 0/O and 1/l/I never get confused |

All OFL, bundled offline, licences in `nomad_ui/assets/fonts/licenses` (shown on the app's licence page). None of them has arrow glyphs, so UI text avoids arrow characters.

## App icon

An **N drawn as a route**: it starts at a ring, climbs, crosses and ends on the saffron Now dot (accent.meadow line, accent.now dot, dark ground). Adaptive vector + monochrome layer, Android 12+ splash, PNG fallbacks. Source: `nomad_app/android/app/src/main/res/drawable/ic_launcher_foreground.xml`.

## Decisions made where the spec was silent

| Topic | Decision |
|---|---|
| Me has no `NavDestination` (§9.1) | Added `NomadModule.root` (`ModuleRoot`) so profile still provides `/me`. Me is a hidden 6th branch: bar visible, no tab marked active, back returns to the previous tab. |
| Android back | Kit closes first; from Me → previous tab; from another tab root → Journey; on Journey → leaves the app. Implemented with `PopScope` so Android 16 predictive back routes it to Flutter. |
| `dockKit()` | `DockKit` widget; docked Kit is a 64 dp leading slot in the bar (icon + count). The handoff says "merge flat into the bar" without a layout — **design should confirm**. |
| Location on Android | Platform LocationManager, not the Play Services fused provider: the fused path pops Google's "Location Accuracy" dialog over the emergency screen (found on the emulator). |
| Permission not given | Button reads **Allow location** (system prompt) when Android can still ask; **Open location settings** when blocked or when location is off. "No fix yet" has no button. |
| Last known while location is off | Shown as Last known (not Unavailable), with a "Location is off" note and a settings button. |
| Emergency number source | Network country first. SIM country only when there's no network, and the caption says it may differ abroad. A network country missing from the table stays unknown (never falls back to the SIM). |
| Text draft | "I need help." plus coordinates and a map link if known, labelled "last known … may be out of date" when stale. The user sends it. |
| Responder card | Black on white, large type; the screen stays awake while it's open. |
| Journey title / kicker | Added optional `TimelineEntry.place` (city, a plan not a location): the prototype's "Lisbon" and "Lisbon → Porto" can't come from the §9.1 fields. |
| Where a journey ends | Dated entries with no gap over 48 h belong to one journey. The handoff defines the state windows but not journey boundaries. |
| Entry with no end time | Lasts until the end of its day, not an instant: otherwise a 10:00 walking tour flips the journey to "Welcome back" at 10:00 (found on the emulator). Labels use `JourneySnapshot.lastDay`, so an all-day last stop still reads "ends Sun 11 Oct", not the next midnight. |
| Hand-made stops | The handoff has no way to plan without a module. The shell owns a small plan store (`moduleId: plan`) so the Journey works on its own; modules' data joins the same line. |
| Cancelled visible 24 h | Counted from the entry's start (the contract has no cancellation time). |
| Undated entries | Sources include them in every `entriesBetween` query; shown at the end of today. |
| Hero crops | Manifest "y ≈" kept except where it hid the subject at one size: preparing-light 55 → 66 %, preparing-dark 46 → 52 %, first-launch 0 → 40 % (at 0 % the iceberg is out of frame). |
| Status bar over the line | A ground-coloured band fades in once the hero has scrolled away (the art keeps its own scrim). |
| Demo data | In `nomad_shell/lib/src/demo/`, never in a module package. |

## Open questions (need a decision)

1. **Contrast (frozen tokens).** White on `call.bg` #FF3B30 is 3.55:1. That passes for "Call 112" at 24 sp bold, but fails AA for its 12.5 sp caption and the 16 sp "Open phone dialer". The white SOS label on dark `signal.sos` is 3.94:1 at 13 sp (light mode 5.20:1). Also §5 says action.primary ≥ 12:1, but dark measures 11.8:1 (still AAA), and says meadow on card is 5.0:1, but it measures 4.92:1. Tracked as skipped tests in `packages/nomad_ui/test/tokens_test.dart`.
2. **Emergency number table** (`nomad_shell/lib/src/services/emergency_numbers.dart`) is a conservative **unreviewed draft**: EU/EEA/CH 112, GB 999, US/CA 911, AU 000, NZ 111. Countries with split numbers (e.g. Tunisia 190/197/198) resolve to "Open phone dialer". It needs review against official sources, and a decision on per-service numbers.
3. **Glyph coverage.** The bundled Latin subsets lack arrows (→ ↳). Android falls back to Roboto for them. Bundle a symbols subset if the mismatch matters.
4. **Hero location chip (§6).** What should it say? The journey's planned city ("Lisbon") risks reading as a live location, which §1 forbids. Suggest dropping it or labelling it as the plan.
5. **Artwork.** The hero art (`nomad_ui/assets/art`) and Iroh (`module_care/assets/iroh`) are Avatar: The Last Airbender material (Nickelodeon/Paramount), partly fan art. That's fine for a course prototype. It needs licensing or replacing before any store release. Alfred (DC / actor likeness) was dropped for Iroh.
   From the extra pictures, only the Appa valley (`appa-valley.webp`) was added: first launch in light theme and the first welcome page. The rest were left out: under 470 px wide (blurry on a phone hero), pixel art (clashes with the painted set), Korra (another series), text baked into the image, or Alfred (kept for Care).

## Next

- On a physical phone: airplane-mode run, first-frame timing of the emergency screen, P1 token flight on a mid-range device
- Contract sign-offs from all six owners; a contract for expected Kit items ("Travel insurance · Add")
- ARB localisation (FR)
- Teammates' modules replace the placeholders in `module_events` and `module_groups`
