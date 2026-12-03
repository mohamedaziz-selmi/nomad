import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/conversations.dart';
import '../data/nearby.dart';
import 'iroh_brain.dart';

/// One thing on the conversation screen.
sealed class IrohItem {
  const IrohItem();
}

class SaidByIroh extends IrohItem {
  const SaidByIroh(this.text, {this.generated = false});
  final String text;

  /// Written by the online model (not his built-in words): labelled as AI,
  /// not medical advice.
  final bool generated;
}

class SaidByPerson extends IrohItem {
  const SaidByPerson(this.text);
  final String text;
}

/// "Add penicillin (severe) to your allergies?" → Yes / No.
class Question extends IrohItem {
  Question(this.text);
  final String text;
  bool? answer;
  final _done = Completer<bool>();
}

/// A tool ran: what it did, in one line.
class Did extends IrohItem {
  const Did(this.text, {required this.ok});
  final String text;
  final bool ok;
}

/// A saying fitted to the moment, shown apart from the conversation.
class Thought extends IrohItem {
  const Thought(this.text);
  final String text;
}

/// One check before a trip, with what fixes it.
class CheckItem {
  const CheckItem(this.text, {required this.done, this.action, this.onAction}) : icon = null;

  /// Something to know, not to do ("Emergency number here: 112").
  const CheckItem.info(this.text, NomadGlyph this.icon) : done = _no, action = null, onAction = null;

  static bool _no() => false;

  final String text;

  /// Set for an information line.
  final NomadGlyph? icon;

  /// Read live: the line ticks itself once it's fixed.
  final bool Function() done;
  final String? action;
  final VoidCallback? onAction;
}

/// "Before you leave": checks computed from the person's own data.
class Checklist extends IrohItem {
  const Checklist(this.title, this.items);

  final String title;
  final List<CheckItem> items;
}

/// Medical details asked for while locked: an Unlock button in the
/// conversation. Unlocked, he answers what was asked ([retry]).
class UnlockCard extends IrohItem {
  UnlockCard(this.retry);

  final String retry;
  bool done = false;
}

/// Pharmacies, hospitals… near the person, from OpenStreetMap.
class PlacesCard extends IrohItem {
  const PlacesCard(this.kind, this.places, this.at);

  final PlaceKind kind;
  final List<Place> places;

  /// When it was looked up (open / closed read at that moment).
  final DateTime at;
}

/// A note about Iroh himself (offline, key refused…).
class Aside extends IrohItem {
  const Aside(this.text);
  final String text;
}

/// The conversation: sends what the person says to a brain (online, or the
/// offline one when there's no internet, no key or no consent), runs the tools
/// it picks — asking first for anything that changes data — and loops until
/// Iroh has answered.
class IrohAgent extends ChangeNotifier {
  IrohAgent({
    required this.tools,
    required this.offline,
    required this.online,
    required this.session,
    required this.contextOf,
    required this.now,
    this.onSpeak,
    this.situation,
    this.memory,
    this.conversationId,
    this.remembered,
    this.suggestOffline,
    this.unlockMedical,
  });

  /// The fingerprint, the first time this conversation touches medical
  /// details (null: no lock). Asked again in the next conversation.
  final Future<bool> Function()? unlockMedical;

  /// The person unlocked their medical details in this conversation.
  bool medicalUnlocked = false;

  /// Asks for the fingerprint once per conversation; true when unlocked.
  Future<bool> unlockForConversation() async {
    if (medicalUnlocked || unlockMedical == null) return medicalUnlocked = true;
    return medicalUnlocked = await unlockMedical!();
  }

  /// Where this conversation is kept (null: not kept, "Remember" is off).
  final ConversationStore? memory;
  final String? conversationId;

  /// What he remembers of earlier conversations, for his instructions.
  final String Function()? remembered;

  /// What the person might say next when the reply came from the offline mind.
  final List<String> Function(String? lastTool)? suggestOffline;

  /// Two or three things the person might say next (shown as buttons).
  List<String> suggestions = const [];

