# NOMAD — manual test scenarios

Build under test: `nomad_app/build/app/outputs/flutter-apk/app-debug.apk` (2026-11-09), on the emulator `Medium_Phone_API_37.0`. It was built with `flutter build apk --debug --dart-define-from-file=iroh_keys.json --dart-define-from-file=stripe_keys.json`, so Uncle Iroh's online mode (Groq) is available and payments go through the deployed payments server in Stripe **test mode**.

## Test accounts on the emulator (test values only)

| Account | Email | Password | Role |
|---|---|---|---|
| QA Admin | `qa.admin@nomad.test` | `TestPass123` | Admin (first account on the phone) |
| QA Member *(create it yourself, see below)* | `qa.member@nomad.test` | `TestPass789` | Traveller (standard user) |

**Creating the Traveller account:** Me → Sign out → "Create an account". Name "QA Member", plus the email and password above. Save the recovery code screen. Every account created after the first one is a Traveller. Use fake data only, and never real document numbers.

Already on the device for QA Admin:
- traveler "Amina QA" with a passport (fake number, expires 2027-01-15) and 1 page
- companion "Youssef QA"
- budget "QA Lisbon week" (EUR 100, over budget)
- plan "Cabo da Roca"
- private group "QA Private Hike" with a closed poll

Notes:
- The emulator has no screen lock, so document "unlock" passes straight through.
- Payments run in Stripe test mode: use Stripe's published test cards only (4242 4242 4242 4242 succeeds, 4000 0000 0000 0002 is declined). Never enter a real card.

---

## 1. App shell & accounts
1. Sign in as QA Admin. Expect to land on Journey with 6 tabs.
2. Close the app completely and reopen it. Expect to still be signed in.
3. Me → Sign out → "Create an account" with an empty form. Expect "Enter your name / email" errors.
4. Create a second account and save the recovery code screen. Expect to land on Journey as the new user.
5. On any screen, tap **SOS**. Expect the emergency screen (works offline, shows no guessed location). Close it.
6. Tap the Kit tag (bottom left). Expect the Kit sheet with its empty state.
7. **Journey follows your bookings and events.** With a reservation, a trip plan or an event in the next two days, Journey shows it on the line with its times (a trip as its dates, e.g. "16–19 Nov"), never "Nothing planned yet". When the next one is further away, the title reads "Next journey · <day>" and "<city> in N days." Another account's trips never appear.
8. On every tab, scroll to the bottom: the last button or line stays above the Kit tag and Uncle Iroh's button.

## 2. Profile: Travelers (Me → Travel → Travelers & documents)
1. Open "Amina QA". Expect 80% complete, "Missing: Date of birth", and the preparation checklist.
2. Edit, add a date of birth, and save. Expect 100%; the "Profile details complete" check turns green.
3. Add traveler → template **Child**, with a birth date under 18 and Guardian = Amina QA. Expect it listed as "Minor", with the guardian shown on both profiles.
4. Turn on "Primary traveler" for the child and save. Expect only one traveler to be marked Primary.
5. Traveler card (QR): by default only name and language appear. Tick Nationality and the text updates. No document number is ever shown.
6. Delete the child (with confirmation). The list updates immediately.

## 3. Profile: Document wallet
1. Document wallet → Passport. Expect the number masked (•••• 01); tap it to reveal, tap again to hide.
2. Edit → set Renewal = "Renewal planned" and save. Expect "Earlier versions" to gain an entry, and Access history to show "Edited".
3. Add a document of type Travel insurance with an expiry yesterday. Expect "Expired"; the traveler's checklist "No expired documents" turns off.
4. Add a passport with the **same** number and country. Expect the duplicate to be refused.
5. Choose image → pick any picture → Done. Expect "Page 2 · encrypted"; tap it to preview.
6. Filter by type and status on the wallet list.
7. Share temporarily → pick your second account, 1 day, with pages. Sign in as that account: Travelers & documents → **Shared with me** shows it. Back as QA Admin, tap **Stop**; the second account no longer sees it.

