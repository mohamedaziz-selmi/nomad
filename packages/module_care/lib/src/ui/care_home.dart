import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../care_carry.dart';
import '../data/care_models.dart';
import '../data/care_store.dart';
import '../data/incidents.dart';
import '../medical_lock.dart';
import '../iroh/iroh_interview.dart';
import '../iroh/iroh_widgets.dart';
import 'care_sheets.dart';
import '../check_in.dart';
import '../data/appointments.dart';
import 'appointments.dart';
import 'care_home_parts.dart';
import 'care_motion.dart';
import 'care_records.dart';
import 'care_widgets.dart';
import 'doctor_card.dart';
import 'first_aid.dart';
import 'incident_screen.dart';
import 'medical_card_screen.dart';
import 'plan_screen.dart';

/// Care tab root, for whoever is signed in: readiness for an emergency, what
/// matters today, the things to do in a hurry as tiles, then one card per
/// kind of record (each opens its own page).
class CareHome extends StatelessWidget {
  const CareHome({
    super.key,
    required this.store,
    required this.session,
    this.clock = DateTime.now,
    this.onIroh,
    this.onReadPrescription,
    this.onCardAbroad,
    this.onLockScreen,
    this.lockScreenState,
    this.changes,
    this.lock,
    this.speak,
    this.checkIn = const DeviceCheckIn(),
  });

  /// Reads a line in Iroh's voice (first aid); null: silent.
  final void Function(String line)? speak;

  /// The safety check-in's phone side.
  final CheckInService checkIn;

  final CareStore store;

  /// Opens Uncle Iroh (null: no assistant, e.g. in tests).
  final void Function(BuildContext context)? onIroh;

  /// Opens the prescription reader (null: none, e.g. in tests).
  final void Function(BuildContext context)? onReadPrescription;

  /// Opens "your card in another language" (null: none).
  final void Function(BuildContext context)? onCardAbroad;

  /// Opens "on your lock screen" (null: none).
  final void Function(BuildContext context)? onLockScreen;

  /// Null: not on the lock screen; true: up to date; false: out of date.
  final bool? Function(String userId)? lockScreenState;

  /// What else the rows read ([lockScreenState]: Iroh's settings): redrawn when it changes.
  final Listenable? changes;

  /// The fingerprint before medical details (null: no lock, e.g. in tests).
  final MedicalLock? lock;
  final ValueListenable<NomadSession?> session;
  final DateTime Function() clock;

