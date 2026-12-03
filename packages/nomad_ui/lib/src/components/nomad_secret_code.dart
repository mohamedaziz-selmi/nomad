import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';
import 'nomad_button.dart';

/// A one-time secret shown once (recovery code, temporary password): large
/// mono characters that never confuse 0/O or 1/l, a Copy button, and a line on
/// what it's for. Screen readers spell it out group by group.
class NomadSecretCode extends StatefulWidget {
  const NomadSecretCode({super.key, required this.code, required this.caption, this.label = 'Recovery code'});

  final String code;
  final String label;

  /// One sentence: what the code does and that it's only shown once.
  final String caption;

  @override
  State<NomadSecretCode> createState() => _NomadSecretCodeState();
}

class _NomadSecretCodeState extends State<NomadSecretCode> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final spoken = widget.code.split('').join(' ').replaceAll(' -', ',');
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(
        color: c.surfaceSunken,
        borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
        border: Border.all(color: c.lineStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NomadText(widget.label, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: '${widget.label}: $spoken',
                  excludeSemantics: true,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: SelectableText(
                      widget.code,
                      style: context.nomadType.monoM.copyWith(fontSize: 24, letterSpacing: 1.5, color: c.inkPrimary),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              NomadButton.secondary(
                label: _copied ? 'Copied' : 'Copy',
                icon: _copied ? NomadGlyphs.check : NomadGlyphs.copy,
                compact: true,
                onPressed: () => unawaited(_copy()),
              ),
            ],
          ),
          const SizedBox(height: 8),
          NomadText(widget.caption, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
        ],
      ),
    );
  }
}
