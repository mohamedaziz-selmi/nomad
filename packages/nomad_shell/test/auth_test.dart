import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_shell/nomad_shell.dart';
import 'package:nomad_shell/src/plan/plan_store.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'shell_test.dart' show FakeDevice, FakeLocation;

NomadModule _tab(String id, String label) => NomadModule(
  id: id,
  navigation: NavDestination(
    label: (_) => label,
    shortLabel: (_) => label,
    icon: const NomadIcon(NomadGlyphs.events),
    routePath: '/$id',
    rootBuilder: (_) => Material(child: Center(child: Text('$label root'))),
    order: 0,
  ),
);

Future<(PlaceholderAuthGateway, MemoryKeyValueStore)> pumpAuth(WidgetTester tester, {MemoryKeyValueStore? kv}) async {
  tester.view
    ..physicalSize = const Size(360 * 3, 760 * 3)
    ..devicePixelRatio = 3
    ..padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
  addTearDown(tester.view.reset);
  final store = kv ?? MemoryKeyValueStore();
  final auth = PlaceholderAuthGateway(store, latency: Duration.zero);
  await tester.pumpWidget(
    NomadApp(
      modules: [_tab('bookings', 'Bookings'), _tab('events', 'Events'), _tab('groups', 'Groups'), _tab('care', 'Care')],
      services: ShellServices(device: FakeDevice(), location: FakeLocation(), clock: () => DateTime(2026, 10, 10, 14)),
      storage: store,
      auth: auth,
    ),
  );
  await tester.pumpAndSettle();
  return (auth, store);
}

Future<void> finish(WidgetTester tester) => tester.pumpWidget(const SizedBox());

/// Forms are taller than the screen: scroll the control into view, then tap.
Future<void> tapText(WidgetTester tester, String s) async {
  await tester.scrollUntilVisible(find.text(s), 120, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(find.text(s));
  await tester.pumpAndSettle();
  await tester.tap(find.text(s));
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String label, String value) async {
  // Long forms: the field may not be built until it scrolls near the viewport.
  await tester.scrollUntilVisible(find.text(label), 120, scrollable: find.byType(Scrollable).first);
  final field = find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
    matching: find.byType(TextField),
  );
  await tester.enterText(field, value);
}

