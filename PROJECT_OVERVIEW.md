# NOMAD — Project Overview

Reference document for future work on the Nomad monorepo. Written 2026-11-08 from what was found while inspecting the source in the session that started the "Travelers, Budgeting, OpenFreeMap & Groups" task.

**How to read this document**
- **[Verified]**: seen directly in the source during that inspection.
- **[Reported]**: stated in the task brief or earlier reports, but not checked against the code.
- **[Unverified]**: not inspected. Check the code before relying on it.

> **Status (final verification pass, 2026-11-08 evening):**
> - **Environment**: Git for Windows 2.56 is installed and Flutter finds it. The project folder is still **not** a Git repository; none was created and nothing was pushed.
> - **Build**: `flutter build apk --debug` (run in `nomad_app`) succeeds. Output: `nomad_app\build\app\outputs\flutter-apk\app-debug.apk`, 330.1 MB.
> - **Tests**: all suites pass: 412 passed, 2 skipped, 0 failed (§10).
> - **Analyzer**: `flutter analyze` on the whole workspace gives 0 errors, 0 warnings, 69 infos.
> - **Emulator**: the new features and a regression pass of the existing modules were exercised on the Android emulator `Medium_Phone_API_37.0` (Android 17), with disposable test accounts. 7 real defects were found and fixed (§10). Not verified for production.
> - **Backups**: the source backup from before the changes is `nomad_backup_20261108`. The emulator's app data from before testing is in `nomad_emulator_data_backup_20261108`.

---

## 1. Monorepo architecture

**[Verified]** This is a Flutter pub workspace. The root `pubspec.yaml` (`nomad_workspace`, SDK `^3.13.0`) has no code of its own.