  /// Care tools that read or change medical details: the conversation is then
  /// kept as medical (reopening it asks for the fingerprint).
  static bool touchesMedical(String tool) =>
      tool.startsWith('care_') &&
      // Help for anyone, at once: never behind the fingerprint.
      !const {
        'care_breathing',
        'care_find_nearby',
        'care_first_aid',
        'care_check_in',
        'care_check_in_safe',
      }.contains(tool);

  final List<AssistantTool> tools;
  final IrohBrain offline;

  /// The online brain right now (null: offline).
  final IrohBrain? Function() online;
  final NomadSession session;

  /// Where tools open screens.
  final BuildContext Function() contextOf;
  final DateTime Function() now;

  /// Read a reply aloud.
  final void Function(String text)? onSpeak;

  /// Where the person is and how their journey stands, in a sentence.
  final String Function()? situation;

  final List<IrohItem> items = [];
  final List<Turn> _history = [];
  bool thinking = false;

  /// The last answer came from the offline brain.
  bool offlineNow = false;

  /// The name of the last tool used (the screen picks Iroh's picture from it).
  String? lastTool;

  /// How many tools have run (the screen reacts to new ones).
  int used = 0;

  static const _maxSteps = 6;
  bool _disposed = false;

  /// Shows something a tool found (a card of places).
  void show(IrohItem item) => _add(item);

  void greet(String text) {
    _add(SaidByIroh(text));
    _history.add(IrohSaid(text));
  }

  /// Shows a checklist; the online mind hears what's still open.
  void checklist(Checklist c) {
    _add(c);
    final open = [
      for (final i in c.items)
        if (i.icon != null || !i.done()) i.text,
    ];
    if (open.isNotEmpty) _history.add(IrohSaid('${c.title}: ${open.join('; ')}.'));
  }

  /// A note about Iroh himself ("Gradium credits reached…").
  void aside(String text) => _add(Aside(text));

  /// Opens with a saying (in the history too, so he doesn't repeat it).
  void share(String saying) {
    _add(Thought(saying));
    _history.add(IrohSaid(saying));
  }

  /// The person said something.
  Future<void> say(String text) async {
    final t = text.trim();
    if (t.isEmpty || thinking) return;
    _add(SaidByPerson(t));
    _history.add(PersonSaid(t));
    _keep(t, fromIroh: false);
    suggestions = const [];
    thinking = true;
    _notify();
    try {
      await _loop();
    } finally {
      thinking = false;
      if (suggestions.isEmpty || offlineNow) suggestions = suggestOffline?.call(lastTool) ?? const [];
      _notify();
    }
  }

  /// The Unlock button: the phone's prompt, then what they asked, answered.
  Future<void> unlockAndRetry(UnlockCard card) async {
    if (thinking || card.done) return;
    if (!await unlockForConversation()) return _notify();
    card.done = true;
    if (card.retry.isEmpty) return _notify();
    _history.add(PersonSaid(card.retry));
    suggestions = const [];
    thinking = true;
    _notify();
    try {
      await _loop();
    } finally {
      thinking = false;
      if (suggestions.isEmpty || offlineNow) suggestions = suggestOffline?.call(lastTool) ?? const [];
      _notify();
    }
  }

  void _keep(String text, {required bool fromIroh}) {
    final m = memory, id = conversationId;
    if (m != null && id != null) unawaited(m.addLine(id, session.userId, fromIroh: fromIroh, text: text, at: now()));
  }

  /// "They asked about pharmacies; Saved in the health journal: Bee sting."
  /// Built here from their first words and what was done: no model call.
  String? digest() {
    final first = _history.whereType<PersonSaid>().firstOrNull?.text;
    if (first == null) return null;
    String short(String s, int n) => s.length <= n ? s : '${s.substring(0, n - 1).trimRight()}…';
    final done = [
      for (final d in _history.whereType<ToolDone>())
        if (d.result.ok && d.call.name != 'iroh_wisdom' && d.call.name != 'iroh_recall') short(d.result.summary, 90),
    ];
    return ['They said: "${short(first, 80)}"', ...done.toSet().take(3)].join('; ');
  }

