import 'package:nomad_core/nomad_core.dart';

import 'iroh_brain.dart';

/// Iroh without the internet: understands common requests (English and some
/// French) and uses the same tools as the online brain, so offline and online
/// behave alike. Anything serious goes to the SOS key, always.
class OfflineBrain implements IrohBrain {
  OfflineBrain({required this.medicines, required this.plans, required this.now});

  /// Names to recognise in what the person says.
  final List<String> Function() medicines;
  final List<String> Function() plans;
  final DateTime Function() now;

  int _n = 0;

  static const urgent =
      'This sounds serious. Do not wait for me: press the red SOS key at the top of the screen now. It calls for help and shows a responder your medical card.';

  static const help =
      'Without the internet I understand simpler things. Try: "I took my Ventolin", "what is my blood type", "what\'s next on my journey", "add dinner tomorrow at 20:00", "breathe with me", "walk me through my plan", "show my medical card to a doctor", "dark mode".';

  @override
  Future<BrainReply> next({
    required String system,
    required List<Turn> history,
    required List<AssistantTool> tools,
  }) async {
    if (history.isEmpty) return const BrainReply(text: help);
    final last = history.last;
    // After tools ran: report what happened, in words.
    if (last is ToolDone) {
      final done = <ToolDone>[];
      for (final t in history.reversed) {
        if (t is! ToolDone) break;
        done.insert(0, t);
      }
      final asked = history.whereType<PersonSaid>().lastOrNull?.text ?? '';
      // A confirmed change already shows as a check line: just acknowledge it.
      final changes = {
        for (final t in tools)
          if (t.confirm != null) t.name,
      };
      if (done.every((d) => d.result.ok && changes.contains(d.call.name))) return const BrainReply(text: 'Done.');
      return BrainReply(text: done.map((d) => _report(d, asked)).join('\n'));
    }
    if (last is! PersonSaid) return const BrainReply();
    return understand(last.text, {for (final t in tools) t.name});
  }

