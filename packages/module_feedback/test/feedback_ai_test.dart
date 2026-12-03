import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:module_feedback/src/ai/feedback_ai_widgets.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// The NOMAD server stand-in: answers and keeps what it was asked.
class FakeAssistant implements FeedbackAssistant {
  final reviews = <ReviewDraftRequest>[];
  final replies = <ComplaintResponseRequest>[];
  final insights = <QualityInsightsRequest>[];
  final translations = <(List<String>, FeedbackLanguage)>[];
  FeedbackAiException? failure;

  @override
  Future<ReviewDraft> writeReview(ReviewDraftRequest request) async {
    reviews.add(request);
    if (failure != null) throw failure!;
    return ReviewDraft(
      title: 'Clean, friendly, weak breakfast',
      review: 'Draft ${reviews.length} for ${request.rating} stars.',
    );
  }

  @override
  Future<String> draftComplaintResponse(ComplaintResponseRequest request) async {
    replies.add(request);
    return 'Dear traveller, we are sorry about the delay.\n\nNOMAD Support';
  }

  @override
  Future<Translation> translate(List<String> texts, FeedbackLanguage target) async {
    translations.add((texts, target));
    if (failure != null) throw failure!;
    return Translation(texts: [for (final t in texts) '[${target.name}] $t'], source: 'French');
  }

  @override
  Future<QualityInsights> qualityInsights(QualityInsightsRequest request) async {
    insights.add(request);
    return QualityInsights(
      summary: 'Stays are praised; transport delays are the main problem.',
      strengths: const [InsightItem(title: 'Clean rooms', detail: 'Mentioned often.', evidence: 3)],
      issues: const [
        InsightItem(title: 'Bus delays', detail: 'Repeated.', evidence: 2, priority: InsightPriority.high),
      ],
      servicesToWatch: const [],
      recommendations: const [InsightItem(title: 'Call the operator', detail: 'Agree on notifications.')],
      generatedAt: DateTime(2026, 11, 3, 10, 30),
      reviewsAnalyzed: request.reviews.length,
      complaintsAnalyzed: request.complaints.length,
    );
  }
}

Widget _host(Widget child) => MaterialApp(
  theme: NomadTheme.light(),
  home: Scaffold(
    body: ListView(padding: const EdgeInsets.all(16), children: [child]),
  ),
);

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

final _complaint = Complaint(
  id: 'complaint-1',
  userId: 'traveler-1',
  serviceType: FeedbackServiceType.transport,
  serviceRef: 'bus-1',
  serviceName: 'Tunis → Sousse',
  category: 'Transport Delay',
  title: 'Bus was 3 hours late',
  description: 'Nobody told us.',
  priority: ComplaintPriority.high,
  status: ComplaintStatus.inProgress,
  createdAt: DateTime(2026, 10, 1),
  updatedAt: DateTime(2026, 10, 1),
);

