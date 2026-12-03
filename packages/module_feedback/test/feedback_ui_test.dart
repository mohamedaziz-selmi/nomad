import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

class _StaffPermissions implements FeedbackPermissionService {
  @override
  bool canManageQuality(NomadSession? session) => session?.userId == 'support-1';
}

Widget _app({
  required TravelDataStore store,
  required InMemoryFeedbackRepository repository,
  required ValueNotifier<NomadSession?> session,
  FeedbackPermissionService permissions = const DenyFeedbackStaffAccess(),
}) => TravelDataScope(
  store: store,
  child: MaterialApp(
    theme: NomadTheme.light(),
    home: FeedbackSupportHome(session: session, repository: repository, permissions: permissions),
  ),
);

void main() {
  testWidgets('quality tab is hidden for travelers and appears for an authorized staff session', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = TravelDataStore();
    final repository = InMemoryFeedbackRepository();
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'traveler-1', displayName: 'Amina'));
    addTearDown(store.dispose);
    addTearDown(repository.dispose);
    addTearDown(session.dispose);

    await tester.pumpWidget(
      _app(store: store, repository: repository, session: session, permissions: _StaffPermissions()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Feedback & Support'), findsOneWidget);
    expect(find.descendant(of: find.byType(TabBar).first, matching: find.text('Quality')), findsNothing);
    expect(find.text('Reviews'), findsOneWidget);
    expect(find.text('Complaints'), findsOneWidget);
    expect(find.text('Follow-up'), findsOneWidget);

    session.value = const NomadSession(userId: 'support-1', displayName: 'Support Agent');
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(TabBar).first, matching: find.text('Quality')), findsOneWidget);

    final qualityTab = find.descendant(of: find.byType(TabBar).first, matching: find.text('Quality'));
    await tester.ensureVisible(qualityTab);
    await tester.tap(qualityTab);
    await tester.pumpAndSettle();
    expect(find.text('Quality dashboard'), findsOneWidget);
  });

  testWidgets('traveler can submit a review and a complaint for a selected static pack', (tester) async {
    final store = TravelDataStore();
    final repository = InMemoryFeedbackRepository();
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'traveler-1', displayName: 'Amina'));
    addTearDown(store.dispose);
    addTearDown(repository.dispose);
    addTearDown(session.dispose);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(store: store, repository: repository, session: session));
    await tester.pumpAndSettle();
    expect(find.text('Lisbon city break'), findsNWidgets(2));
    final writeReview = find.text('Write a review');
    await tester.scrollUntilVisible(
      writeReview,
      250,
      scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)),
    );
    await tester.tap(writeReview);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rating-star-4')));
    final reviewTitle = find.byKey(const Key('review-title'));
    await tester.ensureVisible(reviewTitle);
    await tester.tap(reviewTitle);
    expect(
      tester
          .widget<EditableText>(find.descendant(of: reviewTitle, matching: find.byType(EditableText)))
          .focusNode
          .hasFocus,
      isTrue,
    );
    await tester.enterText(reviewTitle, 'A pleasant stay');
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    final reviewComment = find.byKey(const Key('review-comment'));
    expect(
      tester
          .widget<EditableText>(find.descendant(of: reviewComment, matching: find.byType(EditableText)))
          .focusNode
          .hasFocus,
      isTrue,
    );
    await tester.enterText(reviewComment, 'A lovely few days.');
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();
    final submitReview = find.text('Submit review');
    await tester.scrollUntilVisible(submitReview, 250, scrollable: find.byType(Scrollable).last);
    await tester.tap(submitReview);
    await tester.pumpAndSettle();
    final review = (await repository.reviewsByUser('traveler-1')).single;
    expect(review.status, ReviewModerationStatus.pending);
    expect(review.title, 'A pleasant stay');
    expect(review.comment, 'A lovely few days.');

    await tester.tap(find.descendant(of: find.byType(TabBar).first, matching: find.text('Complaints')));
    await tester.pumpAndSettle();
    final submitComplaint = find.text('Submit a complaint');
    await tester.scrollUntilVisible(
      submitComplaint,
      250,
      scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)),
    );
    await tester.tap(submitComplaint);
    await tester.pumpAndSettle();
    final complaintTitle = find.byKey(const Key('complaint-title'));
    await tester.ensureVisible(complaintTitle);
    await tester.tap(complaintTitle);
    expect(
      tester
          .widget<EditableText>(find.descendant(of: complaintTitle, matching: find.byType(EditableText)))
          .focusNode
          .hasFocus,
      isTrue,
    );
    await tester.enterText(complaintTitle, 'Pack information was unclear');
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    final complaintDescription = find.byKey(const Key('complaint-description'));
    expect(
      tester
          .widget<EditableText>(find.descendant(of: complaintDescription, matching: find.byType(EditableText)))
          .focusNode
          .hasFocus,
      isTrue,
    );
    await tester.enterText(complaintDescription, 'The included details did not match the trip.');
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();
    final sendComplaint = find.text('Send complaint');
    await tester.scrollUntilVisible(sendComplaint, 250, scrollable: find.byType(Scrollable).last);
    await tester.tap(sendComplaint);
    await tester.pumpAndSettle();

    final complaint = (await repository.complaintsByUser('traveler-1')).single;
    expect(complaint.status, ComplaintStatus.pending);
    expect(complaint.serviceType, FeedbackServiceType.travelPack);
    expect(complaint.serviceRef, 'pack-lisbon');
    expect(complaint.serviceName, 'Lisbon city break');
    expect(complaint.title, 'Pack information was unclear');
    expect(complaint.description, 'The included details did not match the trip.');
  });
}
