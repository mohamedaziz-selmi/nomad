import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../services/shell_services.dart';
import 'auth_scaffold.dart';

/// Auth routes (outside the tab shell; SOS still on top).
abstract final class AuthRoutes {
  static const welcome = '/welcome';
  static const signIn = '/sign-in';
  static const signUp = '/sign-up';
  static const forgot = '/forgot-password';
  static const all = {welcome, signIn, signUp, forgot};
}

/// The checks behind the sign-in forms, as [FormField] validators: each
/// returns null when the value is fine, else what to fix.
abstract final class AuthValidators {
  static final _emailShape = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static String? email(String? v) => (v ?? '').trim().isEmpty
      ? 'Enter your email.'
      : _emailShape.hasMatch(v!.trim())
      ? null
      : 'Enter an email like name@example.com.';

  static String? newPassword(String? v) => (v ?? '').length < 8 ? 'Use at least 8 characters.' : null;

  static FormFieldValidator<String> required(String message) =>
      (v) => (v ?? '').trim().isEmpty ? message : null;
}

// Welcome ---------------------------------------------------------------------

/// First run: three short pages over the journey art, then create an account
/// or sign in. One page position drives everything: the art crossfades, the
/// dots stretch, and the round "next" key grows into "Create an account" on
/// the last page — the same control, never swapped. Swipe or tap.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final PageController _pages = PageController();

  static const _content = [
    (
      'Your journey',
      'One line for the whole trip.',
      'Bookings, events and groups fall into place by time. Now is always marked, and the next stop is one tap away.',
    ),
    (
      'Your kit',
      "Carry what you'll need.",
      'Tickets, bookings, your passport and medical card, kept on this phone and ready offline.',
    ),
    (
      'Your safety',
      'Help in one tap.',
      'The red key is on every screen, even before you sign in. It opens your dialer and shows your saved details, offline.',
    ),
  ];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  double get _page => _pages.hasClients && _pages.position.haveDimensions ? _pages.page ?? 0 : 0;

  void _leave(String route) {
    ShellScope.of(context).settings.onboarded = true;
    context.go(route);
  }

  void _next() {
    final motion = NomadMotion.of(context);
    final p = _page.round();
    if (p >= _content.length - 1) {
      _leave(AuthRoutes.signUp);
    } else if (motion.reduced) {
      _pages.jumpToPage(p + 1);
    } else {
      unawaited(_pages.animateToPage(p + 1, duration: motion.driftMedium, curve: motion.driftCurve));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    final mq = MediaQuery.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final art = dark
        ? const [NomadArt.travellingDark, NomadArt.restNight, NomadArt.preparingDark]
        : const [NomadArt.valleyLight, NomadArt.restDay, NomadArt.preparingLight];
    final artHeight = l.largeText ? mq.size.height * 0.28 : mq.size.height * 0.46;

    return Material(
      color: c.surfaceGround,
      child: AnimatedBuilder(
        animation: _pages,
        builder: (context, _) {
          final page = _page;
          final grow = (page - (_content.length - 2)).clamp(0.0, 1.0);
          return Stack(
            children: [
              // Art layers crossfade with the page position.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: artHeight,
                child: ExcludeSemantics(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: c.surfaceSunken),
                      for (var i = 0; i < art.length; i++)
                        Opacity(
                          opacity: (1 - (page - i).abs()).clamp(0.0, 1.0),
                          child: Image(
                            image: art[i].provider(cacheWidth: (mq.size.width * mq.devicePixelRatio).round()),
                            fit: BoxFit.cover,
                            alignment: art[i].alignment,
                          ),
                        ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment(0, -0.4),
                            colors: [Color(0x6B000000), Color(0x00000000)],
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: 120,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [c.surfaceGround.withValues(alpha: 0), c.surfaceGround],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: mq.padding.top + 4,
                left: l.screenMargin - 8,
                child: page < _content.length - 1.5
                    ? _OnArt(
                        child: NomadButton.ghost(
                          label: 'Skip',
                          compact: true,
                          onPressed: () => _pages.jumpToPage(_content.length - 1),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              Positioned.fill(
                top: artHeight - 40,
                child: SafeArea(
                  top: false,
                  child: Column(
                    children: [
                      Expanded(
                        child: PageView(
                          controller: _pages,
                          children: [
                            for (final (i, (kicker, title, body)) in _content.indexed)
                              SingleChildScrollView(
                                padding: EdgeInsets.symmetric(horizontal: l.screenMargin),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    NomadText(
                                      '${i + 1} / ${_content.length} · $kicker',
                                      spec: NomadTypeTokens.labelKicker,
                                      color: c.inkTertiary,
                                    ),
                                    const SizedBox(height: 8),
                                    Semantics(header: true, child: NomadText(title, spec: NomadTypeTokens.displayM)),
                                    const SizedBox(height: 10),
                                    NomadText(body, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      _Dots(page: page, count: _content.length),
                      const SizedBox(height: 16),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: l.screenMargin),
                        child: LayoutBuilder(
                          builder: (context, box) => _MorphingCta(
                            grow: grow,
                            maxWidth: box.maxWidth,
                            label: 'Create an account',
                            onTap: _next,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      NomadButton.ghost(label: 'I already have an account', onPressed: () => _leave(AuthRoutes.signIn)),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Keeps light-on-dark legibility for controls laid over the art.
class _OnArt extends StatelessWidget {
  const _OnArt({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(data: NomadTheme.dark(), child: child);
}

class _Dots extends StatelessWidget {
  const _Dots({required this.page, required this.count});

  final double page;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      label: 'Page ${page.round() + 1} of $count',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            Builder(
              builder: (context) {
                final on = (1 - (page - i).abs()).clamp(0.0, 1.0);
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: 8 + 14 * on,
                  height: 8,
                  decoration: BoxDecoration(
                    color: Color.lerp(c.lineStrong, c.accentMeadow, on),
                    borderRadius: BorderRadius.circular(4),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// The round next key that becomes the primary button. [grow] 0 → 1.
class _MorphingCta extends StatelessWidget {
  const _MorphingCta({required this.grow, required this.maxWidth, required this.label, required this.onTap});

  final double grow;
  final double maxWidth;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final g = Curves.easeInOut.transform(grow);
    const size = 56.0;
    final width = size + (maxWidth - size) * g;
    final radius = 28 - (28 - NomadRadiusTokens.button) * g;
    return Semantics(
      button: true,
      label: grow > 0.5 ? label : 'Next',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Align(
          child: Container(
            width: width,
            height: size,
            decoration: BoxDecoration(color: c.actionPrimaryBg, borderRadius: BorderRadius.circular(radius)),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Opacity(
                  opacity: (1 - g * 2).clamp(0.0, 1.0),
                  child: Transform.flip(
                    flipX: true,
                    child: NomadIcon(NomadGlyphs.back, size: 24, color: c.actionPrimaryFg, strokeWidth: 2.2),
                  ),
                ),
                Opacity(
                  opacity: ((g - 0.5) * 2).clamp(0.0, 1.0),
                  child: NomadText(
                    label,
                    spec: NomadTypeTokens.labelM.withSize(16),
                    color: c.actionPrimaryFg,
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Sign in ---------------------------------------------------------------------

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();

  /// Quiet until the first try; then each field re-checks as it's corrected.
  AutovalidateMode _check = AutovalidateMode.disabled;
  String? _formErr;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = ShellScope.of(context).auth!;
    setState(() => _formErr = null);
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    final r = await auth.signIn(email: _email.text, password: _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r is AuthFailure) _formErr = authErrorText(r.error);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = ShellScope.of(context);
    final c = context.nomadColors;
    return AuthScaffold(
      kicker: 'Welcome back',
      title: 'Sign in.',
      sentence: 'Your journey, kit and emergency details are already on this phone.',
      gateway: scope.auth,
      onBack: scope.settings.onboarded ? null : () => context.go(AuthRoutes.welcome),
      children: [
        Form(
          key: _form,
          autovalidateMode: _check,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NomadTextField(
                  label: 'Email',
                  controller: _email,
                  validator: AuthValidators.email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 16),
                NomadPasswordField(
                  controller: _password,
                  validator: (v) => (v ?? '').isEmpty ? 'Enter your password.' : null,
                  onSubmitted: (_) => _submit(),
                ),
              ],
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: NomadButton.ghost(
            label: 'Forgot password?',
            compact: true,
            onPressed: () => context.push(AuthRoutes.forgot),
          ),
        ),
        if (_formErr case final e?) ...[const SizedBox(height: 4), AuthMessage(e), const SizedBox(height: 12)],
        const SizedBox(height: 8),
        NomadButton(label: 'Sign in', expand: true, loading: _busy, onPressed: _submit),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(child: Container(height: 1, color: c.lineHairline)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: NomadText('or', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
            ),
            Expanded(child: Container(height: 1, color: c.lineHairline)),
          ],
        ),
        const SizedBox(height: 12),
        NomadButton.secondary(label: 'Create an account', expand: true, onPressed: () => context.go(AuthRoutes.signUp)),
        const SizedBox(height: 4),
        NomadButton.ghost(
          label: 'Continue offline',
          expand: true,
          onPressed: () => unawaited(scope.auth!.continueOffline()),
        ),
        NomadText(
          'No account needed. Everything stays on this phone; sign in later to sync.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkTertiary,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

// Sign up ---------------------------------------------------------------------

class SignUpScreen extends StatefulWidget {
  const SignUpScreen({super.key});

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  AutovalidateMode _check = AutovalidateMode.disabled;
  String? _formErr;
  bool _busy = false;

  /// Set once the account exists: the code is shown before signing in.
  String? _recoveryCode;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = ShellScope.of(context).auth!;
    setState(() => _formErr = null);
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    final r = await auth.signUp(name: _name.text, email: _email.text, password: _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      switch (r) {
        case AuthFailure(:final error):
          _formErr = authErrorText(error);
        case AuthSuccess(:final recoveryCode):
          _recoveryCode = recoveryCode;
      }
    });
    // A gateway without recovery codes (e.g. a server) signs in straight away.
    if (r is AuthSuccess && r.recoveryCode == null) await _enter();
  }

  /// After the code is saved: sign in with what was just typed.
  Future<void> _enter() async {
    setState(() {
      _busy = true;
      _formErr = null;
    });
    final r = await ShellScope.of(context).auth!.signIn(email: _email.text, password: _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r is AuthFailure) _formErr = authErrorText(r.error);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = ShellScope.of(context);
    final c = context.nomadColors;
    if (_recoveryCode case final code?) {
      return AuthScaffold(
        kicker: 'Account created',
        title: 'Save your recovery code.',
        sentence: 'There is no email reset: if you forget your password, this code is the only way back in.',
        gateway: scope.auth,
        children: [
          NomadSecretCode(code: code, caption: 'Shown once. Write it down or keep it in your password manager.'),
          if (_formErr case final e?) ...[const SizedBox(height: 16), AuthMessage(e)],
          const SizedBox(height: 24),
          NomadButton(label: "I've saved it. Continue", expand: true, loading: _busy, onPressed: _enter),
        ],
      );
    }
    return AuthScaffold(
      kicker: 'New traveller',
      title: 'Create your account.',
      sentence: 'Your account lives on this phone: your journey, kit and medical details stay yours, even offline.',
      gateway: scope.auth,
      onBack: () => context.go(scope.settings.onboarded ? AuthRoutes.signIn : AuthRoutes.welcome),
      children: [
        Form(
          key: _form,
          autovalidateMode: _check,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NomadTextField(
                  label: 'Name',
                  controller: _name,
                  validator: AuthValidators.required('Enter your name.'),
                  helper: 'How your group sees you.',
                  autofillHints: const [AutofillHints.name],
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 16),
                NomadTextField(
                  label: 'Email',
                  controller: _email,
                  validator: AuthValidators.email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 16),
                NomadPasswordField(
                  controller: _password,
                  validator: AuthValidators.newPassword,
                  helper: 'At least 8 characters.',
                  newPassword: true,
                  onSubmitted: (_) => _submit(),
                ),
              ],
            ),
          ),
        ),
        if (_formErr case final e?) ...[const SizedBox(height: 16), AuthMessage(e)],
        const SizedBox(height: 20),
        NomadButton(label: 'Create account', expand: true, loading: _busy, onPressed: _submit),
        const SizedBox(height: 4),
        NomadButton.ghost(
          label: 'I already have an account',
          expand: true,
          onPressed: () => context.go(AuthRoutes.signIn),
        ),
        const SizedBox(height: 8),
        NomadText(
          'NOMAD never shares your location. The SOS key only opens your dialer.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkTertiary,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

// Forgot password -------------------------------------------------------------

/// No email server: the recovery code from sign-up resets the password, then
/// a fresh code replaces it (each code works once).
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  AutovalidateMode _check = AutovalidateMode.disabled;
  String? _formErr;
  bool _busy = false;
  String? _newCode;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = ShellScope.of(context).auth!;
    setState(() => _formErr = null);
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    final r = await auth.resetPassword(email: _email.text, recoveryCode: _code.text, newPassword: _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      switch (r) {
        case AuthFailure(:final error):
          _formErr = error == AuthError.invalidCredentials
              ? "That email and recovery code don't match."
              : authErrorText(error);
        case AuthSuccess(:final recoveryCode):
          _newCode = recoveryCode ?? '';
      }
    });
  }

  Future<void> _enter() async {
    setState(() {
      _busy = true;
      _formErr = null;
    });
    final r = await ShellScope.of(context).auth!.signIn(email: _email.text, password: _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r is AuthFailure) _formErr = authErrorText(r.error);
    });
  }

  void _back() => context.canPop() ? context.pop() : context.go(AuthRoutes.signIn);

  @override
  Widget build(BuildContext context) {
    final scope = ShellScope.of(context);
    if (_newCode case final code?) {
      return AuthScaffold(
        kicker: 'Password changed',
        title: 'Save your new code.',
        sentence: 'Your old recovery code no longer works. This one replaces it.',
        gateway: scope.auth,
        children: [
          if (code.isNotEmpty)
            NomadSecretCode(code: code, caption: 'Shown once. Keep it somewhere safe, away from this phone.'),
          if (_formErr case final e?) ...[const SizedBox(height: 16), AuthMessage(e)],
          const SizedBox(height: 24),
          NomadButton(label: 'Sign in', expand: true, loading: _busy, onPressed: _enter),
        ],
      );
    }
    return AuthScaffold(
      kicker: 'Password',
      title: 'Reset your password.',
      sentence: 'Use the recovery code you saved when you created your account.',
      gateway: scope.auth,
      onBack: _back,
      children: [
        Form(
          key: _form,
          autovalidateMode: _check,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NomadTextField(
                label: 'Email',
                controller: _email,
                validator: AuthValidators.email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 16),
              NomadTextField(
                label: 'Recovery code',
                controller: _code,
                validator: AuthValidators.required('Enter the recovery code you saved.'),
                hint: 'XXXX-XXXX-XXXX',
                monospace: true,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 16),
              NomadPasswordField(
                controller: _password,
                label: 'New password',
                validator: AuthValidators.newPassword,
                helper: 'At least 8 characters.',
                newPassword: true,
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
        if (_formErr case final e?) ...[const SizedBox(height: 16), AuthMessage(e)],
        const SizedBox(height: 20),
        NomadButton(label: 'Reset password', expand: true, loading: _busy, onPressed: _submit),
        const SizedBox(height: 12),
        NomadText(
          'Lost the code too? An admin on this phone can set a temporary password for you.',
          spec: NomadTypeTokens.bodyS,
          color: context.nomadColors.inkTertiary,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