void main() {
  setUp(() {
    // Phone-sized, tall enough for the panels.
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  testWidgets('review writer: drafts from notes and rating, edits, and only fills the form on “Use this review”', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final assistant = FakeAssistant();
    (String, String)? used;
    await tester.pumpWidget(
      _host(
        ReviewWriterPanel(
          assistant: assistant,
          rating: 4,
          serviceType: FeedbackServiceType.accommodation,
          serviceName: 'Alfama Loft',
          onUse: (title, review) => used = (title, review),
        ),
      ),
    );
    await _tapText(tester, 'Write with AI');

    // Too short: asked for more, nothing sent.
    await tester.enterText(find.byKey(const Key('ai-review-notes')), 'ok');
    await _tapKey(tester, 'ai-review-generate');
    expect(assistant.reviews, isEmpty);
    expect(find.textContaining('Write a few words'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('ai-review-notes')),
      'Hotel was clean, staff friendly, breakfast wasn’t good, location excellent.',
    );
    await _tapText(tester, 'Language: English');
    await tester.tap(find.text('Français').last);
    await tester.pumpAndSettle();
    await _tapKey(tester, 'ai-review-generate');

    final sent = assistant.reviews.single;
    expect(sent.rating, 4);
    expect(sent.language, FeedbackLanguage.french);
    expect(sent.serviceName, 'Alfama Loft');
    expect(find.text('Draft 1 for 4 stars.'), findsOneWidget);
    expect(used, isNull, reason: 'generating never fills or submits the form');

    // Regenerate, then edit by hand and use it.
    await _tapText(tester, 'Regenerate');
    expect(find.text('Draft 2 for 4 stars.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('ai-review-draft')), 'My own edited review.');
    await _tapKey(tester, 'ai-review-use');
    expect(used, ('Clean, friendly, weak breakfast', 'My own edited review.'));
  });

  testWidgets('review writer shows the server’s reason when it can’t help, and an honest note without AI', (
    tester,
  ) async {
    final assistant = FakeAssistant()..failure = const FeedbackAiException('You have used today’s AI requests.');
    await tester.pumpWidget(
      _host(
        ReviewWriterPanel(
          assistant: assistant,
          rating: 2,
          serviceType: FeedbackServiceType.transport,
          serviceName: 'Bus',
          initialNotes: 'Late and dirty bus, driver was kind.',
          onUse: (_, _) {},
        ),
      ),
    );
    await _tapText(tester, 'Write with AI');
    await _tapKey(tester, 'ai-review-generate');
    expect(find.text('You have used today’s AI requests.'), findsOneWidget);

    await tester.pumpWidget(
      _host(
        ReviewWriterPanel(
          key: const ValueKey('no-ai'),
          assistant: null,
          rating: 2,
          serviceType: FeedbackServiceType.transport,
          serviceName: 'Bus',
          onUse: (_, _) {},
        ),
      ),
    );
    await _tapText(tester, 'Write with AI');
    expect(find.textContaining('isn’t available in this build'), findsOneWidget);
  });

  testWidgets('complaint response: sends the full context, keeps internal notes apart, never sends by itself', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final assistant = FakeAssistant();
    String? reply;
    final at = DateTime(2026, 10, 1);
    ComplaintMessage message(String author, String text, ComplaintMessageType type) => ComplaintMessage(
      id: text,
      complaintId: 'complaint-1',
      authorId: author,
      message: text,
      messageType: type,
      createdAt: at,
      updatedAt: at,
    );
    await tester.pumpWidget(
      _host(
        ComplaintResponseAssistant(
          assistant: assistant,
          complaint: _complaint,
          loadMessages: () async => [
            message('traveler-1', 'Any news?', ComplaintMessageType.publicReply),
            message('support-1', 'Operator confirmed a fault.', ComplaintMessageType.internalNote),
          ],
          onUse: (text) => reply = text,
        ),
      ),
    );
    await _tapText(tester, '✨ Generate AI Response');

    final request = assistant.replies.single;
    expect(request.complaint.title, 'Bus was 3 hours late');
    expect(request.conversation.map((m) => m.message), ['Any news?']);
    expect(request.internalNotes.map((m) => m.message), ['Operator confirmed a fault.']);
    expect(find.textContaining('we are sorry about the delay'), findsOneWidget);
    expect(reply, isNull, reason: 'the draft is not put in the reply box until asked');

    await _tapKey(tester, 'ai-complaint-use');
    expect(reply, 'Dear traveller, we are sorry about the delay.\n\nNOMAD Support');
  });

  testWidgets('quality insights: analyses the current selection and shows grounded results', (tester) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final assistant = FakeAssistant();
    await tester.pumpWidget(
      _host(
        QualityInsightsPanel(
          assistant: assistant,
          reviews: const [],
          complaints: [_complaint],
          periodLabel: 'Last 30 days · Transport',
        ),
      ),
    );
    await _tapKey(tester, 'ai-insights-generate');

    expect(assistant.insights.single.periodLabel, 'Last 30 days · Transport');
    expect(assistant.insights.single.complaints.single.id, 'complaint-1');
    expect(find.text('Stays are praised; transport delays are the main problem.'), findsOneWidget);
    expect(find.text('Bus delays'), findsOneWidget);
    expect(find.text('HIGH PRIORITY'), findsOneWidget, reason: 'micro labels are upper-cased');
    expect(find.text('BASED ON 2 RECORDS'), findsOneWidget);
    expect(find.text('Call the operator'), findsOneWidget);
  });

  testWidgets('complaints tab: search and filters narrow the list, Clear filters brings it back', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = TravelDataStore();
    final repository = InMemoryFeedbackRepository();
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'traveler-1', displayName: 'Amina'));
    addTearDown(store.dispose);
    addTearDown(repository.dispose);
    addTearDown(session.dispose);
    // New complaints always start as pending.
    await repository.createComplaint(_complaint.copyWith(status: ComplaintStatus.pending));
    await repository.createComplaint(
      Complaint(
        id: 'complaint-2',
        userId: 'traveler-1',
        serviceType: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        serviceName: 'Lisbon city break',
        category: 'Payment',
        title: 'Charged twice',
        description: 'Two payments on my card.',
        priority: ComplaintPriority.medium,
        status: ComplaintStatus.pending,
        createdAt: DateTime(2026, 10, 2),
        updatedAt: DateTime(2026, 10, 2),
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
            permissions: const DenyFeedbackStaffAccess(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(TabBar).first, matching: find.text('Complaints')));
    await tester.pumpAndSettle();
    expect(find.text('Bus was 3 hours late'), findsOneWidget);
    expect(find.text('Charged twice'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('feedback-search')), 'card');
    await tester.pumpAndSettle();
    expect(find.text('Bus was 3 hours late'), findsNothing);
    expect(find.text('Charged twice'), findsOneWidget);
    expect(find.text('1 OF 2 COMPLAINTS'), findsOneWidget);

    await _tapText(tester, 'Clear filters');
    expect(find.text('Bus was 3 hours late'), findsOneWidget);

    await _tapText(tester, 'Category');
    await tester.tap(find.text('Transport Delay').last);
    await tester.pumpAndSettle();
    expect(find.text('Category: Transport Delay'), findsOneWidget);
    expect(find.text('Charged twice'), findsNothing);
    expect(find.text('Bus was 3 hours late'), findsOneWidget);
  });
}
