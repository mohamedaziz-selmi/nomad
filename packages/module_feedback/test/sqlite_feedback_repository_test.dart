import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('reviews, complaints, messages and history survive closing and reopening SQLite', () async {
    final directory = await Directory.systemTemp.createTemp('nomad-feedback-');
    final path = '${directory.path}${Platform.pathSeparator}feedback.db';
    var database = await databaseFactoryFfi.openDatabase(path);
    var repository = SqliteFeedbackRepository(database);
    addTearDown(() async {
      repository.dispose();
      if (database.isOpen) await database.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final createdAt = DateTime(2026, 10, 13, 10);

    final review = await repository.saveReview(
      ServiceReview(
        id: 'review-persistent',
        userId: 'traveler-1',
        reviewerDisplayName: 'Amina',
        serviceType: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        serviceName: 'Lisbon city break',
        rating: 5,
        title: 'Wonderful',
        comment: 'A lovely few days.',
        status: ReviewModerationStatus.pending,
        createdAt: createdAt,
        updatedAt: createdAt,
      ),
    );
    await repository.moderateReview(review.id, ReviewModerationStatus.published, actorId: 'staff-1');
    await expectLater(
      repository.saveReview(
        ServiceReview(
          id: 'duplicate-review',
          userId: 'traveler-1',
          reviewerDisplayName: 'Amina',
          serviceType: FeedbackServiceType.travelPack,
          serviceRef: 'pack-lisbon',
          serviceName: 'Lisbon city break',
          rating: 4,
          title: '',
          comment: 'Another review',
          status: ReviewModerationStatus.pending,
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
      ),
      throwsA(isA<FeedbackRepositoryException>()),
    );

    final complaint = await repository.createComplaint(
      Complaint(
        id: 'complaint-persistent',
        userId: 'traveler-1',
        serviceType: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        serviceName: 'Lisbon city break',
        category: 'Accommodation',
        title: 'Room details',
        description: 'The room details were unclear.',
        priority: ComplaintPriority.high,
        status: ComplaintStatus.pending,
        createdAt: createdAt,
        updatedAt: createdAt,
      ),
    );
    final message = ComplaintMessage(
      id: 'message-persistent',
      complaintId: complaint.id,
      authorId: 'staff-1',
      authorDisplayName: 'Support',
      message: 'We are looking into this.',
      messageType: ComplaintMessageType.publicReply,
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    await repository.addStaffReply(complaint.id, message);
    await repository.addInternalNote(
      complaint.id,
      ComplaintMessage(
        id: 'note-persistent',
        complaintId: complaint.id,
        authorId: 'staff-1',
        authorDisplayName: 'Support',
        message: 'Staff-only note.',
        messageType: ComplaintMessageType.internalNote,
        createdAt: createdAt,
        updatedAt: createdAt,
      ),
    );
    await repository.updateComplaintPriority(complaint.id, ComplaintPriority.high, actorId: 'staff-1');
    await repository.closeComplaint(complaint.id, actorId: 'staff-1');
    repository.dispose();
    await database.close();

    database = await databaseFactoryFfi.openDatabase(path);
    repository = SqliteFeedbackRepository(database);

    final restoredReview = (await repository.reviewsByUser('traveler-1')).single;
    expect(restoredReview.id, review.id);
    expect(restoredReview.status, ReviewModerationStatus.published);
    expect(restoredReview.title, 'Wonderful');
    final summary = await repository.serviceRating(FeedbackServiceType.travelPack, 'pack-lisbon');
    expect(summary.average, 5);
    expect(summary.count, 1);

    final restoredComplaint = (await repository.complaintsByUser('traveler-1')).single;
    expect(restoredComplaint.id, complaint.id);
    expect(restoredComplaint.status, ComplaintStatus.closed);
    expect(restoredComplaint.priority, ComplaintPriority.high);
    expect(
      (await repository.messagesForTraveler(complaint.id, requesterId: 'traveler-1')).single.message,
      'We are looking into this.',
    );
    expect(await repository.messagesForStaff(complaint.id), hasLength(2));
    expect(
      (await repository.historyForTraveler(complaint.id, requesterId: 'traveler-1')).map((entry) => entry.actionType),
      isNot(contains(ComplaintHistoryAction.internalNoteAdded)),
    );
    expect(
      (await repository.historyForStaff(complaint.id)).map((entry) => entry.actionType),
      contains(ComplaintHistoryAction.closed),
    );
    final statistics = await repository.qualityStatistics();
    expect(statistics.totalReviews, 1);
    expect(statistics.totalComplaints, 1);
  });
}