  /// The pictures over Care: Iroh's calm, and Appa resting. Night ones first in the dark theme;
  /// the tea fields come later (the Iroh card below starts with them).
  static List<NomadSlide> slides(Brightness brightness) {
    const fields = NomadSlide(
      'assets/iroh/iroh-tea-fields.webp',
      package: 'module_care',
      wide: true,
      focus: Alignment(-0.06, 0),
      about: 'Uncle Iroh in the tea fields',
    );
    const meditate = NomadSlide(
      'assets/iroh/iroh-meditate.webp',
      package: 'module_care',
      focus: Alignment(0, 0.1),
      about: 'Iroh meditating over a cup of tea',
    );
    const cake = NomadSlide(
      'assets/iroh/iroh-tea-cake.webp',
      package: 'module_care',
      focus: Alignment(0, -0.1),
      about: 'Iroh with tea and cake',
    );
    const mooncake = NomadSlide(
      'assets/iroh/iroh-mooncake.webp',
      package: 'module_care',
      wide: true,
      focus: Alignment(-0.35, 0),
      about: 'Iroh laughing, holding up a mooncake',
    );
    const lantern = NomadSlide(
      'assets/iroh/iroh-lantern.webp',
      package: 'module_care',
      focus: Alignment(0, 0.15),
      about: 'Iroh with a lantern at night',
    );
    const restDay = NomadSlide(
      'assets/art/appa-rest-day.webp',
      package: 'nomad_ui',
      focus: Alignment(0, 0.14),
      about: 'Appa resting in a meadow',
    );
    const restNight = NomadSlide(
      'assets/art/appa-rest-night.webp',
      package: 'nomad_ui',
      focus: Alignment(0, 0.08),
      about: 'Appa resting under the moon',
    );
    const sky = NomadSlide(
      'assets/art/aang-katara-sky.webp',
      package: 'nomad_ui',
      focus: Alignment(0, 0.32),
      about: 'Aang and Katara watching the sky',
    );
    return brightness == Brightness.dark
        ? const [lantern, restNight, meditate, fields, mooncake, cake]
        : const [meditate, restDay, cake, fields, mooncake, sky];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final layout = NomadLayout.of(context);
    final m = layout.screenMargin;
    final mq = MediaQuery.of(context);
    // Like Journey: no art with very large text or on short screens.
    final hero = layout.heroHeight > 0 ? (mq.size.height * 0.46).clamp(260.0, 440.0) : 0.0;
    // Dense list: the Kit tag tucks into the bar instead of covering rows.
    return DockKit(
      child: Material(
        color: c.surfaceGround,
        child: ListenableBuilder(
          listenable: Listenable.merge([store, session, ?changes, ?lock]),
          builder: (context, _) {
            final s = session.value;
            final kicker = s == null || s.offline
                ? 'Medical assistance · on this phone'
                : 'Medical assistance · ${s.displayName}';
            return CustomScrollView(
              slivers: [
                if (hero > 0) ...[
                  SliverToBoxAdapter(
                    child: NomadHeroSlides(slides: slides(Theme.of(context).brightness), height: hero),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(m, 0, m, 12),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          NomadText(kicker, spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
                          const SizedBox(height: 6),
                          Semantics(header: true, child: const NomadText('Care', spec: NomadTypeTokens.displayM)),
                        ],
                      ),
                    ),
                  ),
                ] else
                  NomadSliverAppBar(kicker: kicker, title: 'Care'),
                if (s == null)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: m),
                    sliver: const SliverToBoxAdapter(
                      child: NomadEmptyState(title: 'Signed out', message: 'Sign in to see your medical details.'),
                    ),
                  )
                else if (lock case final l? when l.locked)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
                    sliver: SliverList.list(children: _locked(context, l)),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
                    sliver: SliverList.list(children: _body(context, s, store.recordFor(s.userId))),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Locked: what helps without medical details (Iroh, first aid, help nearby), and the way in.
  List<Widget> _locked(BuildContext context, MedicalLock l) {
    final c = context.nomadColors;
    final host = ShellHost.maybeOf(context);
    return [
      NomadCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const NomadText('Your medical details are locked', spec: NomadTypeTokens.titleM),
            const SizedBox(height: 4),
            NomadText(
              'Your fingerprint, face or phone PIN opens them. The red SOS key and your lock-screen card never ask: they are for emergencies.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
            if (l.problem case final p?) ...[
              const SizedBox(height: 10),
              NomadNotice("The phone's lock didn't open: $p", problem: true),
            ],
            const SizedBox(height: 12),
            NomadButton(label: 'Unlock', expand: true, onPressed: () => unawaited(l.unlock())),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (onIroh != null) IrohCard(onTap: () => onIroh!(context)),
      const SizedBox(height: 16),
      CareTiles(
        tiles: [
          CareTile(
            icon: Icons.emergency_outlined,
            tone: CareTone.fire,
            label: 'First aid',
            caption: 'CPR, choking, bleeding',
            onTap: () => unawaited(
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FirstAidScreen(speak: speak))),
            ),
          ),
          if (host != null) ...[
            CareTile(
              icon: Icons.local_hospital_outlined,
              tone: CareTone.water,
              label: 'Hospitals',
              caption: 'Nearest, in your maps',
              onTap: () => unawaited(host.openMap('hospital')),
            ),
            CareTile(
              icon: Icons.spa_outlined,
              tone: CareTone.earth,
              label: 'Pharmacies',
              caption: 'Nearest, in your maps',
              onTap: () => unawaited(host.openMap('pharmacy')),
            ),
          ],
        ],
      ),
    ];
  }

  /// One kind of record on its page, read fresh from the store: each thing
  /// drawn as what it is (see `care_records.dart`), arriving one after another.
  List<Widget> _rows(BuildContext context, NomadSession s, CareSection section) {
    final userId = s.userId;
    final name = s.offline ? null : s.displayName;
    final r = store.recordFor(userId);
    final now = clock();
    void push(Widget page) => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)));
    void card() => push(MedicalCardScreen(store: store, userId: userId));
    List<Widget> arriving(List<Widget> children) => [
      for (final (i, w) in children.indexed) Arrive(key: ValueKey('${section.name}-$i'), index: i, child: w),
    ];
    switch (section) {
      case CareSection.card:
        return arriving([
          VitalsBoard(record: r, onTap: card),
          CareActionCard(
            icon: Icons.forum_outlined,
            tone: CareTone.earth,
            title: 'Fill it in with Iroh',
            value: r.isEmpty ? 'A few questions, one at a time' : 'He asks about what is missing',
            onTap: () => unawaited(
              IrohInterview.open(context, store: store, userId: userId, onReadPrescription: onReadPrescription),
            ),
          ),
          if (onLockScreen != null)
            CareActionCard(
              icon: Icons.screen_lock_portrait_outlined,
              tone: CareTone.water,
              title: 'On your lock screen',
              value: switch (lockScreenState?.call(userId)) {
                null => 'For a paramedic, without unlocking',
                true => 'Set',
                false => 'Out of date: update it',
              },
              attention: lockScreenState?.call(userId) == false,
              onTap: () => onLockScreen!(context),
            ),
          if (onCardAbroad != null)
            CareActionCard(
              icon: Icons.translate_outlined,
              tone: CareTone.spirit,
              title: 'In another language',
              value: switch (store.translationsFor(userId)) {
                [] => 'For a doctor abroad',
                final ts => '${ts.map((t) => t.language.native).join(', ')} · ready',
              },
              onTap: () => onCardAbroad!(context),
            ),
          if (ShellHost.maybeOf(context) != null) _CarryCard(ref: CareCarry.cardRef(userId)),
          CareAddButton(label: 'Edit the medical card', tone: CareTone.fire, icon: Icons.edit_outlined, onTap: card),
        ]);
      case CareSection.contacts:
        void contact([CareContact? existing]) =>
            unawaited(showContactSheet(context, store: store, userId: userId, existing: existing));
        return arriving([
          if (r.contacts.isEmpty)
            const CareEmpty(
              icon: Icons.diversity_1_outlined,
              tone: CareTone.water,
              text: 'Nobody yet. The SOS screen can call and text your primary contact.',
            ),
          for (final x in r.contacts)
            ContactCard(
              contact: x,
              onTap: () => contact(x),
              extra: CarryChip(ref: CareCarry.contactRef(x), tone: CareTone.water, what: x.name),
            ),
          CareAddButton(label: 'Add a contact', tone: CareTone.water, onTap: contact),
        ]);
      case CareSection.medicines:
        void medicine([Medication? existing]) =>
            unawaited(showMedicationSheet(context, store: store, userId: userId, existing: existing));
        return arriving([
          if (r.medications.isEmpty)
            const CareEmpty(
              icon: Icons.medication_liquid_outlined,
              tone: CareTone.tea,
              text: 'None listed. What you take, so a doctor abroad knows.',
            ),
          for (final x in r.medications)
            MedicineCard(
              medicine: x,
              takenToday: store.takenOn(x.id, now),
              now: now,
              extra: CarryChip(ref: CareCarry.refFor(x), what: x.name),
              onTap: () => medicine(x),
              onTaken: !x.asNeeded && x.activeOn(now) && store.takenOn(x.id, now) < x.times.length
                  ? () {
                      NomadHaptics.done();
                      unawaited(store.logDose(x, at: clock()));
                    }
                  : null,
            ),
          CareAddButton(label: 'Add a medicine', tone: CareTone.tea, onTap: medicine),
          if (onReadPrescription != null)
            CareAddButton(
              label: 'Read a prescription',
              tone: CareTone.tea,
              icon: Icons.document_scanner_outlined,
              onTap: () => onReadPrescription!(context),
            ),
        ]);
      case CareSection.plans:
        void plan([String? id]) => push(PlanScreen(store: store, userId: userId, planId: id));
        return arriving([
          if (r.plans.isEmpty)
            const CareEmpty(
              icon: Icons.route_outlined,
              tone: CareTone.earth,
              text: 'What to do if something specific happens, step by step.',
            ),
          for (final p in r.plans) PlanCard(plan: p, now: now, onTap: () => plan(p.id)),
          CareAddButton(label: 'Write a plan', tone: CareTone.earth, onTap: plan),
        ]);
      case CareSection.appointments:
        final all = store.appointmentsFor(userId);
        final coming = all.where((a) => !a.isPast(now)).toList();
        final past = all.where((a) => a.isPast(now)).toList().reversed.toList();
        void appointment([Appointment? existing]) =>
            unawaited(showAppointmentSheet(context, store: store, userId: userId, existing: existing, clock: clock));
        return arriving([
          if (coming.isEmpty)
            const CareEmpty(
              icon: Icons.calendar_month_outlined,
              tone: CareTone.air,
              text: 'Nothing planned. A doctor, a dentist, a vaccination: reminded the day before.',
            ),
          for (final a in coming) AppointmentCard(appointment: a, now: now, onTap: () => appointment(a)),
          CareAddButton(label: 'Add an appointment', tone: CareTone.air, onTap: appointment),
          if (past.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 8),
              child: NomadText('Past', spec: NomadTypeTokens.labelKicker, color: context.nomadColors.inkTertiary),
            ),
          for (final a in past) AppointmentCard(appointment: a, now: now, onTap: () => appointment(a)),
        ]);
      case CareSection.journal:
        final journal = store.incidentsFor(userId);
        void incident([Incident? existing]) =>
            unawaited(openIncident(context, store: store, userId: userId, existing: existing, name: name));
        return arriving([
          if (journal.isEmpty)
            const CareEmpty(
              icon: Icons.auto_stories_outlined,
              tone: CareTone.spirit,
              text: 'A fall, a fever, a reaction: what happened, when, where, what was done. For a doctor later.',
            ),
          CareAddButton(label: 'Note something that happened', tone: CareTone.spirit, onTap: incident),
          for (final (n, i) in journal.indexed)
            JournalEntry(
              incident: i,
              when: incidentWhen(i.happenedAt, now),
              photos: store.photoIds(i.id).length,
              first: n == 0,
              last: n == journal.length - 1,
              onTap: () => incident(i),
            ),
          if (journal.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ReportButton(
                store: store,
                userId: userId,
                name: name,
                label: 'Report for a doctor (PDF)',
                incidents: () => store.incidentsFor(userId),
              ),
            ),
        ]);
    }
  }

  List<Widget> _body(BuildContext context, NomadSession s, CareRecord r) {
    final userId = s.userId;
    final name = s.offline ? null : s.displayName;
    final c = context.nomadColors;
    final now = clock();
    final host = ShellHost.maybeOf(context);
    void push(Widget page) => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)));
    void open(CareSection section) => push(
      CareSectionPage(
        title: section.title,
        about: section.about,
        listenable: Listenable.merge([store, session, ?changes]),
        rows: (context) => session.value?.userId == userId ? _rows(context, s, section) : const [],
      ),
    );
    void safety() => unawaited(showCheckInSheet(context, store: store, session: s, service: checkIn));
    void contact([CareContact? existing]) =>
        unawaited(showContactSheet(context, store: store, userId: userId, existing: existing));
    void medicine() => unawaited(showMedicationSheet(context, store: store, userId: userId));
    void plan([String? id]) => push(PlanScreen(store: store, userId: userId, planId: id));
    void appointment([Appointment? existing]) =>
        unawaited(showAppointmentSheet(context, store: store, userId: userId, existing: existing, clock: clock));

    final journal = store.incidentsFor(userId);
    final coming = store.appointmentsFor(userId).where((a) => !a.isPast(now)).toList();
    final doses = dosesDue(r.medications, now, (id) => store.takenOn(id, now));
    final soon = coming.where((a) => a.at.difference(now) < const Duration(hours: 36)).firstOrNull;

    return [
      ReadinessCard(
        record: r,
        now: now,
        onCard: () => push(MedicalCardScreen(store: store, userId: userId)),
        onContact: () => r.primaryContact == null ? contact() : contact(r.primaryContact),
        onPlan: () {
          final next = r.emergencyPlan ?? r.plans.where((p) => !p.reviewed).firstOrNull;
          plan(next?.id);
        },
      ),
      CareToday(
        doses: doses,
        appointment: soon,
        now: now,
        checkIn: checkIn,
        onTaken: (m) {
          NomadHaptics.done();
          unawaited(store.logDose(m, at: clock()));
        },
        onAppointment: appointment,
        onCheckIn: safety,
      ),
      const SizedBox(height: 12),
      if (onIroh != null) IrohCard(onTap: () => onIroh!(context)),
      const SizedBox(height: 20),
      NomadText('In a hurry', spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
      const SizedBox(height: 10),
      CareTiles(
        tiles: [
          CareTile(
            icon: Icons.shield_moon_outlined,
            tone: CareTone.tea,
            label: 'Safety check-in',
            caption: 'Not back in time? Your contact is texted',
            onTap: safety,
          ),
          CareTile(
            icon: Icons.emergency_outlined,
            tone: CareTone.fire,
            label: 'First aid',
            caption: 'CPR with the beat, choking, bleeding',
            onTap: () => push(FirstAidScreen(card: r, speak: speak)),
          ),
          if (host != null) ...[
            CareTile(
              icon: Icons.local_hospital_outlined,
              tone: CareTone.water,
              label: 'Hospitals',
              caption: 'Nearest, in your maps',
              onTap: () => unawaited(host.openMap('hospital')),
            ),
            CareTile(
              icon: Icons.spa_outlined,
              tone: CareTone.earth,
              label: 'Pharmacies',
              caption: 'Nearest, in your maps',
              onTap: () => unawaited(host.openMap('pharmacy')),
            ),
          ],
          CareTile(
            icon: Icons.translate_outlined,
            tone: CareTone.spirit,
            label: 'Doctor card',
            caption: 'Show your card to a doctor',
            onTap: () => unawaited(
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) =>
                      DoctorCard(record: r, name: name, translation: store.translationsFor(userId).firstOrNull),
                ),
              ),
            ),
          ),
          CareTile(
            icon: Icons.event_available_outlined,
            tone: CareTone.air,
            label: 'New appointment',
            caption: 'Doctor, dentist, vaccine',
            onTap: appointment,
          ),
        ],
      ),
      const SizedBox(height: 24),
      NomadText('Your health', spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
      const SizedBox(height: 10),
      CareRecordCard(
        icon: Icons.bloodtype_outlined,
        tone: CareTone.fire,
        title: CareSection.card.title,
        summary: r.isEmpty
            ? 'Blood type, allergies, conditions: what a doctor needs first'
            : [
                r.basics.bloodType ?? 'Blood type not added',
                if (r.allergies.isNotEmpty) CareFormat.count(r.allergies.length, 'allergy', 'allergies'),
                if (r.conditions.isNotEmpty) CareFormat.count(r.conditions.length, 'condition'),
              ].join(' · '),
        missing: r.basics.bloodType == null,
        onTap: () => open(CareSection.card),
      ),
      CareRecordCard(
        icon: Icons.medication_liquid_outlined,
        tone: CareTone.tea,
        title: CareSection.medicines.title,
        summary: r.medications.isEmpty
            ? 'What you take, so a doctor abroad knows'
            : [
                CareFormat.count(r.medications.length, 'medicine'),
                if (doses.firstOrNull case final d?) 'next: ${d.medication.name} at ${d.time}',
              ].join(' · '),
        onTap: () => open(CareSection.medicines),
        addLabel: 'Add a medicine',
        onAdd: medicine,
      ),
      CareRecordCard(
        icon: Icons.diversity_1_outlined,
        tone: CareTone.water,
        title: CareSection.contacts.title,
        summary: switch (r.primaryContact) {
          null => 'Nobody yet: the SOS screen calls and texts them',
          final x => [x.name, x.phone, if (r.contacts.length > 1) '+${r.contacts.length - 1} more'].join(' · '),
        },
        missing: r.primaryContact == null,
        onTap: () => open(CareSection.contacts),
        addLabel: 'Add a contact',
        onAdd: contact,
      ),
      CareRecordCard(
        icon: Icons.route_outlined,
        tone: CareTone.earth,
        title: CareSection.plans.title,
        summary: r.plans.isEmpty
            ? 'What to do if something specific happens, step by step'
            : [
                CareFormat.count(r.plans.length, 'plan'),
                if (r.plans.where((p) => !p.reviewed).length case final n when n > 0) '$n to review',
              ].join(' · '),
        onTap: () => open(CareSection.plans),
        addLabel: 'Write a plan',
        onAdd: plan,
      ),
      CareRecordCard(
        icon: Icons.calendar_month_outlined,
        tone: CareTone.air,
        title: CareSection.appointments.title,
        summary: switch (coming.firstOrNull) {
          null => 'Nothing planned',
          final a => [
            'Next: ${a.title}, ${appointmentWhen(a.at, now)}',
            if (coming.length > 1) '+${coming.length - 1} more',
          ].join(' · '),
        },
        onTap: () => open(CareSection.appointments),
        addLabel: 'Add an appointment',
        onAdd: appointment,
      ),
      CareRecordCard(
        icon: Icons.auto_stories_outlined,
        tone: CareTone.spirit,
        title: CareSection.journal.title,
        summary: switch (journal.firstOrNull) {
          null => 'A fall, a fever, a reaction: noted for a doctor later',
          final i => [
            CareFormat.count(journal.length, 'entry', 'entries'),
            'last: ${i.title}, ${incidentWhen(i.happenedAt, now)}',
          ].join(' · '),
        },
        onTap: () => open(CareSection.journal),
        addLabel: 'Note something that happened',
        onAdd: () => unawaited(openIncident(context, store: store, userId: userId, name: name)),
      ),
      if (lock case final l?)
        NomadSection(
          title: 'Privacy',
          children: [
            NomadLinkRow(
              title: 'Fingerprint lock',
              value: !l.enabled
                  ? 'Off · anyone holding the unlocked phone sees them'
                  : !l.phoneSecure
                  ? 'Waiting · set a screen lock (PIN, fingerprint) on this phone to use it'
                  : 'On · asked before your medical details, and once per conversation with Iroh',
              onTap: () => unawaited(l.setEnabled(!l.enabled)),
            ),
          ],
        ),
      const SizedBox(height: 20),
      NomadText(
        'Care keeps your medical details on this phone, encrypted, under your account only. Nothing is sent anywhere.',
        spec: NomadTypeTokens.bodyS,
        color: c.inkTertiary,
      ),
    ];
  }
}

/// "The doctor card in your Kit": one tap from any screen, offline.
class _CarryCard extends StatelessWidget {
  const _CarryCard({required this.ref});

  final CarryRef ref;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final tone = CareTone.spirit.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: Color.alphaBlend(tone.withValues(alpha: 0.05), c.surfaceCard),
          borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
          border: Border.all(color: tone.withValues(alpha: 0.32)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, color: tone.withValues(alpha: 0.16)),
              child: Icon(Icons.luggage_outlined, size: 21, color: tone),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const NomadText('Doctor card in your Kit', spec: NomadTypeTokens.titleM),
                  NomadText('One tap from any screen, offline', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                ],
              ),
            ),
            const SizedBox(width: 8),
            CarryChip(ref: ref, tone: CareTone.spirit, what: 'Doctor card'),
          ],
        ),
      ),
    );
  }
}
