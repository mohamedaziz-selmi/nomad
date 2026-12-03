import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../accounts/local_accounts.dart';
import '../accounts/user_account.dart';

/// Opens a Me form. Resolves to the confirmation to show on Me, if any.
Future<String?> showAccountSheet(BuildContext context, Widget Function(BuildContext) form) =>
    showNomadSheet<String>(context: context, builder: form);

/// Title, one sentence, then the form — the frame every account sheet shares.
class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.title, required this.sentence, required this.children});

  final String title;
  final String sentence;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsets.fromLTRB(m, 8, m, 24),
      children: [
        Semantics(header: true, child: NomadText(title, spec: NomadTypeTokens.displayS)),
        const SizedBox(height: 4),
        NomadText(sentence, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
        const SizedBox(height: 20),
        ...children,
      ],
    );
  }
}

// Edit profile ---------------------------------------------------------------

class EditProfileSheet extends StatefulWidget {
  const EditProfileSheet({super.key, required this.accounts});

  final LocalAccounts accounts;

  @override
  State<EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<EditProfileSheet> {
  late final _me = widget.accounts.current!;
  late final _name = TextEditingController(text: _me.displayName);
  late final _phone = TextEditingController(text: _me.phone);
  late final _city = TextEditingController(text: _me.homeCity);
  late final _email = TextEditingController(text: _me.email);
  final _form = GlobalKey<FormState>();
  AutovalidateMode _check = AutovalidateMode.disabled;

  /// What the account store refused (checked there, so the rules live once).
  /// Cleared as soon as that field is edited: a refusal still showing counts
  /// as invalid for `FormState.validate()`.
  String? _nameErr, _phoneErr;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _city.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    setState(() => _busy = true);
    final r = await widget.accounts.updateProfile(name: _name.text, phone: _phone.text, homeCity: _city.text);
    if (!mounted) return;
    if (r.ok) return Navigator.of(context).pop('Profile saved.');
    setState(() {
      _busy = false;
      switch (r.problem!) {
        case AccountProblem.invalidPhone:
          _phoneErr = r.problem!.message;
        default:
          _nameErr = r.problem!.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      autovalidateMode: _check,
      child: _SheetBody(
        title: 'Edit profile',
        sentence: 'Saved on this phone. Your group sees your name; nobody sees your phone number unless you share it.',
        children: [
          NomadTextField(
            label: 'Name',
            controller: _name,
            error: _nameErr,
            onChanged: (_) => _nameErr == null ? null : setState(() => _nameErr = null),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your name.' : null,
            autofillHints: const [AutofillHints.name],
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Email',
            controller: _email,
            enabled: false,
            helper: 'Your email signs you in, so it stays as it is.',
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Phone',
            controller: _phone,
            error: _phoneErr,
            onChanged: (_) => _phoneErr == null ? null : setState(() => _phoneErr = null),
            hint: '+216 55 000 418',
            helper: 'Optional.',
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Home city',
            controller: _city,
            hint: 'Tunis',
            helper: 'Optional. Where you usually live, never where you are.',
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 24),
          NomadButton(label: 'Save', expand: true, loading: _busy, onPressed: _save),
        ],
      ),
    );
  }
}

// Change password ------------------------------------------------------------

class ChangePasswordSheet extends StatefulWidget {
  const ChangePasswordSheet({super.key, required this.accounts});

  final LocalAccounts accounts;

  @override
  State<ChangePasswordSheet> createState() => _ChangePasswordSheetState();
}

class _ChangePasswordSheetState extends State<ChangePasswordSheet> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _form = GlobalKey<FormState>();
  AutovalidateMode _check = AutovalidateMode.disabled;

  /// What the account store refused (a wrong current password); cleared on edit.
  String? _currentErr, _nextErr;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    setState(() => _busy = true);
    final r = await widget.accounts.changePassword(current: _current.text, next: _next.text);
    if (!mounted) return;
    if (r.ok) return Navigator.of(context).pop('Password changed. Use the new one next time you sign in.');
    setState(() {
      _busy = false;
      if (r.problem == AccountProblem.weakPassword) {
        _nextErr = r.problem!.message;
      } else {
        _currentErr = r.problem!.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      autovalidateMode: _check,
      child: _SheetBody(
        title: 'Change password',
        sentence: 'Your recovery code still works afterwards.',
        children: [
          NomadPasswordField(
            controller: _current,
            label: 'Current password',
            error: _currentErr,
            onChanged: (_) => _currentErr == null ? null : setState(() => _currentErr = null),
            validator: (v) => (v ?? '').isEmpty ? 'Enter your current password.' : null,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          NomadPasswordField(
            controller: _next,
            label: 'New password',
            error: _nextErr,
            onChanged: (_) => _nextErr == null ? null : setState(() => _nextErr = null),
            validator: (v) => (v ?? '').length < 8 ? AccountProblem.weakPassword.message : null,
            helper: 'At least 8 characters.',
            newPassword: true,
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 24),
          NomadButton(label: 'Change password', expand: true, loading: _busy, onPressed: _save),
        ],
      ),
    );
  }
}

// Recovery code --------------------------------------------------------------

/// Password first, then the new code (the old one stops working).
class RecoveryCodeSheet extends StatefulWidget {
  const RecoveryCodeSheet({super.key, required this.accounts});

  final LocalAccounts accounts;

  @override
  State<RecoveryCodeSheet> createState() => _RecoveryCodeSheetState();
}

class _RecoveryCodeSheetState extends State<RecoveryCodeSheet> {
  final _password = TextEditingController();
  String? _err;
  String? _code;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    if (_password.text.isEmpty) return setState(() => _err = 'Enter your password.');
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await widget.accounts.renewRecoveryCode(password: _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _code = r.value;
      _err = r.problem?.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_code case final code?) {
      return _SheetBody(
        title: 'Your new recovery code',
        sentence: 'The old code no longer works.',
        children: [
          NomadSecretCode(code: code, caption: 'Shown once. Keep it somewhere safe, away from this phone.'),
          const SizedBox(height: 24),
          NomadButton(
            label: "I've saved it",
            expand: true,
            onPressed: () => Navigator.of(context).pop('New recovery code saved. The old one no longer works.'),
          ),
        ],
      );
    }
    return _SheetBody(
      title: 'New recovery code',
      sentence: "Lost the code from sign-up? Make a new one. It's the only way back in if you forget your password.",
      children: [
        NomadPasswordField(controller: _password, error: _err, onSubmitted: (_) => _make()),
        const SizedBox(height: 24),
        NomadButton(label: 'Make a new code', expand: true, loading: _busy, onPressed: _make),
      ],
    );
  }
}

// Delete account -------------------------------------------------------------

class DeleteAccountSheet extends StatefulWidget {
  const DeleteAccountSheet({super.key, required this.accounts});

  final LocalAccounts accounts;

  @override
  State<DeleteAccountSheet> createState() => _DeleteAccountSheetState();
}

class _DeleteAccountSheetState extends State<DeleteAccountSheet> {
  final _password = TextEditingController();
  String? _err;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (_password.text.isEmpty) return setState(() => _err = 'Enter your password to confirm.');
    setState(() {
      _busy = true;
      _err = null;
    });
    final navigator = Navigator.of(context);
    final r = await widget.accounts.deleteOwnAccount(password: _password.text);
    if (!mounted) return;
    // Signed out: the app returns to sign-in on its own.
    if (r.ok) return navigator.pop();
    setState(() {
      _busy = false;
      _err = r.problem!.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return _SheetBody(
      title: 'Delete your account',
      sentence: 'This removes it from this phone for good. It cannot be undone.',
      children: [
        NomadCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText('Also deleted', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
              const SizedBox(height: 6),
              for (final line in const [
                'Your medical card, emergency contacts, medicines and care plans',
                'Your sign-in history',
                'Anything else NOMAD stored under your name',
              ])
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: NomadText('·  $line', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        NomadPasswordField(controller: _password, error: _err, onSubmitted: (_) => unawaited(_delete())),
        const SizedBox(height: 24),
        NomadButton(
          label: 'Delete my account',
          variant: NomadButtonVariant.destructive,
          expand: true,
          loading: _busy,
          onPressed: () => unawaited(_delete()),
        ),
        const SizedBox(height: 4),
        NomadButton.ghost(label: 'Keep my account', expand: true, onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// For admins: the temporary password they just set, shown once.
class TemporaryPasswordSheet extends StatelessWidget {
  const TemporaryPasswordSheet({super.key, required this.name, required this.password});

  final String name;
  final String password;

  @override
  Widget build(BuildContext context) {
    return _SheetBody(
      title: 'Temporary password',
      sentence: "$name's old password no longer works.",
      children: [
        NomadSecretCode(
          code: password,
          label: 'Temporary password',
          caption: 'Shown once. Give it to $name in person; they can change it in Me.',
        ),
        const SizedBox(height: 24),
        NomadButton(label: 'Done', expand: true, onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}