## 4. Profile: Companions
1. Companions → Add companion → a new name and phone, Family member, "Medical professional" on. Expect it listed with "Medical professional".
2. Add "Youssef QA" again with the same phone. Expect it refused as a duplicate.
3. Search part of a name. Expect the list to filter.
4. Open a companion → Trips section. Expect the honest message that trips can't be linked yet (Bookings has no trip ownership).
5. Delete a companion.

## 5. Events: Explore, Plans, Week
1. Explore → type a city (e.g. "Porto") → Search, or tap one of your trips' cities under **Your trips**. Expect "Searching… up to a minute". Real places appear, one line each ("Museum · OpenStreetMap", + to save) (internet needed; the public server can take 30–60 s). If it fails you get a clear message with Retry, never fake results.
2. Tap a category chip. Expect the list to filter.
3. Tap a place → choose date and time → Save to Plans. Save the same place again: expect "Already saved".
4. Map icon → markers at real positions; tap one for its details; "List" switches to the list.
5. Plans → **Coming up** and **Past** sections, dates like "Sun 8 Nov · 21:00–22:00". Edit a plan's time, add a memory, delete a plan (with confirmation).
6. Week → every day is listed by name ("Mon 9 Nov"), today is marked, empty days say "Nothing planned"; plans appear on their day; after moving, "Back to this week" returns.
7. Turn on airplane mode on the emulator and search again. Expect a "needs an internet connection" message. Plans still work.

## 6. Events: Budget
1. Budget → "QA Lisbon week". Expect the red "Over budget by EUR 5.00" warning and the 105% bar.
2. Add expense → Estimated, 50 EUR, category Food. Estimated spending and the category bars update.
3. Add expense → Actual, 20 **GBP**. The EUR totals don't change; GBP appears under "Other currencies (not converted)".
4. Add expense with **Choose photo** as the receipt → Save → open the expense → the receipt preview shows. Delete it (with confirmation).
5. Filter the history by Estimated / Actual and by category.
6. New budget of 100 EUR → add an actual of 85. Expect the "85% of the budget is spent" warning.
7. Edit budget, then delete budget (with confirmation).

## 7. Groups & Guides
1. Groups renders with My groups / Guides / Map. As admin you see Notifications and Guide administration.
2. Create a group (Public). Open it; expect "You are the owner".
3. Create a poll with 3 options and "Allow several choices" → vote for 2 → counts show → Change vote → Close poll.
4. Add meeting point → the coordinate fields start empty; invalid values are refused. Use e.g. 41.1414 / -8.6110. Open map → the flag is at that spot; tap it for details; switch to List.
5. New invitation (QR code) → note the code → Revoke it; the invitation then shows "Revoked".
6. Second account: Groups → Join with code → enter a valid code. Expect it joins (works even with camera permission denied). A revoked or expired code is refused.
7. Make the group Private, then have the second account ask to join a group they can find. As owner, accept or decline under "Requests to join"; the requester gets a notification.
8. Guide administration (admin) → Add guide (name, destination, data source required) → it's Pending and **not** in the public Guides tab → mark it Verified → it appears in Guides.
9. As the second account: open the guide → Request this guide → My guide requests → Edit / Cancel. As admin: Requests → Accept → Mark completed. The traveller can then **Write a review**, which only becomes public after admin "Publish".

## 8. Bookings (regression)
1. The Bookings tab shows "Your travel" and the calendar.
2. Create a trip plan / reservation from the existing screens, then check it appears in the calendar and in Journey.
3. Open the existing map view; tiles load.
4. Payments: Stripe test mode only (see Notes). Don't enter real card details.

## 9. Care (regression)
1. The Care tab shows the medical card and care plan to-dos.
2. Fill the medical card (blood type, one allergy), then reopen SOS: the saved details appear.
3. Add a medicine reminder; check it lists correctly.
4. Hospitals nearby / Uncle Iroh maps: they open as before (these use OpenStreetMap and were not changed).
5. Long-press Uncle Iroh to talk (needs the microphone; deny it to check the refusal path).
6. **Iroh online:** open Iroh. A new account is asked "Use Iroh online?".
   - Choose **Use online**; the header changes from "Offline mind" to "Online · Groq". Ask something free-form (e.g. "what should I pack for Lisbon in winter?"); you need internet.
   - In Iroh's settings, turn the online switch off; he goes back to "Offline mind".
   - With airplane mode on, he must say he can't reach the online brain rather than pretend.