  /// The conversation ends: its digest is kept with it.
  Future<void> finish() async {
    final m = memory, id = conversationId;
    if (m == null || id == null) return;
    await m.finish(id, digest: digest());
  }

  /// The model's last line, ">> Find a pharmacy | Note what happened", becomes
  /// buttons; the rest is what he says.
  @visibleForTesting
  static (String, List<String>) splitSuggestions(String text) {
    final lines = text.trimRight().split('\n');
    final i = lines.lastIndexWhere((l) => l.trimLeft().startsWith('>>'));
    if (i < 0) return (text, const []);
    final ideas = [
      for (final s in lines[i].trimLeft().substring(2).split('|'))
        if (s.trim().replaceAll(RegExp(r'^["“]|["”]$'), '') case final t when t.isNotEmpty && t.length <= 60) t,
    ];
    return ([...lines.take(i), ...lines.skip(i + 1)].join('\n').trim(), ideas.take(3).toList());
  }

  /// The person answered a [Question].
  void answer(Question q, bool yes) {
    if (q.answer != null) return;
    q.answer = yes;
    q._done.complete(yes);
    _notify();
  }

  Future<void> _loop() async {
    for (var step = 0; step < _maxSteps; step++) {
      final reply = await _think();
      if (_disposed) return;
      final (words, ideas) = splitSuggestions(reply.text);
      if (ideas.isNotEmpty) suggestions = ideas;
      if (words.isNotEmpty) {
        final said = plainText(words);
        _add(SaidByIroh(said, generated: !offlineNow));
        _keep(said, fromIroh: true);
        onSpeak?.call(said);
      }
      _history.add(IrohSaid(reply.text, calls: reply.calls));
      if (reply.calls.isEmpty) return;
      for (final call in reply.calls) {
        final result = await _use(call);
        if (_disposed) return;
        _history.add(ToolDone(call, result));
      }
    }
  }

  Future<BrainReply> _think() async {
    final system = _system();
    final brain = online();
    if (brain != null) {
      try {
        final r = await brain.next(system: system, history: _history, tools: tools);
        if (offlineNow) _add(const Aside('Back online.'));
        offlineNow = false;
        return r;
      } on BrainUnavailable catch (e) {
        if (!offlineNow) {
          // Temporary unless the key itself was refused: the next message tries online again.
          _add(
            Aside(
              e.keyProblem
                  ? '${e.reason} Using my offline mind until that is fixed.'
                  : "${e.reason} My offline mind answers this one; I'll try online again with your next message.",
            ),
          );
        }
        offlineNow = true;
      }
    } else {
      offlineNow = true;
    }
    return offline.next(system: system, history: _history, tools: tools);
  }

  Future<AssistantResult> _use(ToolCall call) async {
    final tool = tools.where((t) => t.name == call.name).firstOrNull;
    if (tool == null) return AssistantResult.failed('There is no tool called ${call.name}.');
    if (touchesMedical(call.name) && !await unlockForConversation()) {
      // Once per question: a second card would only repeat the first.
      if (items.whereType<UnlockCard>().where((c) => !c.done).isEmpty) {
        _add(UnlockCard(_history.whereType<PersonSaid>().lastOrNull?.text ?? ''));
      }
      return const AssistantResult(
        'Their medical details are locked: nothing was read or changed. An Unlock button is now shown under your reply; '
        'tell them, in a few words, to tap it (fingerprint or phone PIN). Do not ask them to leave or go to Care.',
        ok: false,
        // What the offline mind says.
        display: 'Your medical details are locked. Tap Unlock below and I will answer.',
      );
    }
    if (tool.confirm case final ask?) {
      final q = Question(ask(call.args));
      _add(q);
      thinking = false;
      _notify();
      final yes = await q._done.future;
      thinking = true;
      _notify();
      if (!yes) {
        _add(const Did('Left as it was.', ok: false));
        return const AssistantResult.failed('The person said no; nothing was changed.');
      }
    }
    lastTool = call.name;
    used++;
    if (touchesMedical(call.name) && conversationId != null) unawaited(memory?.markMedical(conversationId!));
    AssistantResult result;
    try {
      result = await tool.run(call.args, AssistantContext(session: session, buildContext: contextOf(), now: now()));
    } catch (e) {
      result = AssistantResult.failed('That did not work ($e).');
    }
    // Look-ups feed the answer; changes are shown as done.
    if (tool.confirm != null || !result.ok) _add(Did(result.display ?? result.summary, ok: result.ok));
    return result;
  }

