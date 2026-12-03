import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:module_feedback/src/ai/feedback_ai_widgets.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'feedback_ai_test.dart' show FakeAssistant;

class _Staff implements FeedbackPermissionService {
  @override
  bool canManageQuality(NomadSession? session) => true;
}

Widget _host(Widget child) => MaterialApp(
  theme: NomadTheme.light(),
  home: Scaffold(
    body: ListView(padding: const EdgeInsets.all(16), children: [child]),
  ),
);

Future<void> _pick(WidgetTester tester, String panel, String language) async {
  await tester.ensureVisible(find.byKey(Key('translate-$panel')));
  await tester.tap(find.byKey(Key('translate-$panel')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(language).last);
  await tester.pumpAndSettle();
}

final _at = DateTime(2026, 11, 2);
const _breakfast = 'Le petit-déjeuner était froid.';

void main() {
  testWidgets('translates the non-empty fields under the original, keeps each language, and hides', (tester) async {
    final assistant = FakeAssistant();
    await tester.pumpWidget(
      _host(TranslationPanel(assistant: assistant, id: 'r1', fields: const [('Title', ''), ('Comment', _breakfast)])),
    );
    expect(find.text('Translate'), findsOneWidget);

    await _pick(tester, 'r1', 'English');
    expect(assistant.translations.single.$1, [_breakfast], reason: 'empty fields are not sent');
    expect(assistant.translations.single.$2, FeedbackLanguage.english);
    expect(find.text('TRANSLATED FROM FRENCH TO ENGLISH BY AI'), findsOneWidget);
    expect(find.text('[english] $_breakfast'), findsOneWidget);
    expect(find.text('Translated: English'), findsOneWidget);

    await _pick(tester, 'r1', 'العربية');
    expect(find.text('[arabic] $_breakfast'), findsOneWidget);
    final direction = tester.widget<Directionality>(
      find.ancestor(of: find.text('[arabic] $_breakfast'), matching: find.byType(Directionality)).first,
    );
    expect(direction.textDirection, TextDirection.rtl, reason: 'Arabic reads right to left');

    // Back to English: already translated, no new request.
    await _pick(tester, 'r1', 'English');
    expect(assistant.translations, hasLength(2));

    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(find.text('[english] $_breakfast'), findsNothing);
    expect(find.text('Translate'), findsOneWidget);
  });

  testWidgets('a failed translation explains; without AI or text there is no button', (tester) async {
    final failing = FakeAssistant()..failure = const FeedbackAiException('You have used today’s AI requests.');
    await tester.pumpWidget(_host(TranslationPanel(assistant: failing, id: 'x', fields: const [('Comment', 'Hola')])));
    await _pick(tester, 'x', 'English');
    expect(find.text('You have used today’s AI requests.'), findsOneWidget);

    await tester.pumpWidget(_host(const TranslationPanel(assistant: null, id: 'y', fields: [('Comment', 'Hola')])));
    expect(find.byKey(const Key('translate-y')), findsNothing);
    await tester.pumpWidget(
      _host(TranslationPanel(assistant: FakeAssistant(), id: 'z', fields: const [('Comment', ' ')])),
    );
    expect(find.byKey(const Key('translate-z')), findsNothing);
  });

  testWidgets('staff can translate in Moderate reviews and on complaints, messages included', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2600)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final assistant = FakeAssistant();
    final store = TravelDataStore();
    final repository = InMemoryFeedbackRepository();
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'support-1', displayName: 'Support'));
    addTearDown(store.dispose);
    addTearDown(repository.dispose);
    addTearDown(session.dispose);
    await repository.saveReview(
      ServiceReview(
        id: 'r1',
        userId: 'traveler-1',
        serviceType: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        serviceName: 'Lisbon city break',
        rating: 2,
        title: 'Décevant',
        comment: 'Le guide était en retard.',
        status: ReviewModerationStatus.pending,
        createdAt: _at,
        updatedAt: _at,
        reviewerDisplayName: 'Amina',
      ),
    );
    await repository.createComplaint(
      Complaint(
        id: 'c1',
        userId: 'traveler-1',
        serviceType: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        serviceName: 'Lisbon city break',
        category: 'Payment',
        title: 'Débité deux fois',
        description: 'Paiement en double.',
        priority: ComplaintPriority.medium,
        status: ComplaintStatus.pending,
        createdAt: _at,
        updatedAt: _at,
      ),
    );
    await repository.addTravelerMessage(
      'c1',
      ComplaintMessage(
        id: '',
        complaintId: 'c1',
        authorId: 'traveler-1',
        authorDisplayName: 'Amina',
        message: 'Des nouvelles ?',
        messageType: ComplaintMessageType.publicReply,
        createdAt: _at,
        updatedAt: _at,
      ),
    );

    await tester.pumpWidget(
      TravelDataScope(
        store: store,
        child: MaterialApp(
          theme: NomadTheme.light(),
          home: FeedbackSupportHome(
            session: session,
            repository: repository,
            permissions: _Staff(),
            assistant: assistant,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Switch tabs through their controllers (the tab bars sit under a pinned header).
    DefaultTabController.of(tester.element(find.byType(TabBarView).first)).animateTo(3);
    await tester.pumpAndSettle();
    final qualityTabs = tester.widget<TabBar>(find.byType(TabBar).last).controller!;
    qualityTabs.animateTo(1); // Complaints (staff): the traveler's messages are translated too.
    await tester.pumpAndSettle();
    await _pick(tester, 'complaint-c1', 'English');
    expect(assistant.translations.last.$1, ['Débité deux fois', 'Paiement en double.', 'Des nouvelles ?']);
    expect(find.text('[english] Des nouvelles ?'), findsOneWidget);
    expect(find.text('MESSAGE FROM AMINA'), findsOneWidget);

    // Moderate reviews.
    qualityTabs.animateTo(2);
    await tester.pumpAndSettle();
    await _pick(tester, 'review-r1', 'Español');
    expect(assistant.translations.last.$1, ['Décevant', 'Le guide était en retard.']);
    expect(assistant.translations.last.$2, FeedbackLanguage.spanish);
    expect(find.text('[spanish] Le guide était en retard.'), findsOneWidget);
  });
}
