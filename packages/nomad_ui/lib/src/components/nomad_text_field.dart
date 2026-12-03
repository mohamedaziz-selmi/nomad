import 'package:flutter/material.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../theme/nomad_typography.dart';
import '../tokens/nomad_tokens.g.dart';

/// TextField (handoff §6): 52 dp, radius 14, `surface.sunken` fill, label above,
/// helper/error below. Focus: 2 dp `state.focusRing`. Error: border + message in
/// `signal.sos` plus an icon (never colour alone). Disabled: 50 % opacity.
///
/// A [TextFormField] underneath: inside a [Form], [validator] runs on
/// `FormState.validate()` and [onSaved] on `FormState.save()`. [error] is an
/// error from elsewhere (the server said no) and shows whatever the validator says.
class NomadTextField extends StatelessWidget {
  const NomadTextField({
    super.key,
    required this.label,
    this.controller,
    this.focusNode,
    this.helper,
    this.error,
    this.enabled = true,
    this.monospace = false,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.hint,
    this.obscureText = false,
    this.autofillHints,
    this.suffix,
    this.textCapitalization = TextCapitalization.none,
    this.validator,
    this.onSaved,
    this.autovalidateMode,
    this.minLines,
    this.maxLines = 1,
  });

  final String label;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? helper;
  final String? error;
  final String? hint;
  final bool enabled;

  /// Reference codes and other data use Geist Mono.
  final bool monospace;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Passwords. Pair with [suffix] for a show / hide control.
  final bool obscureText;
  final Iterable<String>? autofillHints;

  /// Trailing control inside the field (48 dp target), e.g. show password.
  final Widget? suffix;
  final TextCapitalization textCapitalization;

  /// A few lines of writing (symptoms, notes): grows up to [maxLines].
  final int? minLines;
  final int? maxLines;

  /// Checks the value inside a [Form]: null when fine, else the message.
  final FormFieldValidator<String>? validator;
  final FormFieldSetter<String>? onSaved;

  /// Defaults to the enclosing [Form]'s.
  final AutovalidateMode? autovalidateMode;

  /// Text inset inside the field.
  static const _inset = 14.0;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final inputStyle = NomadTypography.styleFor(
      monospace ? NomadTypeTokens.monoM.withSize(15) : NomadTypeTokens.bodyM,
      color: c.inkPrimary,
    );
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(NomadRadiusTokens.input),
      borderSide: width == 0 ? BorderSide.none : BorderSide(color: color, width: width),
    );

    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          NomadText(label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          const SizedBox(height: 8),
          TextFormField(
            controller: controller,
            focusNode: focusNode,
            enabled: enabled,
            style: inputStyle,
            keyboardType: keyboardType,
            textInputAction: textInputAction,
            onChanged: onChanged,
            onFieldSubmitted: onSubmitted,
            obscureText: obscureText,
            minLines: minLines,
            maxLines: obscureText ? 1 : maxLines,
            autofillHints: autofillHints,
            textCapitalization: textCapitalization,
            autocorrect: !obscureText,
            enableSuggestions: !obscureText,
            validator: validator,
            onSaved: onSaved,
            autovalidateMode: autovalidateMode,
            forceErrorText: error,
            errorBuilder: (context, message) => _FlushLeft(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: NomadIcon(NomadGlyphs.alert, size: 16, color: c.signalSos),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: NomadText(message, spec: NomadTypeTokens.bodyS, color: c.signalSos),
                  ),
                ],
              ),
            ),
            // Keep the focused field 16 dp above the keyboard (handoff §4).
            scrollPadding: const EdgeInsets.all(16),
            decoration: InputDecoration(
              filled: true,
              fillColor: c.surfaceSunken,
              hintText: hint,
              suffixIcon: suffix,
              hintStyle: inputStyle.copyWith(color: c.inkTertiary),
              isDense: true,
              constraints: const BoxConstraints(minHeight: NomadSizeTokens.inputHeight),
              contentPadding: const EdgeInsets.symmetric(horizontal: _inset, vertical: 15),
              helper: helper == null
                  ? null
                  : _FlushLeft(
                      child: NomadText(helper!, spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
                    ),
              border: border(c.lineHairline, 0),
              enabledBorder: border(c.lineHairline, 0),
              disabledBorder: border(c.lineHairline, 0),
              focusedBorder: border(c.stateFocusRing, 2),
              errorBorder: border(c.signalSos, 1.5),
              focusedErrorBorder: border(c.signalSos, 2),
            ),
          ),
        ],
      ),
    );
  }
}

/// Helper and error sit flush with the field's edge, like the label: the
/// decorator indents them by the text inset, so they're moved back by it.
class _FlushLeft extends StatelessWidget {
  const _FlushLeft({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Transform.translate(
      offset: Offset(-NomadTextField._inset * (Directionality.of(context) == TextDirection.rtl ? -1 : 1), 0),
      child: child,
    ),
  );
}
