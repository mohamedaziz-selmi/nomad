import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';

import '../journey/carry_lookup.dart';
import '../plan/plan_store.dart';
import '../services/emergency_numbers.dart';
import '../services/device_bridge.dart';

/// What the assistant may do in the shell: the person's own Journey stops,
/// the Kit's contents, settings, and getting around. Nothing here reaches a
/// teammate's module: their data is never read or changed.
List<AssistantTool> shellAssistantTools({
  required PlanStore plan,
  required AppSettings settings,
  required CarryStore kit,
  required CarryLookup lookup,
  required ShellHost Function() host,
}) {
  String two(int n) => n.toString().padLeft(2, '0');
  String day(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
  String time(TimeOfDay t) => '${two(t.hour)}:${two(t.minute)}';
  String describe(PlanStop s) => [
    s.title,
    if (s.day case final d?) day(d) else 'no date yet',
    if (s.start case final t?)
      'from ${time(t)}${s.end == null ? '' : ' to ${time(s.end!)}'}'
    else if (s.day != null)
      'all day',
    ?s.place,
    s.kind.label,
    if (s.note case final n?) 'note: $n',
  ].join(' · ');

  DateTime? parseDay(Object? v) {
    if (v is! String || v.isEmpty) return null;
    final d = DateTime.tryParse(v);
    return d == null ? null : DateTime(d.year, d.month, d.day);
  }

  TimeOfDay? parseTime(Object? v) {
    if (v is! String) return null;
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(v.trim());
    if (m == null) return null;
    final h = int.parse(m[1]!), min = int.parse(m[2]!);
    return h < 24 && min < 60 ? TimeOfDay(hour: h, minute: min) : null;
  }

  PlanStop? find(Object? title) {
    final q = '$title'.trim().toLowerCase();
    if (q.isEmpty) return null;
    return plan.stops.where((s) => s.title.toLowerCase() == q).firstOrNull ??
        plan.stops.where((s) => s.title.toLowerCase().contains(q)).firstOrNull;
  }

  int order(PlanStop s) => s.day == null ? 1 << 62 : s.day!.millisecondsSinceEpoch + (s.start?.hour ?? 0) * 3600000;

  String numbersFor(EmergencyNumber n) => switch (n) {
    KnownNumber(:final entry) => '${entry.country}: ${entry.number} for ambulance, police and fire.',
    SplitNumbers(:final services) =>
      '${services.country}: ambulance ${services.ambulance}, police ${services.police}, fire ${services.fire}.',
    UnknownNumber() =>
      "NOMAD's table has no confirmed number for that country; the phone's dialer can still place emergency calls.",
  };

  return [
    AssistantTool(
      name: 'emergency_numbers',
      description: "The emergency numbers (ambulance, police, fire) where the phone is now, or in a country named. Never call for them: tell the person the number and that the red SOS key's call button dials it.",
      parameters: const {
        'country': {
          'type': 'string',
          'description': 'A country name or ISO code; leave out for where the phone is now.',
        },
      },
      run: (args, c) async {
        final named = '${args['country'] ?? ''}'.trim();
        if (named.isNotEmpty) return AssistantResult(numbersFor(EmergencyNumber.lookup(named)));
        final w = host().whereabouts;
        final here = EmergencyNumber.resolve(PhoneCountry(network: w.network, sim: w.sim));
        return AssistantResult('Where the phone is now: ${numbersFor(here)}');
      },
    ),
    AssistantTool(
      name: 'journey_list_stops',
      description: "Lists the stops the person added to their Journey (their own plan: visits, food, transport, stays, events). Use for 'what's planned', 'what's next', 'what am I doing tomorrow'.",
      parameters: {
        'when': {
          'type': 'string',
          'enum': ['today', 'upcoming', 'all'],
          'description': 'Which stops: today only, from today on (default), or all.',
        },
      },
      run: (args, ctx) async {
        final today = DateTime(ctx.now.year, ctx.now.month, ctx.now.day);
        final when = args['when'] ?? 'upcoming';
        final stops = [
          for (final s in plan.stops)
            if (when == 'all' || s.day == null || (when == 'today' ? s.day == today : !s.day!.isBefore(today))) s,
        ]..sort((a, b) => order(a).compareTo(order(b)));
        if (stops.isEmpty) return AssistantResult('No stops ($when) on the Journey.');
        return AssistantResult('Journey stops ($when), today is ${day(today)}:\n${stops.map(describe).join('\n')}');
      },
    ),
    AssistantTool(
      name: 'journey_add_stop',
      description: 'Adds a stop to the Journey. Dates are YYYY-MM-DD (resolve "tomorrow" etc. from today), times HH:MM 24 h. No date = "no date yet"; no time = all day.',
      parameters: {
        'title': {'type': 'string', 'description': 'What it is, e.g. "Dinner at Ramiro".'},
        'city': {'type': 'string', 'description': 'City, e.g. "Lisbon". Optional.'},
        'date': {'type': 'string', 'description': 'YYYY-MM-DD. Optional.'},
        'start': {'type': 'string', 'description': 'HH:MM. Optional.'},
        'end': {'type': 'string', 'description': 'HH:MM. Optional.'},
        'kind': {
          'type': 'string',
          'enum': [for (final k in PlanKind.values) k.name],
          'description': 'Type of stop. Default visit.',
        },
        'note': {'type': 'string', 'description': 'Optional note.'},
      },
      required: const ['title'],
      confirm: (a) {
        final d = parseDay(a['date']);
        final t = parseTime(a['start']);
        return 'Add "${a['title']}" to your Journey${d == null ? '' : ' on ${day(d)}'}${t == null ? '' : ' at ${time(t)}'}?';
      },
      run: (args, ctx) async {
        final title = '${args['title'] ?? ''}'.trim();
        if (title.isEmpty) return const AssistantResult.failed('A stop needs a title.');
        final city = '${args['city'] ?? ''}'.trim();
        final note = '${args['note'] ?? ''}'.trim();
        final stop = PlanStop(
          id: plan.newId(),
          title: title,
          place: city.isEmpty ? null : city,
          day: parseDay(args['date']),
          start: parseTime(args['start']),
          end: parseTime(args['end']),
          kind: PlanKind.values.where((k) => k.name == args['kind']).firstOrNull ?? PlanKind.visit,
          note: note.isEmpty ? null : note,
        );
        plan.save(stop);
        return AssistantResult('Added to the Journey: ${describe(stop)}.');
      },
    ),
    AssistantTool(
      name: 'journey_remove_stop',
      description: 'Removes one of the person\'s own Journey stops, found by its title.',
      parameters: {
        'title': {'type': 'string', 'description': 'The stop\'s title (or part of it).'},
      },
      required: const ['title'],
      confirm: (a) => 'Remove "${find(a['title'])?.title ?? a['title']}" from your Journey?',
      run: (args, ctx) async {
        final s = find(args['title']);
        if (s == null) return AssistantResult.failed('No stop called "${args['title']}" on the Journey.');
        plan.delete(s.id);
        return AssistantResult('Removed "${s.title}" from the Journey.');
      },
    ),
    AssistantTool(
      name: 'kit_list',
      description: "Lists what is in the person's Kit (things they carry: tickets, cards, documents).",
      run: (args, ctx) async {
        if (kit.length == 0) return const AssistantResult('The Kit is empty.');
        final titles = <String>[];
        for (final ref in kit.refs) {
          titles.add((await lookup.resolve(ref))?.title ?? 'an item that is no longer available');
        }
        return AssistantResult('In the Kit (${titles.length}): ${titles.join('; ')}.');
      },
    ),
    AssistantTool(
      name: 'settings_set_theme',
      description: 'Switches the app between light and dark, or back to following the phone.',
      parameters: {
        'mode': {
          'type': 'string',
          'enum': ['light', 'dark', 'system'],
        },
      },
      required: const ['mode'],
      run: (args, ctx) async {
        final mode = ThemeMode.values.where((m) => m.name == args['mode']).firstOrNull;
        if (mode == null) return const AssistantResult.failed('Unknown theme.');
        settings.themeMode = mode;
        return AssistantResult('Appearance set to ${mode.name}.');
      },
    ),
    AssistantTool(
      name: 'settings_set_language',
      description: "Sets the app's language (English or French) or back to the phone's.",
      parameters: {
        'language': {
          'type': 'string',
          'enum': ['en', 'fr', 'system'],
        },
      },
      required: const ['language'],
      run: (args, ctx) async {
        final code = args['language'];
        settings.locale = code == 'en' || code == 'fr' ? Locale('$code') : null;
        return AssistantResult('Language set to $code.');
      },
    ),
    AssistantTool(
      name: 'settings_reduce_motion',
      description: 'Turns reduced motion on or off (cuts instead of animations).',
      parameters: {
        'on': {'type': 'boolean'},
      },
      required: const ['on'],
      run: (args, ctx) async {
        settings.reduceMotion = args['on'] == true;
        return AssistantResult('Reduced motion ${args['on'] == true ? 'on' : 'off'}.');
      },
    ),
    AssistantTool(
      name: 'app_open',
      description:
          'Opens a place in the app: the Journey (home), Care (medical), Me (account and profile) or Settings.',
      parameters: {
        'place': {
          'type': 'string',
          'enum': ['journey', 'care', 'me', 'settings'],
        },
      },
      required: const ['place'],
      run: (args, ctx) async {
        final place = '${args['place']}';
        return host().openPlace(place)
            ? AssistantResult('Opened $place.')
            : AssistantResult.failed('Could not open $place.');
      },
    ),
  ];
}