  /// Exposed for tests: what a sentence becomes.
  BrainReply understand(String said, Set<String> available) {
    final t =
        ' ${said.toLowerCase().replaceAll(RegExp(r"[’']"), "'").replaceAll(RegExp(r"[^\p{L}\p{N}:+'\-\s]", unicode: true), ' ')} '
            .replaceAll(RegExp(r'\s+'), ' ');
    bool has(String pattern) => RegExp(pattern).hasMatch(t);
    BrainReply call(String name, [Map<String, Object?> args = const {}]) => available.contains(name)
        ? BrainReply(
            calls: [ToolCall(id: 'local_${_n++}', name: name, args: args)],
          )
        : const BrainReply(text: "I can't do that from here.");

    // 1. Anything serious, first and always.
    if (has(
      r"can't breathe|cannot breathe|can not breathe|chest pain|heart attack|stroke|unconscious|faint|passed out|"
      r'bleeding|anaphyla|choking|seizure|overdose|suicid|kill myself|'
      r'respire pas|douleur (à la|a la|dans la) poitrine|saigne|évanoui|evanoui|inconscient',
    )) {
      return const BrainReply(text: urgent);
    }

    // How to help someone: the steps, before anything else is guessed.
    if (has(r'first aid|\bcpr\b|recovery position|premiers secours|massage cardiaque')) {
      final topic = has(r'\bcpr\b|massage cardiaque') ? 'cpr' : null;
      return call('care_first_aid', {'topic': ?topic});
    }
    if (has(r"\b(i'm safe|i am safe|i'm back|i am back|je suis rentr)")) return call('care_check_in_safe');
    if (has(r'check.?in|check on me|back in \d+')) {
      final m = RegExp(r'(\d+)\s*(h|hour|hours|heures?|min|minutes?)').firstMatch(t);
      if (m != null) {
        final n = int.parse(m[1]!);
        return call('care_check_in', {'minutes': m[2]!.startsWith('h') ? n * 60 : n});
      }
      return const BrainReply(text: 'For how long? Say "check on me in 2 hours", or open Care, Safety check-in.');
    }

    // Asking for the number is not an emergency in itself.
    if (has(
      r'emergency numbers?|numéros? d.urgence|number for (an )?(ambulance|police)|ambulance number|police number|samu',
    )) {
      return call('emergency_numbers');
    }

    // 2. Feelings and guided help.
    if (has(r'\b(breath|breathe|breathing|calm|anxious|anxiety|panic|stress|nervous|respir|calme|angoiss|stress)')) {
      return call('care_breathing');
    }
    // "I feel lost" is comfort; "I lost my passport" is not.
    if (has(
      r'\b(sad|tired|exhausted|lonely|homesick|triste|fatigu|épuis|epuis)|feel(ing)? (down|low|lost)|me sens (seul|perdu)',
    )) {
      return call('iroh_wisdom', {'feeling': 'low'});
    }
    if (has(r'\b(quote|quotes|citation|famous line|from the show|really said|réplique)')) {
      return call('iroh_wisdom', {'kind': 'quote'});
    }
    if (has(r'\b(wisdom|wise|advice|advise|proverb|saying|encourage|sagesse|sage|conseil|proverbe)')) {
      return call('iroh_wisdom');
    }
    if (has(r'\b(walk me|go through|follow|my plan|care plan|plan for|mon plan)\b')) {
      final plan = _mention(t, plans());
      return call('care_walk_plan', {'title': ?plan});
    }
    if (has(
      r'\b(i fell|i hurt|i got hurt|injured|sprain|twisted|got sick|food poisoning|health journal|incident|'
      r'note (it|what happened|this)|je suis tomb|je me suis bless|journal)\b',
    )) {
      return call('care_open_incident', {'what': said.trim()});
    }
    if (has(r'\b(fill|complete|build|set up|remplir|compléter|completer)\b') &&
        has(r'\b(card|profile|fiche|carte|profil)\b')) {
      return call('care_fill_card');
    }
    if (has(r'\b(pharmac|chemist|hospital|hôpital|hopital|clinic|clinique|doctor|médecin|medecin|urgences)') &&
        has(r'\b(near|nearby|close|closest|nearest|around|open|find|where|où|proche|ouvert|ouverte|trouve)\b')) {
      final kind = has(r'pharmac|chemist')
          ? 'pharmacy'
          : has(r'hospital|hôpital|hopital|urgences')
          ? 'hospital'
          : 'doctor';
      return call('care_find_nearby', {'kind': kind, 'open_now': has(r'\b(open|ouvert|ouverte)\b')});
    }
    if (has(r'\b(doctor|pharmac|nurse|médecin|medecin|docteur)\b')) return call('care_show_doctor_card');

    // 3. Medicines: "I took my Ventolin".
    if (has(r"\b(took|taken|have taken|i've taken|just had|j'ai pris|pris mon|pris ma)\b")) {
      final med = _mention(t, medicines());
      if (med != null) return call('care_log_dose', {'medicine': med});
      return BrainReply(
        text: medicines().isEmpty
            ? 'You have no medicines listed yet. Add one in Care, or tell me when I am online.'
            : 'Which one? You take ${medicines().join(', ')}.',
      );
    }

    // 4. Changing the medical card.
    final bt = RegExp(r'\b(ab|a|b|o)\s?(\+|-|plus|minus|positive|negative|positif|négatif|negatif)').firstMatch(t);
    if (has(r'blood (type|group)|groupe sanguin') && bt != null && has(r'\b(is|set|change|est|mettre)\b')) {
      final sign = RegExp(r'\+|plus|posit').hasMatch(bt[2]!) ? '+' : '-';
      return call('care_set_blood_type', {'blood_type': '${bt[1]!.toUpperCase()}$sign'});
    }
    // "allergic to penicillin, it's severe": the allergen, up to a filler word.
    String? allergy;
    final at = RegExp(r'allergi(?:c|que)s? (?:to|à|a|au|aux) (.+)').firstMatch(t);
    if (at != null) {
      const stop = {
        'it',
        "it's",
        'its',
        'and',
        'with',
        'but',
        'very',
        'badly',
        'severe',
        'severely',
        'mild',
        'moderate',
        'sévère',
        "c'est",
        'et',
        'please',
      };
      final words = <String>[];
      for (final w in at[1]!.trim().split(' ')) {
        if (stop.contains(w) || words.length == 3) break;
        words.add(w);
      }
      allergy = words.join(' ');
    }
    if (allergy != null && allergy.isNotEmpty) {
      final sev = has(r'sever|sévère|severe|life') ? 'severe' : (has(r'\bmild|léger|leger') ? 'mild' : 'moderate');
      return call('care_add_allergy', {'name': allergy, 'severity': sev});
    }

    // 5. Questions about the medical card.
    if (has(r'blood|allerg|condition|medic|medicine|pill|card|contact|plans?\b|ready|sang|carte')) {
      return call('care_get_medical_card');
    }

    // 6. Journey.
    final adding = RegExp(
      r'^ (?:add|put|plan|ajoute|ajouter) (?:a stop |un arrêt )?(.+?)(?: to my journey| on my journey| au voyage)? $',
    ).firstMatch(t);
    if (adding != null) return _addStop(adding[1]!, available);
    if (has(
      r"\b(next|what's on|planned|journey|schedule|today|tomorrow|agenda|programme|prochain|aujourd'hui|demain)\b",
    )) {
      return call('journey_list_stops', {'when': has(r"\btoday\b|aujourd'hui") ? 'today' : 'upcoming'});
    }

    // 7. App.
    if (has(r'\bdark\b|sombre')) return call('settings_set_theme', {'mode': 'dark'});
    if (has(r'\blight\b|clair')) return call('settings_set_theme', {'mode': 'light'});
    if (has(r'\b(french|français|francais)\b')) return call('settings_set_language', {'language': 'fr'});
    if (has(r'\b(english|anglais)\b')) return call('settings_set_language', {'language': 'en'});
    if (has(r'\bkit\b')) return call('kit_list');
    if (has(r'\b(sign out|log out|logout|déconnect|deconnect)\b')) return call('account_sign_out');
    if (has(r'\b(my profile|my name|my account|who am i|mon profil|mon compte)\b')) return call('profile_get');
    for (final place in ['settings', 'care', 'journey', 'me']) {
      if (has('\\b(open|go to|show|ouvre|ouvrir)\\b.*\\b$place\\b')) return call('app_open', {'place': place});
    }

    // 8. Small talk.
    if (has(r'\b(thank|thanks|merci|shukran)\b')) {
      return const BrainReply(text: 'You are welcome. Tea is ready whenever you need me.');
    }
    if (has(r'^ (hi|hello|hey|salut|bonjour|bonsoir|salam)\b')) {
      return const BrainReply(text: 'Hello. What can I do for you?');
    }
    return const BrainReply(text: help);
  }

  BrainReply _addStop(String rest, Set<String> available) {
    var title = rest;
    final today = now();
    DateTime? day;
    String? start;
    final time = RegExp(r'\b(?:at|à|a) (\d{1,2})(?::|h)?(\d{2})? ?(am|pm)?\b').firstMatch(title);
    if (time != null) {
      var h = int.parse(time[1]!);
      final m = time[2] ?? '00';
      if (time[3] == 'pm' && h < 12) h += 12;
      if (time[3] == 'am' && h == 12) h = 0;
      if (h < 24) start = '${h.toString().padLeft(2, '0')}:$m';
      title = title.replaceFirst(time[0]!, ' ');
    }
    if (RegExp(r'\b(tomorrow|demain)\b').hasMatch(title)) {
      day = today.add(const Duration(days: 1));
      title = title.replaceAll(RegExp(r'\b(tomorrow|demain)\b'), ' ');
    } else if (RegExp(r"\b(today|tonight|aujourd'hui|ce soir)\b").hasMatch(title)) {
      day = today;
      title = title.replaceAll(RegExp(r"\b(today|tonight|aujourd'hui|ce soir)\b"), ' ');
    }
    title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (title.isEmpty) return const BrainReply(text: 'What should I add to your Journey?');
    String two(int n) => n.toString().padLeft(2, '0');
    return available.contains('journey_add_stop')
        ? BrainReply(
            calls: [
              ToolCall(
                id: 'local_${_n++}',
                name: 'journey_add_stop',
                args: {
                  'title': title[0].toUpperCase() + title.substring(1),
                  if (day != null) 'date': '${day.year}-${two(day.month)}-${two(day.day)}',
                  'start': ?start,
                },
              ),
            ],
          )
        : const BrainReply(text: "I can't do that from here.");
  }

  static String? _mention(String text, List<String> names) {
    for (final n in names) {
      final first = n.toLowerCase().split(' ').first;
      if (text.contains(' ${n.toLowerCase()} ') || (first.length > 3 && text.contains(first))) return n;
    }
    return null;
  }

  /// Turns a tool's result into a short reply; for a medical-card question,
  /// only the line that was asked about.
  static String _report(ToolDone d, String asked) {
    final r = d.result;
    if (r.display != null) return r.display!;
    if (!r.ok) return r.summary;
    if (d.call.name == 'care_get_medical_card') {
      final q = asked.toLowerCase();
      final lines = r.summary.split('\n');
      String? pick(String key) => lines.where((l) => l.startsWith(key)).firstOrNull;
      final picked = [
        if (q.contains('blood') || q.contains('sang')) pick('Blood type'),
        if (q.contains('allerg')) pick('Allergies'),
        if (q.contains('condition')) pick('Conditions'),
        if (q.contains('medic') || q.contains('pill') || q.contains('dose')) ...[pick('Medicines'), pick('Doses')],
        if (q.contains('contact')) pick('Emergency contacts'),
        if (q.contains('plan')) pick('Care plans'),
        if (q.contains('ready')) pick('Ready'),
      ].nonNulls.toList();
      return picked.isEmpty ? r.summary : picked.join('\n');
    }
    return r.summary;
  }
}
