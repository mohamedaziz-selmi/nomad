import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'placeholder_auth.dart';

/// Shared frame for sign-in / sign-up / reset: back control, kicker, title,
/// one sentence, then the form. Keeps the SOS corner free (emergency works
/// before sign-in).
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.kicker,
    required this.title,
    required this.children,
    this.sentence,
    this.onBack,
    this.gateway,
  });

  final String kicker;
  final String title;
  final String? sentence;
  final VoidCallback? onBack;
  final List<Widget> children;

  /// Shows the prototype notice when this is the placeholder gateway.
  final AuthGateway? gateway;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    return Material(
      color: c.surfaceGround,
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(l.screenMargin, 4, l.screenMargin, 32),
          children: [
            Padding(
              padding: EdgeInsets.only(right: l.sosReserveWidth - l.screenMargin),
              child: SizedBox(
                height: 56,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: onBack == null
                      ? null
                      : Semantics(
                          button: true,
                          label: MaterialLocalizations.of(context).backButtonTooltip,
                          excludeSemantics: true,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: onBack,
                            child: SizedBox.square(
                              dimension: 48,
                              child: Center(child: NomadIcon(NomadGlyphs.back, size: 22, color: c.inkPrimary)),
                            ),
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            NomadText(kicker, spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
            const SizedBox(height: 6),
            Semantics(
              header: true,
              child: NomadText(title, spec: l.largeText ? NomadTypeTokens.displayM : NomadTypeTokens.displayL),
            ),
            if (sentence != null) ...[
              const SizedBox(height: 10),
              NomadText(sentence!, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
            ],
            const SizedBox(height: 28),
            ...children,
            if (gateway is PlaceholderAuthGateway) ...[
              const SizedBox(height: 28),
              NomadText(
                'Prototype · no server yet · any password works',
                spec: NomadTypeTokens.labelMicro,
                color: c.inkTertiary,
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Form-level error: icon + one sentence (never colour alone).
class AuthMessage extends StatelessWidget {
  const AuthMessage(this.text, {super.key, this.error = true});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final color = error ? c.signalSos : c.accentMeadow;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: error ? c.badgeCancelBg : c.stateSelectedBg,
          borderRadius: BorderRadius.circular(NomadRadiusTokens.input),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadIcon(error ? NomadGlyphs.alert : NomadGlyphs.check, size: 18, color: color),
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

/// Copy for each [AuthError].
String authErrorText(AuthError e) => switch (e) {
  AuthError.invalidEmail => 'Enter an email like name@example.com.',
  AuthError.invalidCredentials => "That email and password don't match.",
  AuthError.emailInUse => 'An account already uses this email. Sign in instead.',
  AuthError.weakPassword => 'Use at least 8 characters for your password.',
  AuthError.tooManyAttempts => 'Too many tries in a row. Wait a minute, then try again.',
  AuthError.accountDisabled => 'This account is turned off on this phone. Ask the person who manages NOMAD here.',
  AuthError.network => 'No connection. You can continue offline and sign in later.',
  AuthError.unknown => 'Something went wrong. Try again.',
};