| Path | Role |
|---|---|
| `nomad_app/` | The only package that imports every module. `lib/main.dart` wires modules, the database, accounts, Care encryption, Stripe and Firebase. It also holds the Android project (Kotlin platform channels). |
| `packages/nomad_core` | Shared contracts (`NomadModule`, `AuthGateway`, `NomadSession`, `UserRole`, timeline, carry, emergency, assistant, payments, loyalty, microphone, shell host), the shared SQLite database, the key–value store, `TravelDataStore` (trip/booking data), journey and the module registry. |
| `packages/nomad_ui` | Design system: `NomadText`/`NomadTypeTokens`, `context.nomadColors`, `NomadLayout`, `NomadSliverAppBar`, `NomadCard`, `NomadButton`, `NomadPill`, `NomadNotice`, `NomadEmptyState`, `NomadErrorCard`, `NomadTextField`, `NomadChoiceRow`, `NomadSection`, `NomadLinkRow`, `showNomadSheet`/`showNomadDialog`, `NomadIcon`/`NomadGlyphs`, `NomadHeroSlides`, `NomadTravelPhoto`, `NomadSkeleton`, `DockKit`, haptics. |
| `packages/nomad_shell` | App shell: navigation, welcome/sign-in screens, Journey, Kit, Emergency/SOS, settings, device bridge. **[Unverified in detail]** |
| `packages/module_profile` | Accounts on this phone (`LocalAccounts`, the app's `AuthGateway`) and the Me screen (`/me`, no tab). |
| `packages/module_bookings` | Trips, transport and Airbnb-style reservations, travel packs, Stripe payments, currency conversion, loyalty, booking photos, a map (flutter_map). |
| `packages/module_events` | Events & Activities: Explore / Plans / Week. |
| `packages/module_groups` | Groups & Guides. |
| `packages/module_care` | Healthcare: medical card, Uncle Iroh assistant, reminders, prescriptions, lock-screen card. |
| `packages/module_feedback` | Feedback & Support: reviews, complaints, quality dashboard, AI writing help, speech features. |
| `nomad_server/` | Node/TypeScript backend (Cloudflare Worker, `wrangler`). **[Unverified in detail]** |
| `services/t5_translation/` | Self-hosted FastAPI T5 translation service (see §7). |
| `docs/` | `handoff/NOMAD Handoff.md` (the design contract, referenced as "handoff §…" in the code), `handoff/nomad-tokens.json`, `groups_translation_report.md`. |
| `tool/check_no_hex.dart` | Lint helper (presumably bans hard-coded hex colours). **[Unverified]** |

**Size at inspection [Verified]** (Dart lines): bookings 10.7k, care 15.0k, events 0.7k, feedback 9.2k, groups 2.8k, profile 2.3k, core 3.9k, shell 9.3k, ui 4.6k.

### Module rules [Verified, from comments in `nomad_core.dart`]
- A module depends only on `nomad_ui` and `nomad_core`. It never depends on another module or on `nomad_shell`.
- Each module registers one `NomadModule`: `id`, `navigation` (a tab) or `root` (no tab, e.g. profile → `/me`), `timelineSource`, `carryProvider`, `emergencyProvider`, `eraseUserData(userId)`, `assistantTools`, `assistant`.
- There is one SQLite database. Tables owned by core are prefixed `core_`. Every module creates its own tables, prefixed with its id (`bookings_…`, `care_…`, `profile_…`, `groups_…`, `events_…`).
- Ownership: Profile owns travelers and companions; Bookings owns trips and payments; Events owns activities and budgeting; Groups owns groups and guides; Care owns medical data; Core owns shared contracts and infrastructure.

### Startup (`nomad_app/lib/main.dart`) [Verified]
1. `NomadDatabase.open()` opens `nomad.db` (sqflite, schema version 1; `core_kv` is loaded into memory).
2. `TravelDataStore.open(db.raw)`.
3. `LocalAccounts.open(db.raw, db.keyValue)`.
4. `CareStore.open(db.raw, cipher: CareCipher.fromDevice())`.
5. `StripePaymentGateway.fromEnvironment(firebaseReady: …)`.
6. `NomadApp(modules: [bookings, events, groups, care, profile, feedback], …)`.

Firebase starts in parallel and never blocks startup. SQLite stays the source of truth.

Compile-time switches: `NOMAD_DEMO`, `NOMAD_THEME`, `NOMAD_LOCALE`, `NOMAD_COUNTRY`, and `--dart-define-from-file=stripe_keys.json`.

---

## 2. Module functionality

### Profile [Verified]
- **`LocalAccounts`**
  - Tables `profile_users` and `profile_account_events`.
  - Passwords and recovery codes are stored as PBKDF2 hashes.
  - After 5 failed attempts the account locks for 1 minute.
  - The first account on the phone becomes admin. An admin can change roles, disable accounts, set a temporary password and delete accounts. At least one active admin always remains.
  - Offline mode uses `userId = 'offline'`.
  - The session is persisted in `core_kv` (`core.auth.session`).
  - Deleting an account emits on `deletedAccounts`; the shell then calls each module's `eraseUserData`.
- **Me screen**: profile (name, phone, home city), password change, recovery code, sign out, delete account. Admins also get People and Person screens.
- **Assistant tools**: `profileAssistantTools`.
- **Travelers, companions, document wallet**: implemented on 2026-11-08 (see 4a; status in §4).

### Bookings [Verified in part]
- **Data**: `TravelDataStore` in `nomad_core`, which keeps an in-memory view of the SQLite tables:
  - `bookings_transport_reservations`
  - `bookings_airbnb_reservations`
  - `bookings_trip_plans`
  - `bookings_itinerary_items`
  - `bookings_travel_packs`
  - `bookings_store_meta`
- **Migrations**: additive only, through the `_addedColumns` map and `ALTER TABLE ADD COLUMN`.
- **Payments and currency**:
  - Trips and reservations carry a currency, payment status, payment reference and payment id.
  - Stripe runs through `StripePaymentGateway` in `nomad_app`. The same object also serves as payment admin, assistant, `currencyConverter` and loyalty ("Nomad Rewards").
- **Photos**: through `nomad/photos`.
- **Map**: `flutter_map` and `latlong2` are dependencies. **[Unverified]** whether this map is the OSM map the brief calls protected.
- **Trips have no owner [Verified]**: `bookings_trip_plans` has no owner or user column, so trips are device-wide.

### Events & Activities [Verified]
- **Data**: `EventsRepository` with tables `events_records` (title, type, times, location, lat/lon, category, status, `trip_plan_id`, `estimated_cost`, `actual_cost`, currency, notes, time zone, `provider_id`, `source`, `website`) and `event_memories`. Every query is scoped by `user_id`.
- **Explore**: Overpass (`overpass-api.de`) discovery, local category filter, and "Save to Plans" with a date, time and notes. A duplicate is prevented through `(user_id, provider_id)`.
- **Plans**: add, edit and delete events, plus activity memories (experience, notes, 1–5 rating).
- **Week**: grouped by ISO week; `detectConflicts` flags overlaps and short gaps.
- **Expense history**: the original per-activity cost totals remain. The full budgeting feature was added on 2026-11-08 (see 4a).
- **Map**: `EventsMapPage` uses flutter_map on `tile.openstreetmap.org` (OpenFreeMap blocked, §6), with markers, detail sheets and a map/list switch.
- **Erase**: `eraseUserData` is implemented.
- **Dead code**: `events_dashboard.dart` (it also has mojibake characters) and `events_home.dart` (placeholder). Neither is used.

### Groups & Guides [Verified]
- **Data**: `GroupsRepository` (a `ChangeNotifier`) with these tables:
  - `groups_groups`, `groups_members`
  - `groups_meeting_points`
  - `groups_polls`, `groups_poll_options`, `groups_poll_votes`
  - `groups_invitations`
  - `groups_saved_attractions`, `groups_shared_locations`
  - `groups_messages`
  - `groups_guide_requests`, `groups_guide_feedback`
  - `groups_saved_guides`, `groups_notifications`
  - `groups_guides`, `groups_guide_verification_history`
  - Timestamps are stored in microseconds.
- **Features in the repository**:
  - Groups: create, edit (manager), delete (owner), join/leave, private-group membership requests, roles.
  - Invitations: random 24-character tokens with expiry and revocation; QR code drawn with the `qr` package; scanner uses `mobile_scanner`.
  - Polls: create and vote. Meeting points.
  - Shared locations, with expiry.
  - Messages for members only.
  - Guide requests: create, cancel, process (guide or admin), propose an alternative and respond to it.
  - Guide feedback, available only after a completed request, with a moderation status.
  - Saved guides, account-scoped notifications.
  - Admin-only guide records with verification history.
  - `GuideRecommendationService`: offline TF-IDF plus weighted overlap, limited to verified, active guides with a data source.
- **UI**:
  - `GroupsExperience` has tabs My groups / Guides / Map. `GroupDetailPage` shows members, meeting points, polls, invite and join/leave. There is also `GuideDetailPage` with a request dialog, `GuideAdminPage` (status changes) and `GroupNotificationsPage`.
  - Map: `GroupsMapPage` on `tile.openstreetmap.org`, with Overpass "Nearby attractions" (3 fallback endpoints) and a geolocator position.
- **Translation**: `GroupTranslationService` is an HTTP client (Bearer token) **that no screen uses**.
- **Stray files**: `groups_experience.bak.txt`, `.draft2.txt` and `.draft3.txt`, and `test/groups_widget_smoke_test.draft.txt`. They are likely the user's drafts, so they were left alone.

### Care / Healthcare [Verified in part]
- **Data**: `CareStore`. Records are encrypted with **AES-256-GCM** (`CareCipher`, `cryptography` package, values prefixed `enc1:`). The key comes from `nomad/lock` → `dataKey`, handled by `MedicalLock.kt`: a random 32-byte key wrapped by an Android Keystore AES key (alias `nomad.care.wrap`) and stored in SharedPreferences `nomad_lock`. No biometric prompt is needed, so SOS can read the card at once.
- **Unlock**: the `unlock` method uses BiometricPrompt or the device credential.
- **Features**: Uncle Iroh assistant (Gradium voice or the phone's TTS, wake word, music), reminders, prescription reader (photos), lock-screen medical card, health report, doctor card, card translation.
- **Size**: the APK carries ONNX Runtime and sherpa-onnx native libraries, presumably for Care's voice features. **[Unverified]** which feature uses them.
- **Map [Reported]**: the brief says Healthcare and Uncle Iroh ("Uncle Iron") use OpenStreetMap maps that **must not be changed**. **[Unverified]** where that map code lives.

### Feedback & Support [Unverified beyond wiring]
Reviews, complaints and a quality dashboard (admin only, via `_StaffByRole`). AI writing runs through Groq on the NOMAD server and is only enabled when `payments.serverReady`. Also PDF quality reports, TTS and dictation. Uses `fl_chart`.

### Shell [Unverified in detail]
Navigation with a fixed tab order, Journey, Kit, Emergency/SOS (reachable before sign-in), settings, and `TravelDataScope`.

---

## 3. Data, database and migrations [Verified]

- There is one sqflite database, `nomad.db`, at schema `version: 1`. Modules do not use `onUpgrade`; they migrate themselves at startup with idempotent steps:
  - `CREATE TABLE IF NOT EXISTS`
  - a check of `PRAGMA table_info`, followed by `ALTER TABLE ADD COLUMN`
- **Rules for new tables**: use the module prefix, scope every row by `user_id`, use parameterized queries (`where … ?`), keep migrations additive, and implement `eraseUserData`.
- **Known schema gaps**:
  - No foreign keys are declared anywhere.
  - Groups' `deleteGroup` and `eraseUserData` leave orphaned poll options, votes and members.
  - `bookings_trip_plans` has no owner.

---

## 4a. Implemented on 2026-11-08 [code verified by analyzer and unit tests; not run on a device]

### Profile: travelers, companions, document wallet
New files in `packages/module_profile/lib/src/travelers/`:
- `profile_cipher.dart`
- `traveler_models.dart`
- `travelers_store.dart`
- `travelers_screens.dart`

**Tables** (all created idempotently and scoped by `owner_id`): `profile_travelers`, `profile_companions`, `profile_documents`, `profile_document_pages`, `profile_document_versions`, `profile_document_shares`, `profile_document_access`, `profile_trip_assignments`.

**Encryption**
- Personal fields are stored as one AES-256-GCM sealed JSON blob per row.
- The key is derived (HKDF-SHA256) from the `nomad/lock` Keystore-wrapped data key.
- Duplicate detection uses keyed HMAC lookups.
- Attachments are sealed files in `<databases>/profile_vault/<hashed owner>/`, decrypted only in memory.
- Without a key the wallet is off; nothing is ever stored in plain text.

**Features**
- Travelers: CRUD, one primary per account, guardian, minor detection, templates, completeness, preparation checklist, tags, QR traveler card with opt-in fields and no document numbers.
- Documents: CRUD, expiry countdown, valid / expiring soon / expired states, renewal status, filtering, duplicate detection, version history.
- Pages: up to 12 per document, protected preview behind a device unlock, number masked until tapped.
- Temporary sharing with another account on the phone: expiry and revocation, files only if chosen.
- Access history: no content is ever logged.
- Companions: CRUD, search, duplicate prevention, explicit medical-professional toggle, encrypted photo.

**Wiring**: `TravelersHome` is opened from Me → "Travel". `profileModule(eraseUserData:)` erases the account's rows, files and shares granted to it. `main.dart` opens the store with `ProfileCipher.fromDevice()`.

**Core contract** `TripAccess` / `OwnedTrip` (`nomad_core/lib/src/contracts/trip_access.dart`): **no implementation**. Assignment logic and validation exist and are tested with a fake, but they stay off in the app until Bookings records trip ownership.

**Not implemented**: OCR (no free local package is available), trip-specific document checklist and travel history (need trip ownership), emergency/Care integration (excluded by the brief).

**Android**: `PhotoPicker.kt` now deletes the temporary camera JPEG after reading it. **This Kotlin change has not been compiled** (build blocked).

### Events: budgeting
New files `module_events/lib/src/budget.dart` and `budget_screens.dart`, plus a "Budget" tab.

**Tables**: `events_budgets` and `events_expenses`, scoped by `user_id`.

**Features**
- Budgets with name, currency, total and optional dates.
- Estimated vs actual expenses with category, date, description, an optional activity link (only the account's own `events_records`), and an optional receipt photo (`<databases>/events_receipts/…`, not encrypted).
- Dashboard: total, estimated, actual, remaining, utilization bar, over-budget and 80% warnings, estimated vs actual bars, category breakdown, weekly totals, filterable history.

**Currency handling**: only expenses in the budget's currency are added up. Other currencies are listed separately and never converted, because there is no free FX source inside Events. The budget's currency locks once expenses exist. `eraseUserData` removes budgets, expenses and receipt files.

### Events: discovery fix
`discovery.dart` geocodes the place with Nominatim, then queries Overpass within 15 km. Errors are typed (`DiscoveryProblem`: offline, timeout, place not found, provider). The UI labels the feature "Requires internet".

### Maps (Events, Groups)
- Each module has its own config class (`EventsMapConfig`, `GroupsMapConfig`), with the OpenFreeMap style URL recorded.
- **Tiles still come from `tile.openstreetmap.org`.** OpenFreeMap serves vector tiles only, and rendering them needs a vector-tile package (e.g. `vector_map_tiles`) that can't be fetched without git or pub. **Blocked.**
- Fixed in both: no invented center or markers (only valid coordinates), tappable marker details, map/list switch, a "needs internet" notice, attribution.
- Groups only: the standalone map's sliver-in-Column crash, and "Use my location" now moves the map through a `MapController`.
- Care and Uncle Iroh maps were **not touched**.

### Groups & Guides: fixes
**Repository**
- Votes are checked against the poll's own options, poll expiry and closing.
- `closePoll`, `myVotes`, `pendingRequests`.
- `decideMembership` checks that a request exists and the group has room.
- Duplicate join requests are ignored.
- `updateGroup` keeps the stored owner and validates input.
- `deleteGroup` and `eraseUserData` cascade (poll options, votes, notifications, members of deleted groups).
- Meeting points need valid coordinates.
- Guide requests: only to verified, active guides; no duplicate open requests; `updateGuideRequest`; `completeGuideRequest` (reviews were impossible before); `allGuideRequests` for admins.
- `moderateGuideFeedback` requires an admin. `pendingGuideFeedback`, `verifiedGuides`.
- `createGuide` validates input and requires a data source.
- Notifications are generated for join requests, decisions and new polls.

**UI**
- Verified guides now load from the database (before, `localGuides()` always returned an empty list).
- Guide profile showing all fields ("Not provided" when empty) and published reviews.
- "My guide requests": edit, cancel, accept/decline a proposed time, write a review.
- Admin: create a guide (pending), change status with a reason, answer requests, mark completed, moderate reviews.
- Group form has public/private. "Join with code" is always available.
- Group detail:
  - Each section loads on its own; membership status is shown.
  - Managers approve or decline join requests, edit or delete the group, manage member roles, and list or revoke invitations.
  - Polls show counts, support multiple choice and can be closed.
  - The meeting-point form has no pre-filled coordinates.
  - Destructive actions ask for confirmation.
- Initials no longer crash on empty names.

**Translation**: `GroupTranslationService` now has a timeout and typed `TranslationUnavailable` reasons. **It is still not used by any screen** (there is no chat UI). Groups doesn't depend on it.

## 4b. 2026-11-08 (evening): reference comparison, fixes and UX [analyzer, 446 Flutter tests, 120 server tests, emulator]

- **Reference project `nomad issam/nomad`**: it has no `packages/` or `nomad_server/` folders. Its Dart sources were recovered from the source text embedded in its debug `kernel_blob.bin` (188 files). Bookings, reservations, Stripe gateway, payments, rewards/loyalty and AI files are **identical** to this project. The 11 files that differ are older versions. Its Kotlin files and pubspec are identical or older. Nothing newer was there to integrate; its server code was not in the copy.
- **Shared map tools (`nomad_ui/lib/src/maps/location_picker.dart`)**: `MapLocationPicker` (Nominatim search, tap to pin, my location), `PlaceSearch`, `NomadMapTiles`, `currentDevicePosition()`, `openInMapsApp()` (the `nomad/device` `maps` intent) and `showPlaceSheet()`. Used by Groups and Events. `nomad_ui` now depends on flutter_map, latlong2, http and geolocator, which were already in the APK.
- **Groups**: meeting points can be picked on the map or searched. They take an optional meeting time (the existing `at` column, no migration). Tapping one opens a sheet with a mini map and "Open in maps app". Nearby attractions get categories, distance and server fallback.
- **Events**: the add/edit dialog is replaced by `EventFormPage` with readable type and status labels, a required title, validated costs and currency, a location picked on the map, a trip link (`trip_plan_id`, an existing column) and an end time that keeps its length when the start moves. Planned events with a position show a "Show on map" button. This fixes a crash: the dialog's controllers were disposed while it was still closing.
- **Profile fixes found on the device**: dialog controllers were disposed too early (Type MRZ, backup password, trip checklist/requirement); the picked PDF's plaintext copy was left in `cache/file_picker`; the phone error didn't clear; Profile → Trips didn't refresh after a Bookings change (`TripAccess.changes`).
- **Payments, loyalty and AI on the device (2026-11-09)**: `stripe_keys.json` (identical in both projects) points the app at the deployed Worker (`nomad-payments…workers.dev`), whose `/health` reports payments, webhooks, emails, ai and feedbackAi as on. Build with `--dart-define-from-file=iroh_keys.json --dart-define-from-file=stripe_keys.json` only; a local URL override sends the app to a server with no secrets. Verified with Stripe test cards: pack payment, then the webhook marks it Paid and adds XP (840 + welcome 100 + first pack 50); a second pack (+1,120); a 10% points discount (−2,000 XP, paid $378 instead of $420, +756 XP, +150 three-booking bonus = 1,016 XP); closing the sheet charges nothing; card 4000…0002 is declined → Failed, points not spent, "Try again" works. Groq review writer works. Gemini features (pack finder, budget assistant) fall back to rules: the deployed Worker's Gemini call fails (key, quota or model on that account; its logs are not accessible from here). The deployed Worker lacks `/groups/guides` (it runs older server code than `nomad_server/`). Fix: Bookings pages now add the shell's bottom inset to their end padding, so the last button no longer sits under the Kit tag or the Uncle Iroh button.

- **Rewards check and fixes (2026-11-09, later)**: everything on the Rewards screens verified on the device against the deployed Worker: wallet card with "+45 XP on the way · added after your trip", rank figures (available / earned in total / on the way), available rewards, achievements, points history (Earned / Bonus / Redeemed with reference) and Membership benefits (Reached / Your rank / From N XP). Transport catalogue payment with a 5% discount verified (paid €90.25, −€4.75, −1,000 XP; its points stay on the way until the journey, credited by the cron). Fixed: (1) **crash when leaving the app with Back**: FlutterFragmentActivity gives a provideFlutterEngine() engine to a new-engine fragment that destroys it on detach, and MainActivity.onDestroy destroyed it again ("FlutterJNI is not attached"); the engine now lives in FlutterEngineCache with getCachedEngineId(), Dart starts in onStart, and a lifecycle listener drops it from the cache when destroyed; (2) the payment card showed the raw departure instant from the quote (`readableInstants`); (3) a saved catalogue booking showed the offer id instead of its route/property; (4) the history repeated the booking reference.

- **Groups: missing screens added (2026-11-09)**: group **chat** (bubbles, send, translate a member's message into the phone language through the server's /api/ai/translate, original kept), **location sharing** (share for 1 h / 8 h / until stopped, update, stop; others listed and on the map), **saved places** (save a nearby attraction from its sheet, shown on the map and in the offline list, remove). All three still live on this phone only, and the screens say so, until groups sync through the server. Nearby attractions: overpass-api.de now refuses apps and the mirror times out, so Wikipedia geosearch (real places with an article) runs alongside OpenStreetMap and is used after 25 s; a search took 28 s on the device instead of failing. Verified on the device: chat send, saved place save/reopen/remove, nearby results. Not verified on the device: sharing a position (the emulator asks to turn on Location Accuracy, a device setting left off) and translation (needs a message from another member).

- **Travel companions: offline fixes (2026-11-09)**: expiry alerts now also ring 2 weeks, 1 week and on the day a document expires (fixed dates, so planning again never repeats one), so a document within a month is still alerted; alerts follow the signed-in account (signing out clears them, signing in plans them; TravelersStore.followSession, wired in profileModule); removing a traveler or companion keeps their checklist items and requirements for no one in particular (old orphans fixed when the store opens; they used to block editing); Travelers vs Companions explained on the hub and the Companions screen. Checked and already fine: the restore summary counts records left as they were, and a phone without a secure key shows why nothing can be stored. Not done (needs hosting): sharing with real accounts, Care/Profile emergency contact link, picking a traveler as a booking passenger.

- **OCR and document scanning (2026-11-09)**: MRZ parser reads passports (TD3), ID cards (TD1 and TD2) and visas (MRV-A/B); fixes OCR misreads where the field type leaves no doubt (digits in dates and check digits, letters in country codes, K read for < in filler, « for <) and lists them in the confirm dialog; pads a names line whose filler OCR dropped. Document numbers are never corrected: a look-alike swap shifts the number check and the overall check by the same amount (same weights), so a wrong swap would pass both (it did in 2 of 6 tries). The reader rebuilds rows from ML Kit's pieces (it splits a line where it skips a run of <) and offers "Scan the page" (document scanner first). Pages: "Scan pages" uses Google's on-device document scanner (google_mlkit_document_scanner: edges, crop, filters, several pages, gallery import); its cache copies are deleted after the pages are stored encrypted. Verified on the emulator: the scanner (Play services downloaded its module on first use) added an encrypted page, cache left empty; the ICAO specimen MRZ read from a gallery image gave TD3, ERIKSSON ANNA MARIA, check digits matching. Not verified: a real passport photo through the camera.

## 4c. 2026-11-09: UI/UX review on the device [analyzer, package tests, emulator]

- **Journey now follows the bookings and events** (it said "Nothing planned yet" above four trips and a flight that day): no module registered a `TimelineSource`. Added `BookingsTimeline` (module_bookings: trip plans as all-day spans over their days, transport with times, stays from check-in to check-out day, dated itinerary items that aren't already a reservation; follows the store and the signed-in account; trips of other accounts stay hidden) and `EventsTimeline` (module_events: the account's events, `offline` without an account; reloads on `EventsRepository.changes` and on sign-in). `main.dart` passes `travelData` to `bookingsModule`. Shell: a multi-day all-day entry is labelled "16–19 Nov" instead of "All day", a trip in progress no longer makes Now say "Until 00:00", and between journeys the title names the next one ("Next journey · Sun 15 Nov / Paris in 6 days.", `JourneySnapshot.upcoming`). The Me chip shows the account's initial. `EventsRepository.init()` now runs once even when several screens call it.
- **Events**: dates read "Sun 8 Nov · 21:00–22:00" (were "2026-11-08 21:00"); Plans split into Coming up / Past with type icons, short place names and labelled actions; Week shows every day inline ("Mon 9 Nov", Today marked, "Nothing planned", "Back to this week") instead of seven collapsed tiles; Explore drops the "Nominatim and Overpass" jargon, offers the account's upcoming trip cities as one-tap searches, and shows each result on one line ("Museum · OpenStreetMap", + to save).
- **Place search** (`PlaceSearch`, used by Events and Groups): asks OpenStreetMap for English names and saves a short label (no postcode or country); the full address shows under each result.
- **Kit tag / Uncle Iroh overlap**: the last button of a page sat under them on Events, Feedback, Care and Me pages too (Bookings was fixed earlier): their end padding now adds the shell's bottom inset.
- **Feedback**: no back arrow on the tab itself (only when opened from another screen); one empty message instead of two.
- **Retry buttons** on the payment admin list and detail pages returned a Future from `setState` (debug assertion); fixed (the offer picker's was fixed in the other session).
- Tests: +8 Bookings timeline, +3 Events timeline, +1 Journey rule (`upcoming`), +1 timeline labels/Now; place-search test checks the language and the short label.

## 4. Status matrix (single source of truth)

Labels: **Implemented** = the source exists. **Unit tested** = relevant automated tests passed. **Runtime verified** = the workflow was exercised in the app on an emulator or device. **Blocked** = a documented issue prevents completion. **Not implemented** = it does not exist. "No" means not yet. This table is updated as verification proceeds; see §10 for results.

| Area | Implemented | Unit tested | Runtime verified | Notes |
|---|---|---|---|---|
| Profile: travelers | Yes | Yes (+ widget test) | **Yes**: create, template, tags, completeness, checklist, QR card defaults, persistence after restart, isolation | Not run on device: editing a guardian/minor, deleting a traveler (both unit tested) |
| Profile: document wallet | Yes | Yes | **Yes**: create, unlock gate, mask/reveal, expiry state, edit with version history, access log, encrypted page add/preview, ciphertext on disk, temporary share with pages seen by the other account | Not run on device: revoking a share, the no-key path (both unit tested) |
| Profile: companions | Yes | Yes | **Yes**: create, duplicate rejected, stored encrypted | Not run on device: photo, edit, delete (unit tested) |
| Profile: trip assignments | Logic only | Yes (with a fake trip source) | No | **Blocked**: Bookings trips have no owner, so the feature is off in the app |
| Profile: OCR | No | — | — | **Not implemented**: no free local option |
| Events: budgeting | Yes | Yes | **Yes**: budget, estimated and actual expenses, 80% and over-budget warnings, estimated vs actual, categories, weekly totals, USD kept separate, encrypted receipt attach, preview and delete, persistence, isolation | |
| Events: discovery | Yes | Yes (mock HTTP: fallback, offline, not found) | **Yes**: real Sintra search, category filter, save to Plans, duplicate prevented, map markers with real coordinates, detail preview, map/list switch, honest timeout message | Public Overpass servers are slow (37–44 s measured) |
| Events / Groups maps on OpenFreeMap | No | — | OSM tiles verified | **Blocked** (§6). The maps still use OSM raster tiles |
| Groups & Guides | Yes | Yes (+ widget tests) | **Yes**: renders for admin and traveller, private group, multiple-choice poll with counts and closing, invitation QR, join by code (camera denied), member view, notifications, isolation | Not run on device: guide catalogue with data, requests and reviews workflow, meeting points, map (repository unit tested) |
| T5 storage cleanup | Yes | Load test + endpoint checks | n/a | |
| Translation in the Groups UI | No | Client error typing tested | — | **Not implemented**: there is no chat screen |

The "previously supplied UML diagram" was never available in this workspace. The Profile design follows the written brief.

---

## 5. Defect history: found during inspection on 2026-11-08 and fixed the same day (see 4a), except the Events/Groups tile source (still OSM, §6)

### Events
- **Explore searches the whole planet.** `ActivityDiscoveryService.search` has no area limit when no latitude/longitude is given, which the Explore UI never supplies. It then filters by name. The likely result is timeouts. Fix: geocode the place with Nominatim first.
- `EventsMapPage` falls back to a hard-coded Tunis center and uses OSM tiles.

### Groups: repository
- `vote()` does not check that the option ids belong to the poll, or that the poll has expired.
- `moderateGuideFeedback()` has **no admin check**.
- `createGuideRequest()` does not check that the guide exists and is verified, and allows duplicate pending requests. There is no edit function for a request.
- `updateGroup()` accepts an `ownerId` passed by the caller and skips validation.
- `decideMembership()` does not check that a request exists or that the group has room.
- `deleteGroup()` and `eraseUserData()` leave orphans: poll options, votes, notifications, and the members of groups that were deleted.

### Groups: UI
- **Verified guides never appear to users**: `GuidesList` uses `localGuides()`, which always returns an empty list instead of reading `groups_guides`.
- There is no UI to create guides, moderate reviews, view a user's request history, edit or delete a group, approve private join requests, or revoke invitations.
- `GroupForm` has no public/private control.
- The invitation scanner is only reachable from the empty state.
- Polls show no vote counts and no multiple-choice option.
- The meeting-point form defaults to hard-coded Tunis coordinates, which fabricates positions.
- `GroupDetailPage.load()` stops at the first exception, so non-members see an empty member list and pending requesters see "Join" again.
- These calls can crash on empty strings: `member.displayName[0]`, `guide.name[0]`, `guide.specialties.first`.
- Groups notifications are never generated.
- The standalone `GroupsMapPage` places a `NomadSliverAppBar` (a sliver) inside a `Column`, which is likely a runtime layout error. The embedded tab is not affected. The map's "Use my location" sets `center` without a `MapController`, so the map does not move.

### Groups: other
- `services.dart` imports `dart:convert` and `http` twice (analyzer warnings).

### Profile
- `PhotoPicker.kt` leaves the temporary camera JPEG in the cache (see §4).

---

## 6. Maps and external providers

| Feature | Provider | Network | Status |
|---|---|---|---|
| Events activities map | `tile.openstreetmap.org` raster | Needs internet | OpenFreeMap **blocked** (vector tiles need a package not yet added) |
| Groups map | `tile.openstreetmap.org` raster | Needs internet | OpenFreeMap **blocked** (same reason) |
| Care / Iroh maps | OSM [Reported] | Needs internet | **Protected. Do not change.** |
| Bookings map | flutter_map [Verified dependency], provider unverified | Needs internet | Untouched |
| Events discovery | Nominatim geocoding, then Overpass `overpass-api.de` | Needs internet | Fixed 2026-11-08 |
| Groups attractions | Overpass (3 endpoints, 10 s timeout each) | Needs internet | Works, errors shown |
| Geolocation | `geolocator` (Groups); emergency location in the shell | Device | — |
| Translation | Worker → private T5 service | Needs internet plus a deployed service | No UI |
| AI (Feedback; Iroh's "online brain") | Groq / Gemini via the NOMAD server | Needs internet and consent | [Unverified details] |
| Payments | Stripe and Firebase (Cloud Functions/Firestore) | Needs internet | **Excluded from changes** |

Events uses Nominatim (since 2026-11-08). **[Unverified]** for other modules.

---

## 7. T5 translation service and model storage [Verified]

- **Service** (`services/t5_translation/app.py`):
  - FastAPI. `AutoTokenizer` and `AutoModelForSeq2SeqLM` load the checkpoint from `T5_CHECKPOINT_PATH`, defaulting to `google-t5/t5-small`, through PyTorch.
  - The `T5_INFERENCE_TOKEN` Bearer token is required.
  - Allowed pairs come from `T5_SUPPORTED_PAIRS` (default en↔fr/de/ro). Arabic is deliberately unsupported.
  - Endpoints: `/health`, `/ready`, `/v1/translate`.
- **Path through the stack**: the Worker forwards requests only when `T5_INFERENCE_URL` and `T5_INFERENCE_TOKEN` are set. Flutter never holds the service token.
- **No fine-tuning has been done**, according to `docs/groups_translation_report.md`.
- **Model storage (outside the repo)**: `C:\Users\yassi\Desktop\mobile\nomad_t5_models\google-t5-t5-small` holds **2,143 MB**. The same weights are there in many formats:
  - `tf_model.h5`, `rust_model.ot`, `pytorch_model.bin`, `model.safetensors`, `flax_model.msgpack`: about 231 MB each.
  - `onnx/`: full ONNX (about 788 MB) and quantized ONNX (about 198 MB).
- **Python environment**: `nomad_t5_env` (838 MB).
- **What the PyTorch service needs [inferred from Transformers behaviour; needs a load test]**: `config.json`, `generation_config.json`, `model.safetensors`, `spiece.model`, `tokenizer.json` and `tokenizer_config.json`, about 233 MB. The other formats look unused, which would free about 1.9 GB.
- **Done 2026-11-08**:
  - The unused formats (1,910 MB) were moved to `C:\Users\yassi\Desktop\mobile\nomad_t5_models_unused_formats_backup_20261108` (with `RESTORE.txt`). The model folder is now 233 MB.
  - **Load test passed**: `nomad_t5_env` loaded the folder offline with `AutoTokenizer` and `AutoModelForSeq2SeqLM` and translated an English sentence into correct French.
  - The backup is not deleted; deleting it frees about 1.9 GB.
  - A smaller quantized ONNX model was not adopted: the service is PyTorch and would need a different runtime.
- **The model is not inside the APK.** No Flutter code loads T5.

---

## 8. Security, privacy and persistence [Verified]

- Every personal row is keyed by the session `userId`. Offline use runs under `'offline'`. Account deletion calls `eraseUserData` in every module (implemented in Events and Groups; **[Unverified]** for Bookings, Care and Feedback).
- **Android**:
  - `allowBackup="false"`, with no cloud backup of the database.
  - Cleartext traffic is allowed in debug builds only (for the local Worker at `10.0.2.2:8787`).
  - Permissions: camera, location, audio, SMS and call (SOS), notifications, exact alarms.
- **Encryption at rest**:
  - Encrypted: Care's data; Profile's travelers, companions and documents (AES-256-GCM; pages in `databases/profile_vault/<hash>/*.bin`); Events receipt photos (AES-256-GCM, `NRC1` header, `databases/events_receipts/<user>/*.receipt`; added 2026-11-08). All use keys derived from the Keystore-wrapped `nomad/lock` key.
  - Hashed: Profile account credentials.
  - **Not encrypted**: other Bookings, Events and Groups data (plain SQLite in app-private storage).
- **Verified on the emulator**: the document page and receipt files are ciphertext, personal fields don't appear in plain text in the database, and receipt files are deleted with their expense. Deleting an account removed that account's Groups membership and the document share made to it, while leaving other accounts intact.
- Without a device key, the wallet and receipt attachment are refused rather than stored unencrypted (unit tested).
- `persist()` catches storage write errors and logs them without the data.

---

## 9. APK size [Verified]

Last debug APK: **330.1 MB** (built 2026-11-08 18:53 with `flutter build apk --debug` in `nomad_app`), at `nomad_app/build/app/outputs/flutter-apk/app-debug.apk`. The previous build (2026-11-06) was 329.9 MB, so the new features add about 0.2 MB. A release build and split-per-ABI builds were **not attempted** in this pass.

Largest compressed entries:

| Entry | Compressed | Raw | Note |
|---|---|---|---|
| `kernel_blob.bin` | 42.8 MB | 129.5 MB | Debug only |
| `libflutter.so` (3 ABIs) | ~107 MB together | — | Debug engines |
| `libonnxruntime.so` (3 ABIs) | ~60 MB together | — | Care voice |
| `libVkLayer_khronos_validation.so` (arm64) | 14.5 MB | — | Vulkan validation layer, debug only |
| `libsherpa-onnx-c-api.so` / `libbarhopper_v3.so` | a few MB each | — | `barhopper` is ML Kit barcode, used by mobile_scanner |
| `leaves_from_the_vine.mp3` | 4.7 MB | — | Care music |

The size comes mostly from debug artifacts and three ABIs, not from models or map data. Likely reductions:
- per-ABI builds (`--split-per-abi`, or `--target-platform android-arm64`)
- release builds

These are not measured yet.

---

## 10. Testing status

- **Existing tests [Verified, files read]**:
  - Events: `test/events_test.dart` with 6 tests (persistence and isolation, conflicts, weekly grouping and currency totals, discovered-activity dedupe, memories, category filter).
  - Groups: 3 test files (`groups_repository_test`, `guide_requests_test`, `guide_recommendation_test`) with 10 tests. The brief reported "11 Groups tests passing" **[Reported; this count was not re-run]**.
  - Profile: `local_accounts_test.dart`, `me_screens_test.dart`.
  - Core: journey, registry, storage, `travel_data` (including sqlite, migration and photos), microphone.
- **Final run (`flutter test` in each package, 2026-11-08 18:5x): 412 passed, 2 skipped, 0 failed.**

  | Package | Passed |
  |---|---|
  | Groups | 20 (10 existing; 8 in `groups_fixes_test.dart`; 2 widget tests in `groups_screens_test.dart`) |
  | Events | 14 (6 existing; 5 in `budget_test.dart` including receipt encryption; 3 in `discovery_test.dart`) |
  | Profile | 25 (including `travelers_store_test.dart` and the widget test `travelers_screens_test.dart`) |
  | Core | 38 |
  | Bookings | 66 |
  | Care | 91 |
  | Feedback | 39 |
  | Shell | 86 |
  | UI | 22 (2 skipped) |
  | App | 11 |

- **Analyzer**: `flutter analyze` on the whole workspace gives 0 errors, 0 warnings, 69 infos (style).

### Emulator verification (2026-11-08, `Medium_Phone_API_37.0`, Android 17, debug APK)
Disposable accounts: "QA Admin" (admin) and "QA Traveller" (traveller, deleted at the end of testing). Fake document numbers only.

**Verified working**
- Cold start: about 10 s to the first screen in a debug build on a software-rendered emulator.
- Onboarding, sign-up (with validation), the recovery-code screen, sign-in and sign-out, session persistence across restarts, and account deletion with cross-module cleanup.
- All 6 tabs render: Journey, Bookings (calendar), Events, Groups, Care (medical card and plan to-dos), Feedback (Reviews, Complaints, Follow-up). The Kit sheet works.
- SOS screen: offline, dial button, no location guessed.
- New features: see the "Runtime verified" column in §4.

**Defects found on the emulator and fixed**
1. **Groups showed a red error screen for admins** (my regression). The app bar got 3 actions; the design-system bar allows 2. Regression widget test added.
2. **Pre-existing `nomad_ui` bug:** `NomadSliverAppBar` measured its title without the action widths, so a long kicker plus two actions overflowed by 29 px. Fixed in `nomad_app_bar.dart`.
3. **Lists didn't refresh after saving** (Travelers and others; my regression). `setState(() => _x = future)` returned a Future, which Flutter rejects. Fixed in 10 places in my code, plus 2 pre-existing ones in Feedback (`feedback_quality.dart`, `quality_analytics_page.dart`). Regression widget test added.
4. **The SOS key covered top-bar actions, and Uncle Iroh covered the bottom-right "Add" buttons** on my new screens. Fixed by reserving the SOS width and centring the floating buttons.
5. **The invitation scanner's code field and Join button were hidden** under the Kit tag and Iroh (pre-existing). The manual code entry is now at the top and works with camera access denied.
6. **Explore always timed out**: the public Overpass server took 37–44 s against a 25 s client limit. Each server now gets 60 s with a mirror fallback, plus a "can take up to a minute" notice and non-sensitive diagnostic logging. Covered by mock-HTTP tests.
7. **Wording**: "You are a owner" is fixed. A redundant "Back to Back" screen-reader label is removed.
- **Receipt photos were unencrypted**: now encrypted, with ownership-checked reading and clean-up of unsaved receipts. Unit tested and verified on device.

**Not fixed (known, pre-existing, outside the allowed scope)**
- Two retry buttons in Bookings payment screens have the same `setState`-returns-Future bug: `payment_admin_detail_page.dart:112` and `offer_picker_page.dart:76`. They would throw when tapped. Left alone because they are payment screens.

**Not verified on the emulator**
- Bookings flows beyond rendering (trips, reservations, packs, maps, currency, payments; payments are off in this build).
- Care in depth: medical card entry, unlock, reminders, prescription reader, lock-screen card, Uncle Iroh voice, Care/Iroh maps.
- Feedback flows beyond rendering (AI, dictation, PDF).
- The guide catalogue and requests/reviews workflow with data; meeting points and the Groups map; revoking a document share.
- Release build and performance profiling (no memory profiling was done).

---

## 11. Environment and backups [Verified]

- **Toolchain**:
  - Flutter 3.47.9 (stable, Dart 3.13.7) at `C:\Users\yassi\development\flutter`.
  - Git for Windows 2.56.0 at `C:\Program Files\Git\cmd\git.exe` (installed 2026-11-08 with winget).
  - JDK: Temurin 21. Gradle 9.3.1.
  - Android SDK at `%LOCALAPPDATA%\Android\sdk`: platforms 34–37, build-tools 36, NDK 28.2, CMake 3.22.
  - Emulator AVD `Medium_Phone_API_37.0`. If it stays "offline", cold-boot it with `-no-snapshot-load -gpu swiftshader_indirect`.
- **`flutter doctor` warnings that don't block Android builds**: Android cmdline-tools missing (only needed for `sdkmanager`), Chrome and Visual Studio not installed (web and Windows targets only).
- The project folder is **not a Git repository** (it has no `.git`), so there is no version history. Back up before editing.
- **Commands** (from the repo root unless noted):

  ```bash
  flutter pub get
  ```

  ```bash
  flutter analyze
  ```

  `flutter test` runs inside each package folder. To build, run this in `nomad_app`, **with the Iroh keys**:

  ```bash
  flutter build apk --debug --dart-define-from-file=iroh_keys.json
  ```

  Without `--dart-define-from-file=iroh_keys.json`, Uncle Iroh has no API key compiled in. He is then permanently "Offline mind": the online switch in his settings and the "Use Iroh online?" question aren't shown at all (`iroh_settings_sheet.dart:96`, `iroh_screen.dart:827` require a key). His own voice (Gradium) also falls back to the phone's voice.
  - `iroh_keys.json` currently has a Groq key and a Gradium voice key; the Gemini key is empty.
  - Online mode also needs each account's consent, given in the chat or in Iroh's settings.
  - Payments additionally need `--dart-define-from-file=stripe_keys.json`. It was left out on purpose for testing, so payments stay off.
  - Verified 2026-11-08: after rebuilding with the Iroh keys, the consent question appears on the emulator.
- **Backups**:
  - `C:\Users\yassi\Desktop\mobile\nomad_backup_20261108` (this session; source only, without `build`, `.dart_tool`, `node_modules` or model-weight files)
  - `nomad_backup_20261105`
  - `nomad_backup_20261105_blockers`
  - `C:\Users\yassi\Desktop\mobile\nomad_emulator_data_backup_20261108\nomad_app_data.tar` (the emulator's app database and preferences before testing)
  - `C:\Users\yassi\Desktop\mobile\nomad_t5_models_unused_formats_backup_20261108` (1.9 GB of unused T5 formats; `RESTORE.txt` inside)
- `nomad_app` contains `stripe_keys.json` and `iroh_keys.json` (secrets). Never print or commit them.

---

## 12. Exclusions and constraints (from the brief)

- **No** Firebase or Supabase added for new features. Firebase already exists for payments and stays untouched.
- **No** paid APIs, services, subscriptions or infrastructure.
- **No** changes to Stripe or payment functionality. **No** payments, checkout, commissions, refunds or subscriptions in Events budgeting, Travelers, Companions or Guides.
- **No** parallel backend or database. Use the shared SQLite database and module-prefixed tables.
- **Do not change** the OpenStreetMap maps in Uncle Iroh or Healthcare (provider, behaviour, names).
- **No emergency or Care integration** for travelers or documents. This was explicitly excluded.
- Never fabricate locations, guides, qualifications, ratings, availability, verification, reviews, or exchange rates.
- Never add amounts in different currencies together without a real rate.
- OCR only if a free, local option exists, and it must never claim to authenticate a document.
- Never upload documents to external services without explicit approval. Never expose public document URLs. Never log document numbers or contents.
- Never tie a Bookings trip to an account just because it exists on the phone.
- Do not bundle large models or offline map datasets. Do not claim offline maps work.
- Label internet-dependent features clearly: available offline / requires internet / temporarily unavailable / not configured / not implemented.
- Preserve the user's work. Do not reset, revert or delete unrelated files (e.g. the Groups `.txt` drafts).
- Never report a test as passing unless it was actually run.
