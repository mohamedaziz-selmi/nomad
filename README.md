<div align="center">

<img src="docs/readme/banner.png" alt="NOMAD" width="100%">

# NOMAD

**The travel companion that has your back — even when you can't use it yourself.**

Plan the trip, book it, meet your group, and carry a medical card, an SOS key and an AI guide that work offline.

<br>

![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B?style=for-the-badge&logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.13-0175C2?style=for-the-badge&logo=dart&logoColor=white)
![Kotlin](https://img.shields.io/badge/Kotlin-native%20Android-7F52FF?style=for-the-badge&logo=kotlin&logoColor=white)
![SQLite](https://img.shields.io/badge/SQLite-offline--first-003B57?style=for-the-badge&logo=sqlite&logoColor=white)
![Tests](https://img.shields.io/badge/tests-470%2B-2EA44F?style=for-the-badge)

[Features](#-features) · [Uncle Iroh](#-uncle-iroh) · [Screens](#-screens) · [Architecture](#-architecture) · [Run it](#-run-it)

</div>

<br>

## ✦ Features

<table>
<tr>
<td width="33%" valign="top">

### 🧭 Journey
Your trip as one living timeline: stops, bookings and events, readable offline. A **Kit** keeps tickets, the doctor card and medicines one tap away.

</td>
<td width="33%" valign="top">

### 🩺 Care
Medical card, medicines with reminders, an allergy guard, care plans, appointments, a health journal and a PDF report for a doctor. Encrypted, behind your fingerprint.

</td>
<td width="33%" valign="top">

### 🆘 SOS
A red key on every screen. Five-second countdown, then it calls and texts your contact with your position. Local emergency numbers for the country you're in.

</td>
</tr>
<tr>
<td valign="top">

### 🛡️ Staying safe
**Safety check-in** texts your contact if you don't come back in time — even with the app closed. **First aid** with a CPR metronome. Lock-screen medical card with a QR code.

</td>
<td valign="top">

### ✈️ Bookings · Events · Groups
Trips, stays and transport with Stripe payments, a map and a calendar. Activities nearby. Travel groups with chat, polls, meeting points and verified guides.

</td>
<td valign="top">

### 💬 Feedback
Reviews and complaints with moderation, a staff quality dashboard, AI-drafted replies and read-aloud.

</td>
</tr>
</table>

## 🍵 Uncle Iroh

An **AI agent**, not a chatbot. He doesn't just answer — he acts on the app, and always asks first.

```
"I took my Doliprane"                 → logs the dose
"Add a dentist tomorrow at 10"        → saves the appointment, with reminders
"I'm hiking, check on me in 3 hours"  → starts a safety check-in
"How do I do CPR?"                    → opens the guide and reads it aloud
```

- **36 tools** over Care, the journey, settings and the profile — tool calling over Groq
- **Online or offline** with one switch; offline, nothing leaves the phone
- **Voice**: wake word *"Hey Iroh"* recognised on-device, speech-to-text, and his own voice with two fallbacks
- **Memory** of past conversations, and he speaks up at the right moment: before you leave, on arrival, back home

## 📱 Screens

<div align="center">
<img src="docs/readme/journey.png" width="19%" alt="Journey">
<img src="docs/readme/care.png" width="19%" alt="Care">
<img src="docs/readme/records.png" width="19%" alt="Your health">
<img src="docs/readme/firstaid.png" width="19%" alt="First aid">
<img src="docs/readme/iroh.png" width="19%" alt="Uncle Iroh">
</div>

## 🏗 Architecture

A [pub workspace](https://dart.dev/tools/pub/workspaces): each feature is its own package, and modules never import each other.

```mermaid
flowchart TB
    app["nomad_app<br/>entry point + Kotlin bridge"] --> shell["nomad_shell<br/>tabs · SOS · Kit · settings"]
    app --> modules["module_care · module_bookings · module_events<br/>module_groups · module_profile · module_feedback"]
    shell --> core["nomad_core<br/>SQLite · contracts · sync"]
    modules --> core
    shell --> ui["nomad_ui<br/>design system"]
    modules --> ui
    app -. HTTPS .-> sync[("nomad_sync<br/>accounts & sync · Node + MongoDB")]
    app -. HTTPS .-> pay[("nomad_server<br/>payments & AI · Cloudflare Worker")]
```

| Layer | Built with |
|---|---|
| App | Flutter, Dart, custom design system generated from JSON tokens (light · dark · system) |
| Storage | `sqflite`, one database, AES-256-GCM encryption with the key in the Android Keystore |
| Native | Kotlin over `MethodChannel`: exact alarms, notifications, SMS, calls, biometrics, lock screen, haptics |
| AI | Groq (LLM + vision), `sherpa_onnx` wake word, `speech_to_text`, HeyGen / Gradium voice |
| Services | OpenStreetMap Overpass, Stripe, Firebase Cloud Messaging, MapTiler |

## ⚡ Run it

```bash
flutter pub get
```

Copy each `*.example.json` in `nomad_app/` to the same name without `.example` and add your own keys (Groq, Stripe, MapTiler, sync server). For Firebase, run `flutterfire configure` and add your `google-services.json`. Then:

```bash
cd nomad_app
flutter run --dart-define-from-file=iroh_keys.json --dart-define-from-file=sync_server.json --dart-define-from-file=maptiler_keys.json --dart-define-from-file=stripe_keys.json
```

Release APKs: `flutter build apk --release --split-per-abi` with the same flags. Android 7.0+.

Every key is optional: without them the app runs offline, and Iroh uses his offline mind.

<details>
<summary><b>Project structure</b></summary>

```
nomad_app/        entry point, Android project, Kotlin native code
packages/
  nomad_core/     database, contracts between modules, sync engine
  nomad_ui/       design tokens, theme, components
  nomad_shell/    navigation, Journey, Kit, SOS, emergency screen
  module_care/    Care + Uncle Iroh
  module_*        bookings, events, groups, profile, feedback
nomad_sync/       accounts & sync server (Node.js, MongoDB)
nomad_server/     payments & AI server (Cloudflare Worker)
services/         self-hosted T5 translation
docs/             technical notes, design handoff
```

Deeper notes: [`docs/TECHNICAL.md`](docs/TECHNICAL.md) · [`PROJECT_OVERVIEW.md`](PROJECT_OVERVIEW.md)

</details>

## 🎨 Art & credits

The illustrations are fan art of *Avatar: The Last Airbender*; signatures are kept. All rights to the characters, artwork and music belong to their artists and to Nickelodeon / Paramount. NOMAD is a non-commercial student project, not affiliated with or endorsed by them.

<div align="center">
<br>

Maintained by **[@mohamedaziz-selmi](https://github.com/mohamedaziz-selmi)**

</div>
