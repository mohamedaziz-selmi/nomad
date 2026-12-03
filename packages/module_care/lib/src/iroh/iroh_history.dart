import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/conversations.dart';
import 'iroh_art.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _two(int n) => n.toString().padLeft(2, '0');

/// "Today, 14:20", "28 Oct, 18:00".
String conversationWhen(DateTime t, DateTime now) {
  final days = DateUtils.dateOnly(now).difference(DateUtils.dateOnly(t)).inDays;
  final d = switch (days) {
    0 => 'Today',
    1 => 'Yesterday',
    _ => '${t.day} ${_months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}',
  };
  return '$d, ${_two(t.hour)}:${_two(t.minute)}';
}

/// Past conversations with Iroh, the latest first. One that touched medical
/// details opens only after [unlock] (the fingerprint).
class IrohHistoryScreen extends StatelessWidget {
  const IrohHistoryScreen({
    super.key,
    required this.memory,
    required this.userId,
    this.unlock,
    this.clock = DateTime.now,
  });

  final ConversationStore memory;
  final String userId;

  /// Asks for the fingerprint; true when it's this person. Null: no lock.
  final Future<bool> Function()? unlock;
  final DateTime Function() clock;

  Future<void> _open(BuildContext context, SavedConversation c) async {
    if (c.medical && unlock != null && !await unlock!()) return;
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _Transcript(memory: memory, conversation: c, clock: clock),
      ),
    );
  }

  Future<void> _forgetAll(BuildContext context) async {
    var yes = false;
    await showNomadDialog<void>(
      context: context,
      title: 'Forget every conversation?',
      body: 'Iroh will not remember anything you told him before. Your medical card and journal stay.',
      primaryLabel: 'Forget them',
      secondaryLabel: 'Keep',
      onPrimary: () => yes = true,
    );
    if (yes) await memory.deleteAll(userId);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: ListenableBuilder(
        listenable: memory,
        builder: (context, _) {
          final all = memory.forUser(userId);
          return CustomScrollView(
            slivers: [
              NomadSliverAppBar(
                kicker: 'Uncle Iroh',
                title: 'Past conversations',
                backLabel: 'Iroh',
                onBack: () => Navigator.of(context).maybePop(),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
                sliver: SliverList.list(
                  children: [
                    NomadText(
                      'Kept on this phone, so Iroh can remember what you told him. '
                      'Conversations about your health open with your fingerprint.',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                    const SizedBox(height: 8),
                    if (all.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: NomadText(
                          'Nothing yet. What you say to him is kept here.',
                          spec: NomadTypeTokens.bodyM,
                          color: c.inkTertiary,
                        ),
                      )
                    else ...[
                      for (final x in all)
                        NomadLinkRow(
                          title: x.title,
                          value: [
                            conversationWhen(x.startedAt, clock()),
                            if (x.medical) 'health · locked' else '${x.lines.length} messages',
                          ].join(' · '),
                          onTap: () => unawaited(_open(context, x)),
                        ),
                      const SizedBox(height: 20),
                      NomadButton.ghost(
                        label: 'Forget every conversation',
                        expand: true,
                        onPressed: () => unawaited(_forgetAll(context)),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One past conversation, as it was said. Read-only; can be forgotten.
class _Transcript extends StatelessWidget {
  const _Transcript({required this.memory, required this.conversation, required this.clock});

  final ConversationStore memory;
  final SavedConversation conversation;
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: CustomScrollView(
        slivers: [
          NomadSliverAppBar(
            kicker: conversationWhen(conversation.startedAt, clock()),
            title: conversation.title,
            backLabel: 'Past conversations',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverList.list(
              children: [
                for (final l in conversation.lines)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      mainAxisAlignment: l.fromIroh ? MainAxisAlignment.start : MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (l.fromIroh) ...[
                          ExcludeSemantics(
                            child: CircleAvatar(
                              radius: 14,
                              backgroundImage: IrohArt.smile.provider(cacheWidth: (56 * dpr).round()),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
                            decoration: BoxDecoration(
                              color: l.fromIroh ? c.surfaceCard : c.stateSelectedBg,
                              borderRadius: BorderRadius.circular(18),
                              border: l.fromIroh ? Border.all(color: c.lineHairline) : null,
                            ),
                            child: Semantics(
                              label: l.fromIroh ? 'Iroh: ${l.text}' : 'You: ${l.text}',
                              excludeSemantics: true,
                              child: NomadText(
                                l.text,
                                spec: NomadTypeTokens.bodyM.withSize(15),
                                color: l.fromIroh ? c.inkPrimary : c.stateSelectedFg,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 24),
                NomadButton.ghost(
                  label: 'Forget this conversation',
                  expand: true,
                  onPressed: () async {
                    await memory.delete(conversation.id);
                    if (context.mounted) unawaited(Navigator.of(context).maybePop());
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
