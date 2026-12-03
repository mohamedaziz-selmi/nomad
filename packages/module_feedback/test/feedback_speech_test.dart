import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:module_feedback/src/ai/feedback_ai_widgets.dart';
import 'package:module_feedback/src/speech/spoken_feedback.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'feedback_ai_test.dart' show FakeAssistant;

/// Records what would be read; "finishes" only when told.
class FakeSpeaker implements FeedbackSpeaker {
  final spoken = <(String id, String text, String? language)>[];
  int stops = 0;
  final _speaking = ValueNotifier<String?>(null);

  @override
  ValueListenable<String?> get speaking => _speaking;

  @override
  Future<void> speak(String id, String text, {String? language}) async {
    spoken.add((id, text, language));
    _speaking.value = id;
  }

  @override
  Future<void> stop() async {
    stops++;
    _speaking.value = null;
  }

  void finish() => _speaking.value = null;

  @override
  void dispose() => _speaking.dispose();
}

final _at = DateTime(2026, 11, 2, 9, 30);

final _review = ServiceReview(
  id: 'r1',
  userId: 'traveler-1',
  serviceType: FeedbackServiceType.travelPack,
  serviceRef: 'pack-lisbon',
  serviceName: 'Lisbon city break',
  rating: 4,
  title: 'Lovely few days',
  comment: 'Clean hotel, friendly guide',
  status: ReviewModerationStatus.published,
  createdAt: _at,
  updatedAt: _at,
  reviewerDisplayName: 'Amina',
);