void main() {
  testWidgets('first run: welcome pages, SOS works before sign-in, the CTA grows into Create an account', (
    tester,
  ) async {
    await pumpAuth(tester);
    expect(find.text('One line for the whole trip.'), findsOneWidget);

    // Emergency is reachable before any account exists.
    await tester.tap(find.text('SOS'));
    await tester.pump();
    expect(find.text('EMERGENCY · WORKS OFFLINE'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(find.text("Carry what you'll need."), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Help in one tap.'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Create an account'));
    await tester.pumpAndSettle();
    expect(find.text('Create your account.'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('sign up: validation, recovery code, then into the app; the session survives a restart', (tester) async {
    final (auth, kv) = await pumpAuth(tester);
    await tapText(tester, 'I already have an account');
    await tapText(tester, 'Create an account');

    await tapText(tester, 'Create account');
    expect(find.text('Enter your name.'), findsOneWidget);
    expect(find.text('Enter your email.'), findsOneWidget);
    expect(find.text('Use at least 8 characters.'), findsOneWidget);

    await enter(tester, 'Name', 'Aziz');
    await enter(tester, 'Email', 'aziz@example.com');
    await enter(tester, 'Password', 'travelsafe');
    await tapText(tester, 'Create account');
    // The code comes first; the account isn't signed in until it's saved.
    expect(find.text('Save your recovery code.'), findsOneWidget);
    expect(find.text(PlaceholderAuthGateway.recoveryCode), findsOneWidget);
    expect(auth.session.value, isNull);
    await tapText(tester, "I've saved it. Continue");
    expect(find.byType(NomadNavBar), findsOneWidget);
    expect(auth.session.value?.displayName, 'Aziz');
    await finish(tester);

    // Reopen with the same storage: straight into the app.
    await pumpAuth(tester, kv: kv);
    expect(find.byType(NomadNavBar), findsOneWidget);
    await finish(tester);
  });

  testWidgets('sign in errors are shown in words, then continue offline', (tester) async {
    await pumpAuth(tester);
    await tapText(tester, 'I already have an account');

    await enter(tester, 'Email', 'aziz@example');
    await tapText(tester, 'Sign in');
    expect(find.text('Enter an email like name@example.com.'), findsOneWidget);

    await enter(tester, 'Email', 'aziz@example.com');
    await enter(tester, 'Password', 'wrong-password');
    await tapText(tester, 'Sign in');
    expect(find.text("That email and password don't match."), findsOneWidget);

    await tapText(tester, 'Continue offline');
    expect(find.byType(NomadNavBar), findsOneWidget);
    await finish(tester);
  });

  testWidgets('forgot password: recovery code resets it, a new code replaces it, then sign in', (tester) async {
    await pumpAuth(tester);
    await tapText(tester, 'I already have an account');
    await tapText(tester, 'Forgot password?');
    await tapText(tester, 'Reset password');
    expect(find.text('Enter the recovery code you saved.'), findsOneWidget);

    await enter(tester, 'Email', 'aziz@example.com');
    await enter(tester, 'Recovery code', 'WRONG');
    await enter(tester, 'New password', 'travelsafe');
    await tapText(tester, 'Reset password');
    expect(find.text("That email and recovery code don't match."), findsOneWidget);

    await enter(tester, 'Recovery code', 'test code 0000');
    await tapText(tester, 'Reset password');
    expect(find.text('Save your new code.'), findsOneWidget);
    await tapText(tester, 'Sign in');
    expect(find.byType(NomadNavBar), findsOneWidget);
    await finish(tester);
  });

  testWidgets('settings: theme switches instantly; sign out returns to sign in', (tester) async {
    final (auth, _) = await pumpAuth(tester);
    await auth.continueOffline();
    await tester.pumpAndSettle();
    ShellHost.of(tester.element(find.byType(NomadNavBar))).openSettings();
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
    // Section hairlines all run the full width, whatever their content.
    double sectionWidth(String title) =>
        tester.getSize(find.ancestor(of: find.text(title), matching: find.byType(Container)).first).width;
    expect(sectionWidth('APPEARANCE'), sectionWidth('MOTION'));
    expect(sectionWidth('LANGUAGE'), sectionWidth('MOTION'));

    await tester.tap(find.text('Light'));
    await tester.pump();
    expect(Theme.of(tester.element(find.byType(NomadNavBar))).brightness, Brightness.light);
    // The open sheet follows too (bottom sheets snapshot the theme when they open).
    expect(Theme.of(tester.element(find.text('Settings'))).brightness, Brightness.light);
    final sheet = tester.widget<Material>(
      find.ancestor(of: find.text('Settings'), matching: find.byType(Material)).first,
    );
    expect(sheet.color, NomadColors.light.surfaceSheet);

    await tester.tap(find.byType(Switch).first); // Reduce motion: the first switch.
    await tester.pump();
    expect(ReducedMotion.of(tester.element(find.byType(NomadNavBar))), isTrue);

    await tester.ensureVisible(find.text('Sign in or create an account'));
    await tester.tap(find.text('Sign in or create an account'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in.'), findsOneWidget, reason: 'onboarding was seen, so straight to sign in');
    await finish(tester);
  });

  testWidgets('each person has their own Journey; the plan from before accounts goes to the first one', (tester) async {
    final kv = MemoryKeyValueStore();
    PlanStore(kv).save(PlanStop(id: 'd', title: 'Dinner at Ramiro', place: 'Lisbon', day: DateTime(2026, 10, 10)));
    final (auth, _) = await pumpAuth(tester, kv: kv);
    // The gateway waits on a timer: let fake time run while it does.
    Future<void> as(String email) async {
      await auth.signOut();
      final signedIn = auth.signIn(email: email, password: 'x');
      await tester.pumpAndSettle();
      await signedIn;
      await tester.pumpAndSettle();
    }

    await as('amina@example.com');
    expect(find.text('Dinner at Ramiro', skipOffstage: false), findsOneWidget);
    expect(kv.read('core.plan.stops'), isNull, reason: 'adopted, so nobody else inherits it');

    await as('sami@example.com');
    expect(find.text('Dinner at Ramiro', skipOffstage: false), findsNothing);
    expect(find.text('Nothing planned yet.'), findsOneWidget);

    await as('amina@example.com');
    expect(find.text('Dinner at Ramiro', skipOffstage: false), findsOneWidget);
    await finish(tester);
  });
}
