# NOMAD — Shared UI/UX Handoff for Flutter (v1.0, frozen)

Approved foundation: **Concept 4 — The Living Journey**. This document is the source of truth for the shared shell and design system. Tokens are machine-readable in `nomad-tokens.json`. The interactive reference is `NOMAD Handoff.dc.html` (prototype motion is CSS — nothing here is implemented in Flutter yet). All data in the prototype is mock.

Scope: shared shell, design system, Journey home, Carry, Emergency, motion. **Not in scope:** teammates' module screens, the full Care module, Alfred's assistant UI.

---

## 1. Final decisions (what changed since round 3)

| Issue | Decision | Why it's better |
|---|---|---|
| Crowded bar (5 tabs + SOS) | Bar holds **5 destinations only**: Journey · Bookings · Events · Groups · Care. SOS leaves the bar. Profile & documents ("Me") opens from the **avatar chip** on Journey and from the Kit header. | At 360 dp each tab gets 68.8 dp (was 57). No action sits next to navigation, so no accidental SOS taps and no "is SOS a page?" confusion. Journey stays home; four domains get a literal tab; profile sits where Android users already look for it. |
| SOS placement | **SOS key in the top-right corner of every screen**, rendered by the shell in a root overlay above routes and sheets. | The top edge is never covered by the keyboard, sheets (max height leaves it clear) or module content. One position, one tap, everywhere. |
| Emergency number | Resolved from the **phone's network/SIM country** (works offline) against a reviewed bundled table. Unknown → "Open phone dialer". Never a hardcoded universal number. | Correct abroad; honest when unknown. |
| Location | Three explicit states: **Current**, **Last known (with time, marked "not live")**, **Unavailable**. Accuracy shown only if the OS reports it. Saved hotel address is labelled as a saved address, never as location. | Stale coordinates can't be mistaken for the user's position. |
| Persistent decoration | Hero art **shrinks on compact screens and disappears at text scale ≥ 1.3**. Sky sliver on module screens removed (round 3). Kit is a 40 dp tag, not a strip. | Space goes to content when space is scarce. |

---

## 2. Navigation & app shell

### 2.1 Structure
- **Destinations (bottom bar, fixed order, never reorders, never hides on scroll):**
  1. Journey (home) — shell-owned
  2. Bookings — Reservations module
  3. Events — Events & activities module
  4. Groups — Guides & groups module
  5. Care — Medical assistance module
- **Me** (Traveller profiles, companions, documents) — module-owned route `/me`, opened from: avatar chip (Journey top-left), Kit header "Me" button, onboarding. It is a full destination screen with its own back stack, not a dialog.
- **SOS** — action, not destination. See §3.

### 2.2 Bottom bar (`NomadNavBar`)
- Height 64 dp + system gesture inset. Background `surface.nav`, top hairline `line.hairline`.
- Each tab: icon 22 dp above label, label `label.nav` (12 sp, 500; active 700, color `nav.active`; inactive `ink.secondary`).
- Active indicator: pill 56×32 dp, `nav.indicator`, slides between tabs (Drift short 280 ms, slight overshoot permitted only here: 1.04).
- **Label rule:** single line. If label width > tab width − 8 dp, shrink to 10.5 sp; if still too wide, use the module's `shortLabel` (≤ 10 characters, required in the contract); last resort ellipsis. Full label always in semantics.
- Text scale: nav labels clamp at 1.15×; icons don't scale.
- Keyboard visible → bar and Kit tag hide (Android convention) and return when the keyboard closes.
- Tap active tab → scroll that tab's root to top (Journey: scroll to **Now**, not to the top).

### 2.3 Kit tag (`KitTag`)
- 40 dp tall tab attached to the top edge of the bar at left 12 dp, same color as the bar, radius 14 top corners only. Content: tag icon · count (mono) · optional message.
- States: **rest** (icon + count, min 84 dp) · **lean** (item token, e.g. "Alfama ticket · Show QR", up to 270 dp, from 30 min before a stop with a carried item until 15 min after start) · **flash** ("Added · Dinner", 2.4 s, meadow text) · **open** ("Close kit").
- Modules may call `dockKit()` to merge the tag flat into the bar (0 extra height) for dense lists; automatic at text scale ≥ 1.3.

### 2.4 Screen widths
- **360 dp (compact, < 380):** screen margin 16, path column 52, hero 168 dp, tab width 68.8 dp.
- **430 dp:** screen margin 20, path column 72, hero 260 dp, tab width 82.8 dp.