void main() {
  test('the voice language is guessed from the text', () {
    expect(guessSpeechLanguage('The hotel was clean and the staff were very friendly.'), 'en-US');
    expect(guessSpeechLanguage('L’hôtel était très propre et le personnel est sympathique.'), 'fr-FR');
    expect(guessSpeechLanguage('El hotel estaba muy limpio, pero el desayuno no.'), 'es-ES');
    expect(guessSpeechLanguage('Das Hotel war sehr sauber und das Frühstück gut.'), 'de-DE');
    expect(guessSpeechLanguage('الفندق كان نظيفا جدا'), 'ar-SA');
    expect(guessSpeechLanguage('ok'), 'en-US');
  });

  test('what is read makes sense without the screen', () {
    expect(
      spokenReview(_review),
      '4 out of 5 stars for Lisbon city break, from Amina. Lovely few days. Clean hotel, friendly guide.',
    );
    final complaint = Complaint(
      id: 'c1',
      userId: 'traveler-1',
      serviceType: FeedbackServiceType.transport,
      serviceRef: 'b',
      serviceName: 'Bus',
      category: 'Transport Delay',
      title: 'Bus was late',
      description: 'd',
      priority: ComplaintPriority.high,
      status: ComplaintStatus.resolved,
      createdAt: _at,
      updatedAt: _at,
      resolution: 'A refund of the ticket was issued',
    );
    expect(
      spokenStatus(complaint, ['Status: In progress → Resolved', 'Public reply added']),
      'Your complaint, Bus was late. It is resolved. Last updated on 2/11/2026. '
      'Resolution: A refund of the ticket was issued. '
      'Latest updates: Status: In progress → Resolved. Public reply added.',
    );
    expect(spokenResolution(complaint), 'Resolution of your complaint: A refund of the ticket was issued.');
  });

  testWidgets('speaker icon reads a review, shows stop while reading, and only one item reads at a time', (
    tester,
  ) async {
    final speaker = FakeSpeaker();
    Widget button(String id) => SpeakButton(id: id, label: 'Read review aloud', text: () => spokenReview(_review));
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: FeedbackSpeech(
          speaker: speaker,
          child: Scaffold(body: Row(children: [button('a'), button('b')])),
        ),
      ),
    );
    expect(find.byIcon(Icons.volume_up_rounded), findsNWidgets(2));

    await tester.tap(find.byKey(const Key('speak-a')));
    await tester.pump();
    expect(speaker.spoken.single.$2, startsWith('4 out of 5 stars'));
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
    expect(find.byTooltip('Stop reading'), findsOneWidget);

    // Another item takes over; the first goes back to its speaker icon.
    await tester.tap(find.byKey(const Key('speak-b')));
    await tester.pump();
    expect(speaker.spoken.map((s) => s.$1), ['a', 'b']);
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);

    await tester.tap(find.byKey(const Key('speak-b')));
    await tester.pump();
    expect(speaker.stops, 1);
    expect(find.byIcon(Icons.stop_rounded), findsNothing);

    // Finishing on its own also resets the icon.
    await tester.tap(find.byKey(const Key('speak-a')));
    await tester.pump();
    speaker.finish();
    await tester.pump();
    expect(find.byIcon(Icons.stop_rounded), findsNothing);
  });

  testWidgets('without a speaker no icon is shown', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SpeakButton(id: 'x', text: () => 'hello'),
        ),
      ),
    );
    expect(find.byType(IconButton), findsNothing);
  });

  testWidgets('reviews tab and the complaint sheet have speaker icons; leaving stops reading', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final speaker = FakeSpeaker();
    final store = TravelDataStore();
    final repository = InMemoryFeedbackRepository();
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'traveler-1', displayName: 'Amina'));
    addTearDown(store.dispose);
    addTearDown(repository.dispose);
    addTearDown(session.dispose);
    await repository.saveReview(_review.copyWith(status: ReviewModerationStatus.pending));
    await repository.createComplaint(
      Complaint(
        id: 'c1',
        userId: 'traveler-1',
        serviceType: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        serviceName: 'Lisbon city break',
        category: 'Payment',
        title: 'Charged twice',
        description: 'Two payments.',
        priority: ComplaintPriority.medium,
        status: ComplaintStatus.pending,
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
            permissions: const DenyFeedbackStaffAccess(),
            speaker: speaker,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Reviews tab: the traveler's own review for the selected pack.
    final reviewSpeaker = find.byKey(const Key('speak-review-r1'));
    await tester.scrollUntilVisible(
      reviewSpeaker,
      250,
      scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(reviewSpeaker);
    await tester.pump();
    expect(speaker.spoken.last.$1, 'review-r1');

    // Complaint details open in a sheet (a new route): the reader is still there.
    await tester.tap(find.descendant(of: find.byType(TabBar).first, matching: find.text('Complaints')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Charged twice'));
    await tester.tap(find.text('Charged twice'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('speak-status-c1')));
    await tester.pump();
    expect(speaker.spoken.last.$2, startsWith('Your complaint, Charged twice. It is pending.'));

    final stopsBefore = speaker.stops;
    await tester.pumpWidget(const SizedBox());
    expect(speaker.stops, greaterThan(stopsBefore), reason: 'closing Feedback stops reading');
  });

  testWidgets('an AI response is read in the language it was written in', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2600)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final speaker = FakeSpeaker();
    final complaint = Complaint(
      id: 'c9',
      userId: 'traveler-1',
      serviceType: FeedbackServiceType.transport,
      serviceRef: 'b',
      serviceName: 'Bus',
      category: 'Transport Delay',
      title: 'Late',
      description: 'Late bus',
      priority: ComplaintPriority.high,
      status: ComplaintStatus.inProgress,
      createdAt: _at,
      updatedAt: _at,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: FeedbackSpeech(
          speaker: speaker,
          child: Scaffold(
            body: ListView(
              children: [
                ComplaintResponseAssistant(
                  assistant: FakeAssistant(),
                  complaint: complaint,
                  loadMessages: () async => const [],
                  onUse: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Language: English'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Français').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('✨ Generate AI Response'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('speak-ai-response-c9')));
    await tester.tap(find.byKey(const Key('speak-ai-response-c9')));
    await tester.pump();
    expect(speaker.spoken.single.$2, contains('we are sorry about the delay'));
    expect(speaker.spoken.single.$3, 'fr-FR');
  });

  testWidgets('the device speaker drives flutter_tts: language, speak and stop', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (call) async {
      calls.add(call);
      return switch (call.method) {
        'isLanguageAvailable' => call.arguments == 'fr-FR',
        'speak' => 1,
        _ => 1,
      };
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter_tts'), null),
    );

    final speaker = DeviceFeedbackSpeaker();
    addTearDown(speaker.dispose);
    await speaker.speak('a', 'Bonjour, nous sommes désolés.', language: 'fr-FR');
    expect(speaker.speaking.value, 'a');
    expect(
      calls.map((c) => c.method),
      containsAllInOrder(['stop', 'setSpeechRate', 'isLanguageAvailable', 'setLanguage', 'speak']),
    );
    expect(calls.firstWhere((c) => c.method == 'setLanguage').arguments, 'fr-FR');

    // A language the phone lacks keeps the current voice instead of failing.
    calls.clear();
    await speaker.speak('b', 'Das Hotel war sehr sauber und gut.');
    expect(calls.map((c) => c.method), isNot(contains('setLanguage')));
    expect(calls.map((c) => c.method), contains('speak'));

    await speaker.stop();
    expect(speaker.speaking.value, isNull);
    expect(calls.last.method, 'stop');
  });
}