## 10. Feedback & Support (regression)
1. The Reviews / Complaints / Follow-up tabs render.
2. Write a review draft; don't send anything external.
3. As admin, open quality management; tap any Retry button. It must not crash (fixed in this pass).

## 11. Traveller (standard user): what they can do and what must be refused
Sign in as **QA Member**. Each step says what must happen; a wrong result is a bug.

**Shell & Me**
1. Me: no "Admin / People on this phone" section, and no role controls.
2. Travel → Travelers & documents: an **empty** list. QA Admin's traveler "Amina QA", the passport and the companion must not appear.
3. Add your own traveler with the "Myself" template. It's Primary and 80% complete. Sign in as QA Admin: it is **not** in the admin's list.

**Documents & sharing**
4. Add a passport with a fake number. It works exactly as for the admin (masking, expiry, pages).
5. Shared with me: empty, until QA Admin shares a document with QA Member. Then it shows with its "Shared until" time and, if pages were included, "View pages".
6. Once QA Admin taps **Stop** on that share, it disappears from QA Member's "Shared with me".
7. Share your own document with QA Admin, then check that QA Admin sees it.

**Events**
8. Budget and Plans start **empty**: QA Admin's "QA Lisbon week" and "Cabo da Roca" must not be visible.
9. Create a budget and expenses. They don't appear for QA Admin.

**Groups: permissions**
10. Groups top bar: Notifications only. **No** "Guide administration".
11. My groups: you **don't** see QA Admin's private group "QA Private Hike" until you're invited.
12. Join it with an invitation code QA Admin creates. Then, in the group:
    - It reads "You are a member".
    - Polls are visible and you can vote while a poll is open.
    - There is **no** "Edit group", "Delete group", "Add meeting point", "Create a poll", "Invitations" section, or member-management menu.
    - "Leave group" is available; leaving asks for confirmation.
13. Join a **public** group QA Admin created. You become a member straight away. QA Admin gets a "New member" notification.
14. Ask to join a **private** group you can open: the button reads "Ask to join" and then "Withdraw request". QA Admin accepts or declines under "Requests to join". You get the decision as a notification.
15. Create your **own** group: now you're its owner, with all owner controls in that group only.

**Guides: permissions**
16. The Guides tab lists only guides QA Admin has marked **Verified**. Pending, suspended and unverified guides never appear.
17. Request a guide → My guide requests → Edit (while pending) → Cancel. Sending a second request to the same guide while one is open is refused.
18. You can't accept, complete or moderate anything. After QA Admin marks your request **completed**, "Write a review" appears; your review only shows on the guide's profile after QA Admin publishes it.

**Account deletion (destructive: use a throwaway account, not QA Member if you still need it)**
19. Create another account, join a group, receive a share, then Me → Delete account (password required). Sign in as QA Admin:
    - That person is gone from the group's members.
    - The share made to them is gone.
    - QA Admin's own data is untouched.

## 12. Without an account ("Continue offline")
1. From the sign-in screen, choose to use NOMAD without an account.
2. Journey, the tabs, SOS and the Kit work.
3. Travelers & documents, Events budgets and Groups data are stored under the offline user, separate from both accounts. Nothing from QA Admin or QA Member appears.
4. Sign in to an account afterwards. The offline data does **not** move into the account, and the account's data appears as before.

## Not to test / known limits
- OpenFreeMap: not used yet (blocked); the maps show OpenStreetMap tiles.
- Trip companion assignment: intentionally off.
- Translation: no screen uses it yet.
- Fixed: the Retry buttons on the Bookings payment admin pages and the offer picker no longer trip a debug assertion.
