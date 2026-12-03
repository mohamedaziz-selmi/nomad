import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../check_in.dart';
import '../data/appointments.dart';
import '../data/medicine_guard.dart';
import '../data/medicine_times.dart';
import '../data/card_translation.dart';
import '../data/care_models.dart';
import '../data/care_store.dart';
import '../data/incidents.dart';
import '../ui/appointments.dart';
import '../ui/doctor_card.dart';
import '../ui/first_aid.dart';
import '../ui/health_report.dart';
import '../ui/incident_screen.dart';
import 'iroh_interview.dart';
import 'guided_pages.dart';

/// What Iroh may do in Care, always for the signed-in person only.
List<AssistantTool> careAssistantTools(
  CareStore store, {
  void Function(String line)? speak,
  void Function(List<String> lines)? warm,
  CheckInService checkIn = const DeviceCheckIn(),
}) {
  CareRecord rec(AssistantContext c) => store.recordFor(c.session.userId);
  String? clean(Object? v) {
    final s = v == null ? '' : '$v'.trim();
    return s.isEmpty ? null : s;
  }

  String cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  T? named<T>(Iterable<T> items, String Function(T) name, Object? query) {
    final q = '${query ?? ''}'.trim().toLowerCase();
    if (q.isEmpty) return null;
    return items.where((i) => name(i).toLowerCase() == q).firstOrNull ??
        items.where((i) => name(i).toLowerCase().contains(q) || q.contains(name(i).toLowerCase())).firstOrNull;
  }

  Future<void> push(AssistantContext c, Widget page) =>
      Navigator.of(c.buildContext).push(MaterialPageRoute<void>(builder: (_) => page));

  return [
    AssistantTool(
      name: 'care_get_medical_card',
      description: "Reads the person's medical details: blood type, allergies (with severity), conditions, medicines (with last dose), note for a responder, emergency contacts, care plans, and what is still missing for an emergency.",
      run: (args, c) async {
        final r = rec(c);
        final last = [
          for (final m in r.medications)
            if (store.lastTaken(m.id) case final t?) '${m.name} last taken ${t.toIso8601String().substring(0, 16)}',
        ];
        return AssistantResult(
          [
            'Blood type: ${r.basics.bloodType ?? 'not added'}',
            'Allergies: ${r.allergies.isEmpty ? 'none listed' : r.allergies.map((a) => a.line).join(', ')}',
            'Conditions: ${r.conditions.isEmpty ? 'none listed' : r.conditions.map((x) => x.name).join(', ')}',
            'Medicines: ${r.medications.isEmpty ? 'none listed' : r.medications.map((m) => m.line).join('; ')}',
            if (last.isNotEmpty) 'Doses: ${last.join('; ')}',
            if (r.basics.notes case final n?) 'Note for a responder: $n',
            'Emergency contacts: ${r.contacts.isEmpty ? 'none' : r.contacts.map((x) => '${x.name}${x.primary ? ' (primary)' : ''} ${x.phone}').join('; ')}',
            'Care plans: ${r.plans.isEmpty ? 'none' : r.plans.map((p) => '${p.title} (${p.steps.length} steps, ${p.reviewed ? 'reviewed' : 'not reviewed'})').join('; ')}',
            'Ready for an emergency: ${r.readiness} of 3 (medical card, emergency contact, reviewed plan).',
            if (store.incidentsFor(c.session.userId).take(3).toList() case final recent when recent.isNotEmpty)
              'Recent health journal: ${recent.map((i) => '${i.title} (${i.happenedAt.toIso8601String().substring(0, 10)}, ${i.severity.label.toLowerCase()}, ${i.status.label.toLowerCase()})').join('; ')}',
          ].join('\n'),
        );
      },
    ),
    AssistantTool(
      name: 'care_set_blood_type',
      description: 'Sets the blood type on the medical card.',
      parameters: {
        'blood_type': {'type': 'string', 'enum': bloodTypes},
      },
      required: const ['blood_type'],
      confirm: (a) => 'Set your blood type to ${a['blood_type']}?',
      run: (args, c) async {
        final t = '${args['blood_type']}'.toUpperCase();
        if (!bloodTypes.contains(t)) return AssistantResult.failed('$t is not a blood type.');
        await store.saveBasics(c.session.userId, bloodType: t, notes: rec(c).basics.notes);
        return AssistantResult('Blood type set to $t.');
      },
    ),
    AssistantTool(
      name: 'care_add_allergy',
      description: 'Adds an allergy to the medical card, with how severe the reaction is.',
      parameters: {
        'name': {'type': 'string', 'description': 'What they are allergic to, e.g. "Penicillin".'},
        'severity': {
          'type': 'string',
          'enum': [for (final s in Severity.values) s.name],
          'description': 'Default moderate.',
        },
      },
      required: const ['name'],
      confirm: (a) =>
          'Add ${cap('${a['name']}')} (${Severity.parse(a['severity'])?.label.toLowerCase() ?? 'moderate'}) to your allergies?',
      run: (args, c) async {
        final name = clean(args['name']);
        if (name == null) return const AssistantResult.failed('Which allergy?');
        await store.saveItem(
          HealthItem(
            id: store.newId(),
            userId: c.session.userId,
            kind: HealthItemKind.allergy,
            name: cap(name),
            severity: Severity.parse(args['severity']) ?? Severity.moderate,
            createdAt: c.now,
          ),
        );
        return AssistantResult('Added the allergy ${cap(name)}.');
      },
    ),
    AssistantTool(
      name: 'care_add_condition',
      description: 'Adds a long-term condition to the medical card (e.g. asthma, diabetes).',
      parameters: {
        'name': {'type': 'string'},
      },
      required: const ['name'],
      confirm: (a) => 'Add ${cap('${a['name']}')} to your conditions?',
      run: (args, c) async {
        final name = clean(args['name']);
        if (name == null) return const AssistantResult.failed('Which condition?');
        await store.saveItem(
          HealthItem(
            id: store.newId(),
            userId: c.session.userId,
            kind: HealthItemKind.condition,
            name: cap(name),
            createdAt: c.now,
          ),
        );
        return AssistantResult('Added the condition ${cap(name)}.');
      },
    ),
    AssistantTool(
      name: 'care_remove_health_item',
      description: 'Removes an allergy or a condition from the medical card, by name.',
      parameters: {
        'name': {'type': 'string'},
      },
      required: const ['name'],
      confirm: (a) => 'Remove ${cap('${a['name']}')} from your medical card?',
      run: (args, c) async {
        final r = rec(c);
        final item = named([...r.allergies, ...r.conditions], (i) => i.name, args['name']);
        if (item == null) return AssistantResult.failed('"${args['name']}" is not on the medical card.');
        await store.deleteItem(item.id);
        return AssistantResult('Removed ${item.name}.');
      },
    ),
    AssistantTool(
      name: 'care_add_medicine',
      description: 'Adds a medicine the person takes.',
      parameters: {
        'name': {'type': 'string'},
        'dose': {'type': 'string', 'description': 'e.g. "100 µg, 2 puffs". Optional.'},
        'when': {
          'type': 'string',
          'description': 'How often or when, in words: e.g. "Twice a day", "Every 8 hours", "Every morning", "When needed". Optional.',
        },
        'reason': {'type': 'string', 'description': 'What it is for. Optional.'},
      },
      required: const ['name'],
      confirm: (a) => 'Add ${cap('${a['name']}')} to your medicines?',
      run: (args, c) async {
        final name = clean(args['name']);
        if (name == null) return const AssistantResult.failed('Which medicine?');
        final day = DateTime(c.now.year, c.now.month, c.now.day);
        final when = guessSchedule(clean(args['when']), start: day);
        // Before it joins the card: their allergies, and the same ingredient twice.
        final warnings = checkMedicine(name: name, card: rec(c));
        await store.saveMedication(
          Medication(
            id: store.newId(),
            userId: c.session.userId,
            name: cap(name),
            dose: clean(args['dose']),
            schedule: clean(args['when']),
            reason: clean(args['reason']),
            times: when.times,
            startDate: day,
            endDate: when.endDate,
            asNeeded: when.asNeeded,
            createdAt: c.now,
          ),
        );
        if (warnings.isEmpty) return AssistantResult('Added the medicine ${cap(name)}.');
        final said = warnings.map((w) => w.text).join(' ');
        return AssistantResult(
          'Added the medicine ${cap(name)}. Tell them this clearly, and to check with a pharmacist or doctor before taking it: $said',
          display: 'Added ${cap(name)}. $said Check with a pharmacist or doctor before taking it.',
        );
      },
    ),
    AssistantTool(
      name: 'care_remove_medicine',
      description: 'Removes a medicine from the list, by name.',
      parameters: {
        'name': {'type': 'string'},
      },
      required: const ['name'],
      confirm: (a) => 'Remove ${cap('${a['name']}')} from your medicines?',
      run: (args, c) async {
        final m = named(rec(c).medications, (m) => m.name, args['name']);
        if (m == null) return AssistantResult.failed('"${args['name']}" is not in the medicines.');
        await store.deleteMedication(m.id);
        return AssistantResult('Removed ${m.name}.');
      },
    ),
    AssistantTool(
      name: 'care_log_dose',
      description: 'Notes that the person just took one of their medicines (now).',
      parameters: {
        'medicine': {'type': 'string'},
      },
      required: const ['medicine'],
      confirm: (a) => 'Note that you took ${cap('${a['medicine']}')} now?',
      run: (args, c) async {
        final m = named(rec(c).medications, (m) => m.name, args['medicine']);
        if (m == null) {
          return AssistantResult.failed(
            '"${args['medicine']}" is not in the medicines yet; it can be added first with care_add_medicine.',
          );
        }
        await store.logDose(m, at: c.now);
        NomadHaptics.done();
        return AssistantResult('Noted: ${m.name} taken at ${hm(c.now)}.');
      },
    ),
    AssistantTool(
      name: 'care_add_contact',
      description: 'Adds an emergency contact (the primary one is called from the SOS screen).',
      parameters: {
        'name': {'type': 'string'},
        'phone': {'type': 'string', 'description': 'With country code.'},
        'relation': {'type': 'string', 'description': 'e.g. "Brother". Optional.'},
        'primary': {'type': 'boolean', 'description': 'Make them the primary contact.'},
      },
      required: const ['name', 'phone'],
      confirm: (a) =>
          'Add ${a['name']} (${a['phone']}) as an emergency contact${a['primary'] == true ? ', primary' : ''}?',
      run: (args, c) async {
        final name = clean(args['name']), phone = clean(args['phone']);
        if (name == null || phone == null) return const AssistantResult.failed('A contact needs a name and a phone.');
        if (!RegExp(r'^\+?[0-9][0-9 ().-]{5,19}$').hasMatch(phone)) {
          return AssistantResult.failed('"$phone" does not look like a phone number.');
        }
        await store.saveContact(
          CareContact(
            id: store.newId(),
            userId: c.session.userId,
            name: name,
            phone: phone,
            relation: clean(args['relation']),
            primary: args['primary'] == true,
            createdAt: c.now,
          ),
        );
        return AssistantResult('Added $name as an emergency contact.');
      },
    ),
    AssistantTool(
      name: 'care_walk_plan',
      description: 'Opens one of the person\'s care plans and walks them through it one step at a time, in large type.',
      parameters: {
        'title': {'type': 'string', 'description': 'Plan title; omit if they have only one.'},
      },
      run: (args, c) async {
        final plans = rec(c).plans;
        final p = plans.length == 1 && clean(args['title']) == null
            ? plans.single
            : named(plans, (p) => p.title, args['title']);
        if (p == null) {
          return AssistantResult.failed(
            plans.isEmpty ? 'There are no care plans yet.' : 'Which plan? ${plans.map((p) => p.title).join(', ')}.',
          );
        }
        await push(c, PlanWalkthroughPage(plan: p));
        return AssistantResult('Walked through "${p.title}".');
      },
    ),
    AssistantTool(
      name: 'care_breathing',
      description: 'Opens a guided breathing exercise (four slow rounds) to calm down.',
      run: (args, c) async {
        await push(c, BreathingPage(speak: speak, warm: warm));
        return const AssistantResult('Did the breathing exercise.');
      },
    ),
    AssistantTool(
      name: 'care_note_incident',
      description: 'Writes something that happened to their health (a fall, a fever, an allergic reaction…) in their health journal. Before calling it, ask what is still missing, one short question at a time, skipping anything they already said: what happened, when, how they feel, how bad (mild, moderate or severe), what was done, and how it is now (ongoing, being treated, resolved). Then call it with everything; the app shows a summary and asks them to confirm. Not for an emergency happening now: tell them to press SOS.',
      parameters: const {
        'what': {'type': 'string', 'description': 'In a few words: "Twisted ankle", "Fever".'},
        'when': {'type': 'string', 'description': 'YYYY-MM-DD HH:MM; leave out for now.'},
        'symptoms': {'type': 'string', 'description': 'How they feel, in their words.'},
        'severity': {
          'type': 'string',
          'enum': ['mild', 'moderate', 'severe'],
        },
        'treatment': {'type': 'string', 'description': 'What was done: medicine taken, where they were seen.'},
        'status': {
          'type': 'string',
          'enum': ['ongoing', 'treated', 'resolved'],
        },
        'place': {'type': 'string', 'description': 'Where it happened, if they said.'},
      },
      required: const ['what'],
      confirm: (a) {
        final parts = [
          'Save to your health journal: ${cap('${a['what'] ?? ''}')}',
          if (Severity.parse(a['severity']) case final s?) '(${s.label.toLowerCase()})',
          if (clean(a['symptoms']) case final s?) '· "$s"',
          if (clean(a['treatment']) case final t?) '· done: $t',
        ];
        return '${parts.join(' ')}?';
      },
      run: (args, c) async {
        final what = clean(args['what']);
        if (what == null) return const AssistantResult.failed('What happened?');
        final now = c.now;
        final when = DateTime.tryParse('${args['when'] ?? ''}'.replaceFirst(' ', 'T'));
        final i = Incident(
          id: store.newId(),
          userId: c.session.userId,
          title: cap(what),
          happenedAt: when != null && !when.isAfter(now) ? when : now,
          symptoms: clean(args['symptoms']),
          severity: Severity.parse(args['severity']) ?? Severity.mild,
          treatment: clean(args['treatment']),
          status: IncidentStatus.parse(args['status']),
          place: clean(args['place']) ?? ShellHost.maybeOf(c.buildContext)?.whereabouts.countryName,
          createdAt: now,
          updatedAt: now,
        );
        await store.saveIncident(i);
        final risk = assessIncident(i, rec(c));
        return AssistantResult(
          [
            'Saved in the health journal: ${i.title}. Photos can be added in Care, Health journal.',
            if (risk.risk == IncidentRisk.urgent)
              'Warning signs in what they said (${risk.reasons.join(', ')}): tell them to press SOS or call the emergency number now.',
            if (risk.risk == IncidentRisk.watch) 'Suggest a pharmacist or doctor if it gets worse.',
          ].join(' '),
          display: 'Saved in your health journal: ${i.title}',
        );
      },
    ),
    AssistantTool(
      name: 'care_open_incident',
      description: 'Opens the health journal form for them to fill in or check (with photos): a new entry, pre-filled with what they said, or their latest one. Use when they want to add a photo, change an entry, or fill it in themselves.',
      parameters: const {
        'what': {'type': 'string', 'description': 'For a new entry: what happened, in a few words.'},
        'latest': {'type': 'boolean', 'description': 'Open their latest entry instead of a new one.'},
      },
      run: (args, c) async {
        final now = c.now;
        final latest = args['latest'] == true ? store.incidentsFor(c.session.userId).firstOrNull : null;
        final draft = latest == null
            ? Incident(
                id: store.newId(),
                userId: c.session.userId,
                title: cap(clean(args['what']) ?? ''),
                happenedAt: now,
                place: ShellHost.maybeOf(c.buildContext)?.whereabouts.countryName,
                createdAt: now,
                updatedAt: now,
              )
            : null;
        await openIncident(c.buildContext, store: store, userId: c.session.userId, existing: latest, draft: draft);
        final saved = store.incidentById(latest?.id ?? draft!.id);
        if (saved == null) return const AssistantResult('The form was closed without saving.');
        final risk = assessIncident(saved, rec(c));
        return AssistantResult(
          [
            'Saved in the health journal: ${saved.title}.',
            if (risk.risk == IncidentRisk.urgent)
              'Warning signs (${risk.reasons.join(', ')}): tell them to press SOS or call the emergency number now.',
          ].join(' '),
        );
      },
    ),
    AssistantTool(
      name: 'care_health_report',
      description: 'Makes a PDF report for a doctor (the medical card and health journal entries, with photos), saves it to Downloads and opens it. Use when the person wants to show or send a doctor what happened.',
      parameters: const {
        'which': {
          'type': 'string',
          'enum': ['latest', 'all'],
          'description': 'The latest journal entry only, or the whole journal. Default: all.',
        },
      },
      run: (args, c) async {
        final all = store.incidentsFor(c.session.userId);
        final incidents = args['which'] == 'latest' ? all.take(1).toList() : all;
        final pdf = await buildHealthReport(
          store: store,
          userId: c.session.userId,
          incidents: incidents,
          now: c.now,
          name: c.session.offline ? null : c.session.displayName,
        );
        final where = await saveHealthReport(pdf, c.now);
        if (where == null) return const AssistantResult.failed('The phone did not let NOMAD save the report.');
        return AssistantResult(
          'Saved the report (medical card${incidents.isEmpty ? '' : ' and ${incidents.length} journal ${incidents.length == 1 ? 'entry' : 'entries'}'}) to $where and opened it.',
        );
      },
    ),
    AssistantTool(
      name: 'care_add_appointment',
      description: 'Saves a medical appointment (doctor, dentist, vaccination, test) with reminders the day before and an hour before. Ask for the day and the time if they did not say them.',
      parameters: const {
        'title': {'type': 'string', 'description': 'What for: "Dentist", "Blood test".'},
        'date': {'type': 'string', 'description': 'The day, as YYYY-MM-DD.'},
        'time': {'type': 'string', 'description': 'The time, 24 h, as HH:MM.'},
        'doctor': {'type': 'string', 'description': 'Who with. Optional.'},
        'place': {'type': 'string', 'description': 'Where. Optional.'},
        'notes': {'type': 'string', 'description': 'What to bring or ask. Optional.'},
      },
      required: const ['title', 'date', 'time'],
      confirm: (a) => 'Save the appointment "${cap('${a['title']}')}" on ${a['date']} at ${a['time']}?',
      run: (args, c) async {
        final title = clean(args['title']);
        final day = DateTime.tryParse('${args['date']}');
        final time = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch('${args['time']}'.trim());
        if (title == null) return const AssistantResult.failed('What is the appointment for?');
        if (day == null || time == null) return const AssistantResult.failed('Which day and what time?');
        final at = DateTime(day.year, day.month, day.day, int.parse(time[1]!), int.parse(time[2]!));
        await store.saveAppointment(
          Appointment(
            id: store.newId(),
            userId: c.session.userId,
            title: cap(title),
            at: at,
            doctor: clean(args['doctor']),
            place: clean(args['place']),
            notes: clean(args['notes']),
            createdAt: c.now,
          ),
        );
        return AssistantResult(
          'Saved the appointment ${cap(title)}: ${appointmentWhen(at, c.now)}. They are reminded the day before and an hour before.',
          display: 'Appointment saved: ${cap(title)}, ${appointmentWhen(at, c.now)}',
        );
      },
    ),
    AssistantTool(
      name: 'care_appointments',
      description: 'Reads the medical appointments to come (and shows the list). Use for "when is my dentist", "what appointments do I have".',
      run: (args, c) async {
        final coming = store.appointmentsFor(c.session.userId).where((a) => !a.isPast(c.now)).toList();
        if (coming.isEmpty) return const AssistantResult('No medical appointment is planned.');
        return AssistantResult(
          'Appointments to come: ${coming.map((a) => '${a.title}, ${appointmentLine(a, c.now)}${a.notes == null ? '' : ' (${a.notes})'}').join('; ')}.',
        );
      },
    ),
    AssistantTool(
      name: 'care_first_aid',
      description: 'Opens step-by-step first aid, read aloud: CPR (with a 110-a-minute beat), choking, heavy bleeding, burns, severe allergic reaction, or someone unresponsive but breathing. Use when they ask how to help someone or what to do. For an emergency happening now, also tell them to call the emergency number.',
      parameters: const {
        'topic': {
          'type': 'string',
          'enum': ['cpr', 'choking', 'bleeding', 'burn', 'allergy', 'unconscious'],
          'description': 'Leave out to show the list.',
        },
      },
      run: (args, c) async {
        final guide = FirstAidGuide.byId(args['topic'] as String?);
        await push(c, guide == null ? FirstAidScreen(speak: speak) : FirstAidGuidePage(guide: guide, speak: speak));
        return AssistantResult(
          guide == null ? 'Showed the first-aid guides.' : 'Showed the first-aid steps for ${guide.title}.',
        );
      },
    ),
    AssistantTool(
      name: 'care_check_in',
      description: 'Starts a safety check-in: the person says when they will be back; if they do not confirm they are safe by then, their emergency contact is texted where they last were. Use for "I am going hiking, back in 3 hours", "check on me in an hour".',
      parameters: const {
        'minutes': {'type': 'integer', 'description': 'Minutes from now until they should be back (15 to 720).'},
        'note': {'type': 'string', 'description': 'Where they are going or what they are doing. Optional.'},
      },
      required: const ['minutes'],
      confirm: (a) {
        final m = (a['minutes'] as num?)?.toInt() ?? 0;
        final back = m >= 60 ? '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'}' : '$m min';
        return 'Start a safety check-in for $back? If you do not tap "I\'m safe" by then, your emergency contact is texted.';
      },
      run: (args, c) async {
        final minutes = ((args['minutes'] as num?)?.toInt() ?? 0).clamp(15, 720);
        final problem = await startCheckIn(
          service: checkIn,
          card: rec(c),
          session: c.session,
          after: Duration(minutes: minutes),
          now: c.now,
          note: clean(args['note']),
          host: ShellHost.maybeOf(c.buildContext),
        );
        if (problem != null) return AssistantResult.failed(problem);
        final back = c.now.add(Duration(minutes: minutes));
        return AssistantResult(
          'Safety check-in started: the phone asks at ${hm(back)}. They tap "I\'m safe" in the notification, in Care, or tell you.',
          display: 'Safety check-in started: back by ${hm(back)}',
        );
      },
    ),
    AssistantTool(
      name: 'care_check_in_safe',
      description: 'Ends the safety check-in: the person says they are back or safe. Nothing is sent.',
      run: (args, c) async {
        if (await checkIn.current() == null) return const AssistantResult('There was no safety check-in running.');
        await checkIn.safe();
        return const AssistantResult(
          'Safety check-in ended: nobody is texted.',
          display: 'You are safe: check-in ended',
        );
      },
    ),
    AssistantTool(
      name: 'care_fill_card',
      description: 'Opens the medical card interview: Iroh asks, one question at a time, for the blood type, allergies (and how severe), conditions, medicines, an emergency contact and a note, saving each answer. Use when the person wants help filling in or completing their medical card or profile.',
      run: (args, c) async {
        await IrohInterview.open(c.buildContext, store: store, userId: c.session.userId);
        final r = rec(c);
        return AssistantResult(
          r.isEmpty ? 'The card interview was closed; nothing was added.' : 'Went through the medical card together.',
        );
      },
    ),
    AssistantTool(
      name: 'care_show_doctor_card',
      description: 'Shows the medical card in large type, for a doctor or pharmacist to read; in another language too when it was prepared (care_translate_card).',
      parameters: const {
        'language': {
          'type': 'string',
          'description': 'Optional, e.g. "Portuguese": shows that translation if prepared.',
        },
      },
      run: (args, c) async {
        final name = c.session.offline ? null : c.session.displayName;
        final mine = store.translationsFor(c.session.userId);
        final asked = CardLanguage.named(args['language'] as String?);
        final t = asked == null ? mine.firstOrNull : store.translation(c.session.userId, asked.code);
        await Navigator.of(c.buildContext).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => DoctorCard(record: rec(c), name: name, translation: t),
          ),
        );
        if (asked != null && t == null) {
          return AssistantResult(
            'Showed the medical card; it is not prepared in ${asked.english} yet (care_translate_card).',
          );
        }
        return AssistantResult(
          t == null ? 'Showed the medical card.' : 'Showed the medical card in ${t.language.english}.',
        );
      },
    ),
  ];
}
