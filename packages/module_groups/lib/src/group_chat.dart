import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'models.dart';
import 'repository.dart';

/// Translates [text] into the language with this code (`en`, `fr`, `ar`…).
/// Online only; throws when the service can't do it.
typedef GroupTranslator = Future<String> Function(String text, String languageCode);

/// The group's chat. Messages are kept on this phone with the rest of the group.
class GroupChatPage extends StatefulWidget {
  const GroupChatPage({
    super.key,
    required this.repository,
    required this.group,
    required this.session,
    this.translate,
  });

  final GroupsRepository repository;
  final TravelGroup group;
  final NomadSession? session;

  /// Null when the app has no translation service: the action is hidden.
  final GroupTranslator? translate;

  @override
  State<GroupChatPage> createState() => _GroupChatPageState();
}

class _GroupChatPageState extends State<GroupChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<GroupMessage> _messages = const [];
  bool _loading = true;
  bool _sending = false;
  String? _problem;

  /// Translations shown under a message (the original never changes).
  final Map<String, String> _translated = {};
  final Set<String> _translating = {};

  String get _userId => widget.session?.userId ?? 'offline';

  /// While the chat is open and online: new messages every few seconds, or
  /// rarely when live notes arrive (they bring new messages at once).
  Timer? _poll;
  int _ticks = 0;

  @override
  void initState() {
    super.initState();
    widget.repository.addListener(_load);
    _load();
    if (widget.repository.isOnline()) {
      unawaited(widget.repository.syncNow());
      _poll = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!widget.repository.isLive() || ++_ticks % 8 == 0) unawaited(widget.repository.syncNow());
      });
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    widget.repository.removeListener(_load);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await widget.repository.messages(widget.group.id, viewerId: _userId, limit: 200);
      if (!mounted) return;
      setState(() {
        _messages = rows;
        _loading = false;
        _problem = null;
      });
      _toEnd();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _problem = e is GroupsRepositoryException ? e.message : 'Messages could not be loaded.';
        });
      }
    }
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  });

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.repository.sendMessage(
        GroupMessage(
          id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
          groupId: widget.group.id,
          authorId: _userId,
          authorName: widget.session?.displayName ?? 'Traveller',
          body: text,
          createdAt: DateTime.now(),
        ),
      );
      _input.clear();
      unawaited(widget.repository.syncNow());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(e is GroupsRepositoryException ? e.message : 'The message could not be sent.')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _translate(GroupMessage message) async {
    final translate = widget.translate;
    if (translate == null || _translating.contains(message.id)) return;
    if (_translated.containsKey(message.id)) return setState(() => _translated.remove(message.id));
    final language = Localizations.localeOf(context).languageCode;
    setState(() => _translating.add(message.id));
    try {
      final text = await translate(message.body, language);
      if (mounted) setState(() => _translated[message.id] = text);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(_translationProblem(e))));
      }
    } finally {
      if (mounted) setState(() => _translating.remove(message.id));
    }
  }

  static String _translationProblem(Object e) {
    final text = '$e';
    return text.isEmpty || text.startsWith('Instance of') ? 'Translation is unavailable right now.' : text;
  }

  static String _time(DateTime t) {
    final now = DateTime.now();
    final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final today = t.year == now.year && t.month == now.month && t.day == now.day;
    return today ? hm : '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} $hm';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      appBar: AppBar(
        backgroundColor: c.surfaceGround,
        title: Text('${widget.group.name} · chat', overflow: TextOverflow.ellipsis),
        actions: [SizedBox(width: NomadLayout.of(context).sosReserveWidth)],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: NomadText(
                widget.repository.isOnline()
                    ? 'Members see new messages on their phones within a few seconds. Written offline, they go when you’re back online.'
                    : 'This account is on this phone only: members on other phones don’t receive these messages. Sign in online to share them.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkTertiary,
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _problem != null
                  ? ListView(
                      padding: const EdgeInsets.all(16),
                      children: [NomadErrorCard(message: _problem!, actionLabel: 'Retry', onAction: _load)],
                    )
                  : _messages.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(16),
                      children: const [
                        NomadEmptyState(
                          title: 'No messages yet',
                          message: 'Say hello, share a plan or a meeting time.',
                        ),
                      ],
                    )
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      itemCount: _messages.length,
                      itemBuilder: (context, i) => _bubble(context, _messages[i]),
                    ),
            ),
            _composer(context),
          ],
        ),
      ),
    );
  }

  Widget _bubble(BuildContext context, GroupMessage m) {
    final c = context.nomadColors;
    final mine = m.authorId == _userId;
    final translation = _translated[m.id];
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          decoration: BoxDecoration(
            color: mine ? c.accentNow.withValues(alpha: 0.14) : c.surfaceRaised,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.lineHairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!mine) NomadText(m.authorName, spec: NomadTypeTokens.bodyS, color: c.accentArrow),
              SelectableText(m.body, style: Theme.of(context).textTheme.bodyMedium),
              if (translation != null) ...[
                const SizedBox(height: 6),
                NomadText('Translated', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                SelectableText(
                  translation,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic),
                ),
              ],
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NomadText(_time(m.createdAt), spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                  if (widget.translate != null && !mine) ...[
                    const SizedBox(width: 8),
                    _translating.contains(m.id)
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : InkWell(
                            onTap: () => _translate(m),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: NomadText(
                                translation == null ? 'Translate' : 'Show original only',
                                spec: NomadTypeTokens.bodyS,
                                color: c.accentArrow,
                              ),
                            ),
                          ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _composer(BuildContext context) {
    final c = context.nomadColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surfaceGround,
        border: Border(top: BorderSide(color: c.lineHairline)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 4,
                maxLength: 4000,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Message the group',
                  counterText: '',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              tooltip: 'Send',
              onPressed: _sending ? null : _send,
              icon: const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
