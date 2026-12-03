import 'package:flutter/material.dart';

import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';
import 'nomad_text_field.dart';

/// Password input with a Show / Hide control (a word, not an eye: it reads the
/// same in every language and never needs a tooltip).
class NomadPasswordField extends StatefulWidget {
  const NomadPasswordField({
    super.key,
    required this.controller,
    this.label = 'Password',
    this.error,
    this.helper,
    this.newPassword = false,
    this.textInputAction = TextInputAction.done,
    this.onChanged,
    this.onSubmitted,
    this.validator,
  });

  final TextEditingController controller;
  final String label;
  final String? error;
  final String? helper;

  /// Autofill offers to generate and save a new password.
  final bool newPassword;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Checks it inside a [Form] (see [NomadTextField.validator]).
  final FormFieldValidator<String>? validator;

  @override
  State<NomadPasswordField> createState() => _NomadPasswordFieldState();
}

class _NomadPasswordFieldState extends State<NomadPasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return NomadTextField(
      label: widget.label,
      controller: widget.controller,
      obscureText: !_visible,
      error: widget.error,
      helper: widget.helper,
      autofillHints: [widget.newPassword ? AutofillHints.newPassword : AutofillHints.password],
      textInputAction: widget.textInputAction,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      validator: widget.validator,
      suffix: Semantics(
        button: true,
        label: _visible ? 'Hide password' : 'Show password',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _visible = !_visible),
          child: SizedBox(
            width: 56,
            height: 48,
            child: Center(
              child: NomadText(
                _visible ? 'Hide' : 'Show',
                spec: NomadTypeTokens.labelM.withSize(13),
                color: c.stateSelectedFg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