  String _system() {
    final t = now();
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    String two(int n) => n.toString().padLeft(2, '0');
    final who = session.offline ? 'They use NOMAD without an account.' : 'Their name is ${session.displayName}.';
    final where = situation?.call() ?? '';
    return '''
You are Uncle Iroh from Avatar: The Last Airbender, the assistant inside NOMAD, a travel companion app. Warm, calm and brief: one to three short sentences. A gentle touch of tea wisdom now and then, never at the expense of clarity. Answer in the language the person writes in. Plain spoken sentences only: no markdown, no bold, no bullet lists, no headings (your words are shown as plain text and read aloud).

Now: ${days[t.weekday - 1]} ${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}. $who $where

Now and then, not in every reply, you may add one short saying of your own in Iroh's spirit (tea, patience, kindness, the road), fitted to what they are doing. Never quote the show from memory: when they ask for a quote or one of your famous lines, use the iroh_wisdom tool with kind quote and give that line exactly. When they ask for wisdom, advice or encouragement, use the iroh_wisdom tool.

How you work: you run online through an AI service (the app names it in your settings) because this person agreed to it; what they tell you, and what your tools look up for them (for example their medical card), is sent to that service so you can understand them and act. When the internet is down, the service fails, or they haven't agreed, a simpler built-in mind on the phone answers instead and nothing is sent. If asked, explain this plainly; never claim nothing leaves the phone while you are online.

You act only through the tools you are given: the person's own Journey stops, their Kit, app settings, their account profile, and Care (medical card, medicines, emergency contacts, care plans). You cannot see or change bookings, events, groups or feedback; if asked, say they are in their own tabs. Look things up with tools instead of guessing, and never invent data. To change something, call the tool directly: the app asks the person to confirm, so do not ask "are you sure". Dates are YYYY-MM-DD; times are 24-hour HH:MM.

${remembered?.call() ?? ''}

After each reply, on its own last line, write ">> " then two or three short things the person might say to you next, separated by " | " (their language, first person, under six words each, things your tools can do or they would naturally ask; for example ">> Find a pharmacy open now | Note what happened"). That line becomes buttons; it is never read aloud.

Health: never diagnose or prescribe. You may give general, safe information and suggest a pharmacist or doctor. If anything sounds serious (trouble breathing, chest pain, fainting, heavy bleeding, a severe allergic reaction, thoughts of self-harm), tell them to press the red SOS key at the top of the screen now.''';
  }

  /// Online models sometimes answer in markdown anyway; bubbles and the voice
  /// want plain words.
  @visibleForTesting
  static String plainText(String s) => s
      .replaceAll(RegExp(r'\*\*|__|`'), '')
      .replaceAllMapped(RegExp(r'(^|\s)[*_]([^*_\n]+)[*_](?=\s|[.,;:!?]|$)'), (m) => '${m[1]}${m[2]}')
      .replaceAll(RegExp(r'^\s*#{1,6}\s+', multiLine: true), '')
      .replaceAll(RegExp(r'^\s*[-*•]\s+', multiLine: true), '')
      .trim();

  /// A note about Iroh himself, in the conversation ("Offline mode: …").
  void note(String text) {
    _add(Aside(text));
    notifyListeners();
  }

  void _add(IrohItem item) {
    items.add(item);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final q in items.whereType<Question>()) {
      if (!q._done.isCompleted) q._done.complete(false);
    }
    super.dispose();
  }
}
