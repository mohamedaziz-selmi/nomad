import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:module_profile/src/me/me_home.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

Future<LocalAccounts> seeded() async {
  final accounts = LocalAccounts.inMemory(MemoryKeyValueStore());
  await accounts.signUp(name: 'Amina Ben Salah', email: 'amina@example.com', password: 'lisbon-2026');
  await accounts.signUp(name: 'Sami', email: 'sami@example.com', password: 'porto-2026');
  return accounts;
}

Future<void> pumpMe(WidgetTester tester, LocalAccounts accounts) async {
  tester.view
    ..physicalSize = const Size(390 * 3, 844 * 3)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: NomadTheme.dark(),
      home: MeHome(accounts: accounts),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String label, String value) async {
  final field = find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
    matching: find.byType(TextField),
  );
  await tester.enterText(field, value);
}

/// Taps [text] in the top-most scrollable (a sheet if one is open), scrolling
/// it into view first: lists build lazily.
Future<void> tapText(WidgetTester tester, String text) async {
  // Vertical only: the picture slides at the top swipe sideways.
  final scrollables = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
  if (find.text(text).evaluate().isEmpty) {
    await tester.scrollUntilVisible(find.text(text), 200, scrollable: scrollables.last, maxScrolls: 30);
  }
  await tester.ensureVisible(find.text(text).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Me shows the signed-in account; edit profile saves and confirms', (tester) async {
    final accounts = await seeded();
    await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026');
    await pumpMe(tester, accounts);

    expect(find.text('Amina Ben Salah'), findsOneWidget);
    expect(find.text('AS'), findsOneWidget);
    expect(find.widgetWithText(NomadPill, 'ADMIN'), findsOneWidget);
    expect(find.text('Not added'), findsNWidgets(2));

    await tapText(tester, 'Edit profile');
    await enter(tester, 'Phone', 'call me');
    await tapText(tester, 'Save');
    expect(find.text(AccountProblem.invalidPhone.message), findsOneWidget);
    await enter(tester, 'Phone', '+216 55 000 418');
    await enter(tester, 'Home city', 'Tunis');
    await tapText(tester, 'Save');
    expect(find.text('Profile saved.'), findsOneWidget);
    expect(find.text('Tunis'), findsOneWidget);
    expect(accounts.current!.phone, '+216 55 000 418');
  });

  testWidgets('change password: wrong current password is refused in words', (tester) async {
    final accounts = await seeded();
    await accounts.signIn(email: 'sami@example.com', password: 'porto-2026');
    await pumpMe(tester, accounts);
    expect(find.text('People on this phone'), findsNothing, reason: 'travellers have no admin section');

    await tapText(tester, 'Change your password');
    await enter(tester, 'Current password', 'not-it-at-all');
    await enter(tester, 'New password', 'faro-2026!');
    await tapText(tester, 'Change password');
    expect(find.text(AccountProblem.wrongPassword.message), findsOneWidget);

    await enter(tester, 'Current password', 'porto-2026');
    await tapText(tester, 'Change password');
    expect(find.textContaining('Password changed.'), findsOneWidget);
    await accounts.signOut();
    expect(await accounts.signIn(email: 'sami@example.com', password: 'faro-2026!'), isA<AuthSuccess>());
  });

  testWidgets('recovery code: password first, then the new code is shown once', (tester) async {
    final accounts = await seeded();
    await accounts.signIn(email: 'sami@example.com', password: 'porto-2026');
    await pumpMe(tester, accounts);
    await tapText(tester, 'Make a new one');
    await enter(tester, 'Password', 'porto-2026');
    await tapText(tester, 'Make a new code');
    expect(find.byType(NomadSecretCode), findsOneWidget);
    await tapText(tester, "I've saved it");
    expect(find.textContaining('New recovery code saved.'), findsOneWidget);
  });

  testWidgets('admin: people list, change a role, see it in their activity', (tester) async {
    final accounts = await seeded();
    await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026');
    await pumpMe(tester, accounts);

    await tapText(tester, 'People on this phone');
    expect(find.text('2 accounts · 1 admin · 0 staff'), findsOneWidget);
    expect(find.text('YOU'), findsOneWidget);

    await enter(tester, 'Search', 'sam');
    await tester.pumpAndSettle();
    expect(find.text('Amina Ben Salah'), findsNothing);

    await tapText(tester, 'Sami');
    await tapText(tester, 'Staff');
    expect(accounts.all.last.role, UserRole.staff);
    expect(find.text('Traveller to Staff · by Amina Ben Salah'), findsOneWidget);

    await tapText(tester, 'Set a temporary password');
    expect(find.text('Temporary password'), findsWidgets);
    await tapText(tester, 'Done');

    await tapText(tester, 'Delete account');
    await tapText(tester, 'Delete');
    expect(accounts.all, hasLength(1));
    expect(find.text('Sami'), findsNothing);
  });

  testWidgets('delete own account asks for the password, then signs out', (tester) async {
    final accounts = await seeded();
    await accounts.signIn(email: 'sami@example.com', password: 'porto-2026');
    await pumpMe(tester, accounts);
    await tapText(tester, 'Delete account');
    expect(find.text('Delete your account'), findsOneWidget);
    await enter(tester, 'Password', 'porto-2026');
    await tapText(tester, 'Delete my account');
    expect(accounts.session.value, isNull);
    expect(accounts.all, hasLength(1));
  });
}