---

## 3. Emergency (Still)

### 3.1 Entry
- `SosKey`: visual 56×36 pill, hit area 64×48, `signal.sos` background, white "SOS" (`label.m`, letter-spacing 8 %). Position: top 8 dp below status bar, right = screen margin − 4. Rendered by the shell's root `Overlay`, above routes and modal sheets.
- On hero art: same pill (solid red reads on any image). No variant without the label.
- Modules must keep the top-right 64×56 dp of their app bar free (`NomadAppBar` reserves it automatically).
- One tap → emergency route opens **in the first frame** (no transition, no Hero, no fade). Heavy haptic once.

### 3.2 Behaviour in every context
| Context | Behaviour |
|---|---|
| Keyboard open | SOS remains visible (top edge). Tap dismisses keyboard and opens emergency. |
| Form in progress | Emergency is pushed on the **root navigator**; the form's route stays mounted underneath, state intact. Closing returns to the form exactly as left. No "discard changes?" dialog. |
| Bottom sheet open | Sheet stays open underneath; SOS overlay is above the sheet layer. Sheet max height = screen − (status bar + 64 dp) so the key is never covered. |
| Teammate's module | Same overlay; no module cooperation needed beyond the reserved corner. |
| Alfred speaking/listening | Assistant is torn down immediately (no exit animation). Emergency never shows Alfred. |
| Offline | Everything on the screen is local. Calling uses the phone's dialer (cellular), not the internet. |
| Reduced motion | Identical — the screen is already unanimated. |

