import 'package:flutter/material.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';
import 'nomad_button.dart';

// Building blocks for settings-like screens (Me, Care, Settings): titled
// sections under a hairline, rows that open something, small tags, inline
// notices and single-choice rows.

/// Small upper-case tag: role, "You", "Off".
class NomadPill extends StatelessWidget {
  const NomadPill(this.label, {super.key, this.strong = false, this.warning = false});

  final String label;

  /// Accent tone (a role, a chosen state).
  final bool strong;

  /// Needs attention (a severe allergy). Not SOS red: that stays reserved.
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final (bg, fg) = warning
        ? (c.badgeCancelBg, c.inkPrimary)
        : strong
        ? (c.stateSelectedBg, c.stateSelectedFg)
        : (c.surfaceSunken, c.inkSecondary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: NomadText(label, spec: NomadTypeTokens.labelMicro, color: fg),
    );
  }
}

/// A titled group under a hairline, like Settings.
class NomadSection extends StatelessWidget {
  const NomadSection({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 24),
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.lineHairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: NomadText(title, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
          ),
          const SizedBox(height: 4),
          ...children,
        ],
      ),
    );
  }
}

/// A row that opens something: title, optional value underneath, chevron.
/// Without [onTap] it's a plain fact (no chevron).
class NomadLinkRow extends StatelessWidget {
  const NomadLinkRow({super.key, required this.title, this.value, this.onTap, this.missing = false});

  final String title;
  final String? value;
  final VoidCallback? onTap;

  /// Value is a prompt ("Add a phone number"), shown quieter.
  final bool missing;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  NomadText(title, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                  if (value != null) ...[
                    const SizedBox(height: 2),
                    NomadText(
                      value!,
                      spec: missing ? NomadTypeTokens.bodyM : NomadTypeTokens.titleM,
                      color: missing ? c.inkTertiary : c.inkPrimary,
                    ),
                  ],
                ],
              ),
            ),
            if (onTap != null)
              Transform.flip(flipX: true, child: NomadIcon(NomadGlyphs.back, size: 18, color: c.inkTertiary)),
          ],
        ),
      ),
    );
    if (onTap == null) return MergeSemantics(child: row);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(NomadRadiusTokens.input), child: row),
        ),
      ),
    );
  }
}

/// Inline confirmation or problem: icon + one sentence (never colour alone).
class NomadNotice extends StatelessWidget {
  const NomadNotice(this.text, {super.key, this.problem = false});

  final String text;
  final bool problem;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: problem ? c.badgeCancelBg : c.stateSelectedBg,
          borderRadius: BorderRadius.circular(NomadRadiusTokens.input),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadIcon(
              problem ? NomadGlyphs.alert : NomadGlyphs.check,
              size: 18,
              color: problem ? c.signalSos : c.accentMeadow,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: NomadText(text, spec: NomadTypeTokens.bodyS, color: c.inkPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Single choice: the selected option is the primary button (as in Settings).
class NomadChoiceRow<T> extends StatelessWidget {
  const NomadChoiceRow({super.key, required this.value, required this.options, required this.onChanged});

  final T value;
  final List<(T, String)> options;

  /// Null = read-only (shown, not changeable).
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (v, label) in options)
          Semantics(
            selected: v == value,
            inMutuallyExclusiveGroup: true,
            child: v == value
                ? NomadButton(label: label, compact: true, onPressed: onChanged == null ? null : () => onChanged!(v))
                : NomadButton.secondary(
                    label: label,
                    compact: true,
                    onPressed: onChanged == null ? null : () => onChanged!(v),
                  ),
          ),
      ],
    );
  }
}
