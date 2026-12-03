import 'package:nomad_core/nomad_core.dart';

import 'local_accounts.dart';

/// What the assistant may do with the signed-in person's own account. Never
/// passwords, recovery codes, roles or deleting: those stay in Me, behind the
/// password.
List<AssistantTool> profileAssistantTools(LocalAccounts accounts) {
  String? clean(Object? v) {
    final s = v == null ? '' : '$v'.trim();
    return s.isEmpty ? null : s;
  }

  return [
    AssistantTool(
      name: 'profile_get',
      description: "Reads the person's own account: name, email, phone, home city, role and since when.",
      run: (args, ctx) async {
        final me = accounts.current;
        if (me == null) return const AssistantResult('Using NOMAD offline, without an account.');
        return AssistantResult(
          [
            'Name: ${me.displayName}',
            'Email: ${me.email}',
            'Phone: ${me.phone ?? 'not added'}',
            'Home city: ${me.homeCity ?? 'not added'}',
            'Role: ${me.role.label}',
            'Account since ${me.createdAt.year}-${me.createdAt.month.toString().padLeft(2, '0')}',
          ].join('\n'),
        );
      },
    ),
    AssistantTool(
      name: 'profile_update',
      description: "Changes the person's own name, phone number or home city. Only pass what changes.",
      parameters: {
        'name': {'type': 'string'},
        'phone': {'type': 'string', 'description': 'With country code, e.g. +216 55 000 418.'},
        'home_city': {'type': 'string'},
      },
      confirm: (a) {
        final parts = [
          if (clean(a['name']) case final n?) 'your name to $n',
          if (clean(a['phone']) case final p?) 'your phone to $p',
          if (clean(a['home_city']) case final c?) 'your home city to $c',
        ];
        return 'Change ${parts.isEmpty ? 'your profile' : parts.join(', ')}?';
      },
      run: (args, ctx) async {
        final me = accounts.current;
        if (me == null) return const AssistantResult.failed('No account: using NOMAD offline.');
        final r = await accounts.updateProfile(
          name: clean(args['name']) ?? me.displayName,
          phone: clean(args['phone']) ?? me.phone,
          homeCity: clean(args['home_city']) ?? me.homeCity,
        );
        return r.ok ? const AssistantResult('Profile updated.') : AssistantResult.failed(r.problem!.message);
      },
    ),
    AssistantTool(
      name: 'account_sign_out',
      description: 'Signs the person out of NOMAD on this phone.',
      confirm: (_) => 'Sign out of NOMAD?',
      run: (args, ctx) async {
        await accounts.signOut();
        return const AssistantResult('Signed out.');
      },
    ),
  ];
}