### 3.3 Emergency screen content (fixed high-contrast palette, theme-independent)
Order is fixed; top to bottom:
1. Header: "EMERGENCY · WORKS OFFLINE" (mono.micro, red) + **Close** (48 dp, outlined).
2. **Call action**
   - Number known (from network/SIM country, bundled reviewed table): button "Call 112" + "Local emergency number · Portugal · from your phone's network". Opens the dialer with the number pre-filled (`tel:` intent). The user completes the call.
   - Number unknown (no SIM/network country, or not in table): "Emergency number not known here" + button **Open phone dialer** (Android's dialer supports emergency calls). Never guess.
3. **Location** — exactly one of:
   - **Current** — "CURRENT LOCATION · FROM THIS PHONE'S GPS"; coordinates to 5 decimals; "Accuracy reported by the device: ±18 m · updated 9 s ago". If the OS gives no accuracy, omit the line. Action: Copy.
   - **Last known** — "LAST KNOWN LOCATION · NOT LIVE" in `stale` color with clock icon; coordinates; "Recorded 13:34 · 38 min ago. You may have moved since." Action: Copy. Never shown as current.
   - **Unavailable** — "LOCATION UNAVAILABLE"; reason ("Location is off" / "Permission not given" / "No fix yet"); action **Open location settings**.
   - "Current" means a fix newer than 2 min; older becomes "Last known".
4. **Where you're staying** (if a booking covers today) — "SAVED IN BOOKINGS · NOT YOUR LOCATION" + address.
5. **Emergency contact** (from Care) — name, number; **Call** (dialer), **Text** (opens the messaging app with a draft; the user sends it).
6. **Medical card** (from Care) — allergies, conditions, blood type; **Show to a responder** (full-screen, large type, screen stays awake).
7. **Emergency plan** (from Care, if reviewed) — title, "reviewed N days ago", Open.
8. Footer, always: "This screen can open your dialer or messaging app and show saved information. It does not send alerts or share your location."

---

## 4. Real-world usability rules (verified in the prototype)

| Condition | Rule |
|---|---|
| Compact (360 dp) | Margins 16, path column 52, hero 168. Tabs 68.8 dp. |
| Text scale 1.3 | Hero hidden (art yields to text). Title becomes `display.m`. Row actions wrap below text. Nav labels clamp 1.15×. Kit tag docks flat. |
| Long labels | §2.2 label rule; prototype shows French short labels. |
| Keyboard | Bar + Kit tag hide; SOS stays; focused field scrolls above the keyboard with 16 dp clearance. |
| Scrolling Journey | Hero scrolls with content (no parallax). Bar, Kit tag and SOS never move. When **Now** leaves the viewport, the Now compass docks at the top or bottom edge. |
| Empty journey | Hero shows the resting pair; title "Between journeys."; two actions; Kit shows always-packed items. No sample trip. |
| No records at all | First launch: iceberg art, "Nothing planned yet.", actions "Plan a journey" / "Pack your kit". |
| Incomplete timeline | No date → beside the line with dotted tether + "Add a date". Overlap → two strands + "Overlaps 1 h" badge on both. Cancelled → stitched segment, struck title, free time recomputed. Reference only (not stored offline) → hollow token + "Opens online only · reference saved". |
| Dark/light switch | Instant (no animated theme transition); hero swaps to the mode's art. |
| Reduced motion | `MediaQuery.disableAnimations` (or in-app setting) → all Drift/Pack durations 0; Carry shows the tag in place + count tick; atmosphere cuts or 150 ms fade; no looping animations. Every state still reachable. |

---

## 5. Design tokens
See `nomad-tokens.json` (frozen). Implementation: one `ThemeData` per mode + `ThemeExtension<NomadColors>`, `ThemeExtension<NomadMotion>`, `ThemeExtension<NomadSpace>`. Modules read tokens only through these extensions — **no hex values in module code**.

Contrast (checked): ink.primary on ground ≥ 15:1 both modes; ink.tertiary on ground ≥ 4.6:1; action.primary fg/bg ≥ 12:1; meadow on card (light) 5.0:1. Accent colors are never the only carrier of meaning — every path state has a text badge.

Fonts are **bundled as assets** (no runtime download — offline-first). Bricolage Grotesque as a variable font; use `FontVariation('wdth', 82–86)` for display styles.

---

## 6. Component inventory

Each entry: purpose · variants · states · layout constraints.

**NomadShell** — hosts bar, Kit tag, SOS overlay, sheet host, emergency route. One per app. Implemented with `StatefulShellRoute.indexedStack` (go_router) so each tab keeps its stack.

**NomadNavBar** — §2.2.

**SosKey** — §3.1. States: default, pressed (darken 8 %), focused (2 dp white ring + 2 dp red outer). No disabled state, ever.

**NomadAppBar** (for every module screen) — kicker (mono.kicker, ink.tertiary) + title (display.m) + optional back (48 dp) + up to 2 trailing icon actions; reserves the SOS corner. Collapses to a 56 dp single-line bar on scroll (title `title.l`). No art.

**Buttons**
- Primary — 48 dp, radius 12, `action.primary.bg/fg`, label.m. One per view region.
- Secondary — same size, `action.secondary.bg`.
- Ghost/text — no fill, `state.selected.fg`.
- Compact — 40 dp visual / 48 dp hit, for rows.
- Destructive — only "Remove" in Kit; text in `signal.sos` on secondary fill. (SOS red is reserved for emergency.)
- States: pressed = scale 0.98 + 6 % ink overlay (Pack short 120 ms); focused = 2 dp `state.focusRing` offset 2; disabled = 40 % opacity, no ripple; loading = 16 dp inline progress replacing the icon, label kept, width locked.

**Cards**
- Card — `surface.card`, radius 18, padding 16; dark: hairline border; light: `elevation.lift`.
- FocusCard (timeline focus) — radius 20, padding 12/12/12/14.
- OutlineCard — 1.5 dp dashed `line.strong`, transparent; for missing/undated items.

**TextField** — 52 dp, radius 14, `surface.sunken` fill, label above (`body.s`, ink.secondary), helper/error below (`body.s`). Focus: 2 dp `state.focusRing`. Error: border + message in `signal.sos`, plus icon (not color only). Disabled: 50 % opacity.

**Dialog** — max width 340, radius 24, `surface.card`, title `title.l`, body `body.m`, actions right-aligned (secondary, primary). Pack medium entry (scale 0.96→1 + fade). Never used inside emergency.

**BottomSheet** (`NomadSheet`) — radius 28 top, grabber 40×4, `surface.sheet`, scrim. Detents: content-fit and max. **Max height = screen − (status bar + 64 dp)** (keeps SOS clear). Opens above the nav bar (Kit) or full-bottom (module sheets). Pack medium 340 ms spring; drag to dismiss; back closes.

**HeroRegion** — illustrated header for Journey only. Sizes: 260 (regular) / 168 (compact) / hidden (text ≥ 1.3 or height < 640). Rules: no text on art except the location chip (scrim pill) and avatar chip; 60 dp bottom fade into ground; top 100 dp scrim for status bar legibility; image chosen by journey state × theme (asset manifest §11); `BoxFit.fitWidth` with a per-asset vertical alignment (manifest).

**JourneyTimeline** — rows: Past (34 dp, 60 % opacity, filled node) · Now (arrow node 32 dp ring `accent.now`; free-time headline `display.s`; one sentence) · Stop (node 14 dp ring, kicker time·domain, `title.m`, `body.s` sub, actions) · Focus stop (FocusCard + "IN 5 H 18 M" + primary action) · Undated (OutlineCard beside line, dotted tether) · Overlap (two strands, badge on both) · Cancelled (stitched segment, struck title, translateX 8) · Day divider · End. Path column width 72/52, path stroke 2 dp. Tap stop → focus. Long-press → module deep link.

**KitToken** — the luggage-tag shape (left point, hole at 9 dp). Variants: packed (secondary fill), hollow (reference only: 1.5 dp `line.strong` inset outline), flying (primary fill), journey (large, completed trip). Always shows: label + reference code.

**KitSheet** — header (title "Kit", count line, Me button, Done), sections in fixed order: Needed next (from the line) · Today · Tomorrow · Always packed. Row: token tile 46×34, title, meta (mono), optional "↳ 19:30 on your line", one action. Missing items: OutlineCard + primary "Add". Footer "Stored on this phone · works offline".

**StatusBadge** — mono.micro, radius 6, padding 4/7: Cancelled (`badge.cancel.bg` / sos), Overlap (`badge.overlap.bg` / now), Reference only (secondary).

**Loading** — skeleton bars in `surface.sunken`, shown only after 300 ms; no spinners on local reads. **Error** — inline Card with icon, one sentence, one action ("Try again" / "Open settings"); never a full-screen error for a local failure. **Empty** — title + one sentence + ≤ 2 actions; art only on Journey.

**Accessibility (all components)** — 48 dp targets; TalkBack order top→bottom, SOS announced first ("Emergency, button"); timeline rows read "16:00 to 18:30, Alfama walking tour, events, in your kit"; color never sole carrier; focus visible; supports 200 % text without clipping (rows wrap, hero hidden).

---

## 7. Motion choreography

Personalities: **Drift** (exploration: fluid, curved, follow-through, no overshoot) · **Pack** (Carry: precise, physical, identity-preserving, firm spring) · **Composure** (Alfred: deliberate, small, pauses) · **Still** (emergency: none).

### Priority for first implementation
1. **P1 — Carry token (Pack)**
2. **P2 — Timeline focus & reorganisation (Drift)**
3. **P3 — Journey atmosphere change (Drift, cinematic)**
Later: Kit leans forward, Now compass, Journey fold, Alfred (Composure, Care phase).

### P1 — Carry token
1. **Trigger:** Carry on a timeline stop or any module item implementing `CarryProvider`.
2. **Start → end:** row with "Carry" button → row with outlined "In kit" token; Kit count +1.
3. **Sequence:** (a) 120 ms — token materialises at the button (scale 0.9→1); (b) 420 ms — token flies to the Kit tag: x uses easeOutCubic, y uses easeInCubic (arc), rotation 0→−8°, scale 1→0.7; (c) 120 ms — land: Kit tag scales 1→1.06→1, light haptic, count ticks; origin button morphs to "In kit".
4. **Duration/easing:** ≈ 660 ms total; spring stiffness 600, damping 0.82.
5. **Interruption:** one token in flight per screen; further taps queue. Navigating away mid-flight completes instantly. Opening Kit mid-flight lists the item.
6. **Reduced motion:** no flight; "In kit" appears, count ticks.
7. **Artwork:** none (KitToken widget).
8. **Flutter:** `OverlayEntry` + `GlobalKey`s for origin/target rects; `AnimationController` with separate `CurveTween`s for x/y. Not `Hero` (cross-route only).
9. **Performance:** one small widget animating transform/opacity only; wrap token in `RepaintBoundary`. Target 60 fps on mid-range.
- **Reverse ("↳ on your line"):** Kit closes (Pack 340), list scrolls to the row (Drift 450), the same token flies from the tag to the row's "In kit" token, row tints `state.selected.bg` for 2.8 s.

### P2 — Timeline focus & reorganisation
1. **Trigger:** tap a future stop; data change from any module (cancel, new item, time change).
2. **Start → end:** focus moves; path segment Now→stop highlighted; on data change rows move to new positions.
3. **Sequence:** focus — previous card relaxes, new stop expands into FocusCard (280 ms), "in X" appears, a dashed current flows Now→stop for 4 cycles (0.8 s each) then rests as a static meadow segment. Reorg — removed rows collapse (height, 450 ms), inserted rows expand, moved rows animate position; 35 ms stagger top→bottom; Now headline recomputes with a 150 ms crossfade.
4. **Easing:** Drift curve, no overshoot.
5. **Interruption:** new focus retargets from current values. Scroll is never blocked.
6. **Reduced motion:** static highlighted segment; changes cut with a 1 s `state.selected.bg` tint on changed rows.
7. **Artwork:** none.
8. **Flutter:** `CustomPainter` for the path (segments computed from the ordered entry list; one `AnimationController` for dash phase, stopped after 4 cycles); `AnimatedList` / `ImplicitlyAnimatedList` for reorder; `AnimatedSize` for focus.
9. **Performance:** painter repaints only the path layer (`RepaintBoundary`); no per-frame layout of rows during the flow loop.

### P3 — Journey atmosphere
1. **Trigger:** derived state changes (on app resume or at midnight): none → preparing (≤ 48 h before first dated entry) → travelling → completed (24 h after last) → none.
2. **Start → end:** hero shows the old state's art → new state's art.
3. **Sequence:** preparing→travelling ("lift-off"): light — same image (aang-katara-sky) pans from the bottom crop (Aang & Katara looking up) to the top crop (Appa in the sky); dark — crossfade appa-moon-ice → appa-moon-flight while the new layer rises 36 dp. Other changes: 600 ms crossfade. Title/kicker crossfade 150 ms.
4. **Duration:** lift-off 1300 ms (cinematic, justified: once per state change, never per launch); others 600 ms.
5. **Interruption:** any scroll/tap completes it instantly; content is interactive throughout.
6. **Reduced motion:** 150 ms crossfade.
7. **Artwork:** manifest §11.
8. **Flutter:** two stacked `Image` widgets (precached) with `AnimatedOpacity` + `AnimatedAlign`/`Alignment` tween; `FilterQuality.medium`.
9. **Performance:** decode at display size (`cacheWidth` = logical width × devicePixelRatio); max two hero images in memory; no blur/shader.

### Later (documented, not first build)
- **Kit leans forward (Pack):** rule-driven (−30 min…+15 min around a stop with a carried item); KitTag widens 340 ms; suppressed with keyboard up or in emergency. `Timer` + `AnimatedSize`.
- **Now compass (Drift):** Now leaves viewport → Aang's arrow docks at the edge (top 46 dp or above Kit tag), rotates to point to Now (350 ms). Tap → scroll back. `ScrollController` listener + `AnimatedRotation`.
- **Journey fold (Drift→Pack):** completion → rows collapse top→bottom (35 ms stagger), a journey KitToken files into Me → Past journeys; undo 24 h.
- **Alfred (Composure, Care phase):** idle 6 s breath ≤ 0.6 % scale; greeting rise 6 dp + 300 ms pause then full sentence (no typing effect); listening lean 1.5° + single hairline level meter; processing = pocket-watch hand ticking 30° steps; misunderstood = 4 dp draw-back + 1° tilt, manual options appear immediately; dismiss = 12 dp bow + fade 600 ms. Native transforms on two raster layers; Rive only if art is cut into a rig. **Never rendered in emergency.**

Rejected: parallax, particles, pull-to-refresh, hold-to-SOS, auto-hiding bar, animated theme switch, typing effect.

---

## 8. Screens & interactions (Flutter-oriented)

**Journey (home, tab 1)** — `CustomScrollView`: HeroRegion (sliver, scrolls away) → title block (kicker `mono.kicker`, title `display.l`) → timeline or empty state. Overlays: avatar chip top-left on hero (opens `/me`), location chip, SOS key (shell). Bottom: Kit tag + bar. Pull-down does nothing (no server).
- Travelling: timeline anchored so **Now** is ~40 % down on first open.
- Preparing: title "Lisbon in 17 h.", readiness tokens (packed/hollow), first day preview.
- None: "Between journeys." + Plan a journey / Add a booking.
- First launch: iceberg, "Nothing planned yet." + Plan a journey / Pack your kit.
- Completed: "Welcome back." + journey token (Open in Me / Undo).

**Kit (sheet over any tab)** — opens from Kit tag; sections §6; row action opens the provider's `show` route; "↳ on your line" triggers P1 reverse. Back/drag/Done closes.

**Module tabs** — module-owned. Shell provides `NomadAppBar`, tokens, components, Kit tag and SOS only.

**Me** — module-owned; opened by avatar or Kit header.

**Emergency** — root route, §3.3. Close returns to the exact previous state.

---

## 9. Architecture (six-person team)

```
nomad_app/            app entry; composes modules; no UI of its own
packages/
  nomad_ui/           tokens, ThemeExtensions, components, motion presets, fonts, shared icons   (owner: shell lead)
  nomad_core/         contracts + models + local stores (Timeline, Carry, JourneyState, Emergency info registry)
  nomad_shell/        router, NomadShell, Journey home, Kit, SosKey, Emergency screen             (owner: shell lead)
  module_profile/     Me: profiles, companions, documents
  module_groups/      Guides & groups
  module_bookings/    Reservations
  module_events/      Events & activities
  module_care/        Medical assistance (MedicalProfile, CarePlan, Alfred later)
```
- Modules depend on **nomad_ui + nomad_core only**. Never on each other, never on nomad_shell.
- nomad_shell depends on nomad_ui + nomad_core; it discovers modules through the registry, not imports.
- nomad_app is the only place that imports every module (to register them).
- Storage: one local SQLite database via `drift` (or `sqflite`), one table namespace per module; shared tables (carry refs, journey) owned by nomad_core. No network layer in core.
- Assets: shared art in nomad_ui `assets/art/`; module art stays in its package.

### 9.1 Contracts (described, not code)

**NomadModule** (each module registers one)
| Field | Type | Notes |
|---|---|---|
| id | string | `bookings`, `events`, `groups`, `care`, `profile` |
| navigation | NavDestination? | null for `profile` (opened via avatar) |
| timelineSource | TimelineSource? | optional |
| carryProvider | CarryProvider? | optional |
| emergencyProvider | EmergencyInfoProvider? | `care` only (contact, medical card, plan); `bookings` provides "where you're staying" |

**NavDestination**: `label` (full), `shortLabel` (≤ 10 chars, per locale), `icon` (outline 24 grid, 1.8 stroke), `activeIcon` (optional), `routePath`, `rootBuilder`, `order` (shell enforces: Journey, Bookings, Events, Groups, Care, Feedback & Support).

**TimelineSource**: `entriesBetween(from, to) → Stream<List<TimelineEntry>>` (local query; emits on change).

**TimelineEntry** (immutable)
| Field | Type | Rules |
|---|---|---|
| id | string | `moduleId:localId`, stable |
| moduleId | string | |
| title | string | ≤ 60 chars displayed, ellipsis |
| subtitle | string? | one line |
| start / end | DateTime? | **null start = undated** (shown beside the line; never guessed) |
| allDay | bool | |
| status | confirmed · tentative · cancelled | cancelled stays visible 24 h |
| domainLabel | string | e.g. "EVENTS · GROUPS" |
| carryRef | CarryRef? | enables the Carry button |
| primaryAction | {label, route}? | used by FocusCard |
| deepLink | route | long-press / open in module |
Overlaps are computed by the shell, not declared by modules.

**CarryProvider**: `resolve(CarryRef) → CarryItem?` · `show(CarryRef)` (opens module route) · `watch(CarryRef) → Stream<CarryItem?>` (null = deleted → Kit shows "No longer available").

**CarryItem**: `ref`, `moduleId`, `title`, `tokenLabel` (≤ 24 chars), `referenceCode` (shown in mono), `icon`, `relevantFrom`/`relevantUntil` (drives "Needed next" and lean-forward), `availability` (storedOnDevice · referenceOnly), `section` hint (today/tomorrow/always). The shell stores only `CarryRef`s; modules own the data.

**EmergencyInfoProvider**: synchronous local reads only: `emergencyContact()`, `medicalCard()`, `emergencyPlan()`, `stayAddressFor(date)`. Must return within 50 ms from local storage; no network.

---

## 10. Asset manifest

| File (in `assets/`) | Use | Mode | Crop / alignment (width-fit) | Notes |
|---|---|---|---|---|
| appa-moon-flight.jpg | Hero · travelling | dark | y ≈ 27 % | 1125×2436, heavily compressed — re-export ≤ 250 KB WebP |
| aang-katara-sky.webp | Hero · travelling (top crop) and preparing (bottom crop) | light | travelling y ≈ 20 %; preparing y ≈ 55 % | lift-off pans between the two |
| appa-moon-ice.jpg | Hero · preparing | dark | y ≈ 46 % | 415 px wide — acceptable at hero size; request higher res |
| appa-rest-night.webp | Hero · none / between journeys | dark | y ≈ 54 % | pairs with rest-day |
| appa-rest-day.jpg | Hero · none / between journeys | light | y ≈ 57 % | |
| aang-iceberg.jpg | Hero · first launch | dark (light: aang-katara-sky bottom crop) | y ≈ 0 % | |
| appa-sunset-tall.webp | Hero · completed | both | y ≈ 15 % | only moment the saffron sky is used |
| appa-sunset-wide.webp | Splash / onboarding (tablet, landscape) | both | centre | |
| alfred-dark.jpg | Alfred sheet (Care phase) | dark | top 16 % | |
| alfred-watch.jpg | Alfred sheet (Care phase) | light | top 30 % | watch = CarePlan symbol |
| alfred-full.jpg | Optional cut-out (Care) | — | — | |
| appa-valley.jpg, cloud-temples-a/b.jpg, appa-mist.jpg | Not used in shell (possible onboarding texture) | — | — | fantasy places: never as destination photos |
| appa-night-cliff.jpg, aang-wave-day.jpg | Not used | — | — | low-res |
| pixel-gaang-*.png/jpg | Optional Companions empty state (profile module) | — | — | different medium |
| aang-scroll.jpg, aang-glider.avif, aang-korra.jpg, aang-avatar-state.jpg, alfred-cartoon.png, alfred-flat.jpg, alfred-glasses.jpg, alfred-pencil.jpg | Excluded | — | — | embedded text / childish / other series / watermark / mixed styles / actor likeness |

Export: WebP, 1080 px wide, quality 80, ≤ 250 KB each. Hero budget ≈ 1.6 MB total. Decode with `cacheWidth`.

---

## 11. Phased implementation checklist

**Phase 0 — Foundation (week 1, shell lead + all)**
- [ ] Monorepo with packages §9; lints; CI build of APK.
- [ ] Bundle fonts; implement tokens as ThemeExtensions (dark/light); golden test of a token sheet.
- [ ] Agree and freeze `nomad_core` contracts (§9.1) — **all six sign off**.
- [ ] Spike: Overlay token flight (P1) on a mid-range device. Go / fall back to reduced version.

**Phase 1 — Shell**
- [ ] go_router `StatefulShellRoute` with 5 tabs; NomadNavBar with label rule and shortLabel.
- [ ] SosKey in root overlay; Emergency route (Still) with all three location states and number resolution (bundled table + network country); dialer/messaging intents.
- [ ] Keyboard behaviour (bar/tag hide), sheet max height, form state preserved under emergency.
- [ ] Accept: SOS reachable in ≤ 1 tap from every screen incl. keyboard open and sheet open; emergency first frame < 100 ms; works in airplane mode.

**Phase 2 — Journey**
- [ ] JourneyState derivation from local dates; HeroRegion per state/mode/size rules.
- [ ] Timeline rows (all variants incl. undated, overlap, cancelled, reference only); TimelineSource aggregation; Now anchoring.
- [ ] P2 focus + reorganisation; reduced-motion path.
- [ ] Accept: 200 % text, 360 dp, dark/light, empty and first-launch states render without clipping.

**Phase 3 — Carry**
- [ ] CarryRef store; KitTag states; KitSheet sections; CarryProvider integration.
- [ ] P1 token flight + reverse; queueing; reduced motion.
- [ ] Accept: rapid 10× taps produce one item and no stacked tokens.

**Phase 4 — Atmosphere & polish**
- [ ] P3 transitions; asset export/budget; Kit leans forward; Now compass.
- [ ] Accessibility pass: TalkBack order, labels, contrast, 48 dp targets.

**Phase 5 — Module integration (each owner)**
- [ ] Register NomadModule; NavDestination (with shortLabel); TimelineSource/CarryProvider where relevant; use NomadAppBar.
- [ ] Bookings: stayAddressFor(date). Care: EmergencyInfoProvider.

**Phase 6 — Care (mine, later)**
- [ ] MedicalProfile / CarePlan CRUD; Alfred (Composure) states; verify emergency bypass.
