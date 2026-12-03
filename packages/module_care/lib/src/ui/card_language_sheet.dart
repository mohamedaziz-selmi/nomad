import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/card_translation.dart';
import '../data/care_store.dart';
import '../iroh/iroh_settings.dart';
import '../iroh/iroh_widgets.dart';

/// Translates this person's card into [lang] and keeps it on the phone (the
/// SOS screen and the doctor card then work offline). One online request.
Future<CardTranslation> prepareCard({
  required CareStore store,
  required CardTranslator translator,
  required String userId,
  required CardLanguage lang,
}) async {
  final values = await translator.translate(sourcesOf(store.recordFor(userId)), lang);
  final t = CardTranslation(userId: userId, lang: lang.code, values: values, updatedAt: DateTime.now());
  await store.saveTranslation(t);
  return t;
}

/// Picks a language and prepares the card in it; answers with a notice.
Future<String?> showCardLanguageSheet(
  BuildContext context, {
  required CareStore store,
  required IrohSettings settings,
  required String userId,
  CardTranslator Function()? translator,
}) => showNomadSheet<String>(
  context: context,
  expand: true,
  builder: (_) => CardLanguageSheet(store: store, settings: settings, userId: userId, translator: translator),
);

/// "Your card in another language": for a doctor or paramedic who doesn't
/// read yours. Labels are built in; your entries are translated once online.
class CardLanguageSheet extends StatefulWidget {
  const CardLanguageSheet({
    super.key,
    required this.store,
    required this.settings,
    required this.userId,
    this.translator,
  });

  final CareStore store;
  final IrohSettings settings;
  final String userId;

  /// Tests pass their own.
  final CardTranslator Function()? translator;

  @override
  State<CardLanguageSheet> createState() => _CardLanguageSheetState();
}

class _CardLanguageSheetState extends State<CardLanguageSheet> {
  CardLanguage? _working;
  String? _problem;

  IrohSettings get _s => widget.settings;

  Future<void> _prepare(CardLanguage lang) async {
    final translator = widget.translator?.call() ?? _s.translatorFor(widget.userId);
    if (translator == null) return;
    setState(() {
      _working = lang;
      _problem = null;
    });
    try {
      await prepareCard(store: widget.store, translator: translator, userId: widget.userId, lang: lang);
      if (mounted) {
        Navigator.of(context).pop('Your card is ready in ${lang.native}. The SOS screen shows it to a responder.');
      }
    } on TranslationError catch (e) {
      if (mounted) {
        setState(() {
          _working = null;
          _problem = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final record = widget.store.recordFor(widget.userId);
    final empty = sourcesOf(record).isEmpty && record.basics.bloodType == null;
    final allowed = _s.consent(widget.userId) == true;
    return ListView(
      padding: EdgeInsets.fromLTRB(m, 8, m, 32),
      children: [
        Semantics(header: true, child: const NomadText('Your card abroad', spec: NomadTypeTokens.displayS)),
        const SizedBox(height: 4),
        NomadText(
          'For a doctor or paramedic who does not read your language. The labels are built in; your entries are translated once online, then it works offline. Medicines keep their brand name, with the ingredient in that language.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkSecondary,
        ),
        const SizedBox(height: 16),
        if (empty)
          const NomadNotice('Add something to your medical card first.')
        else if (!_s.hasKey)
          const NomadNotice('Preparing it needs Iroh online, and this app was built without an online brain.')
        else if (!allowed) ...[
          NomadNotice(
            'Your allergies, conditions and medicines are sent once to ${_s.provider.label} to be translated. ${_s.provider.privacy}',
          ),
          const SizedBox(height: 12),
          NomadButton.secondary(
            label: 'Allow and continue',
            expand: true,
            onPressed: () => setState(() => _s.setConsent(widget.userId, true)),
          ),
        ] else ...[
          if (_problem case final p?) ...[NomadNotice(p, problem: true), const SizedBox(height: 12)],
          if (_working case final w?)
            Row(
              children: [
                const SteamIndicator(visible: true),
                const SizedBox(width: 10),
                Expanded(child: NomadText('Translating into ${w.native}…', spec: NomadTypeTokens.bodyM)),
              ],
            )
          else
            for (final lang in CardLanguage.all.where((l) => l.code != 'en'))
              NomadLinkRow(
                title: '${lang.native} · ${lang.english}',
                value: switch (widget.store.translation(widget.userId, lang.code)) {
                  null => 'Prepare',
                  final t when t.missing(record) > 0 => 'Update: ${t.missing(record)} new',
                  _ => 'Ready · prepare again',
                },
                onTap: () => unawaited(_prepare(lang)),
              ),
        ],
      ],
    );
  }
}
