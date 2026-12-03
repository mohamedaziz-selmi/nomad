import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:nomad_core/nomad_core.dart';

ServiceReview _review({
  required String id,
  required String userId,
  required FeedbackServiceType type,
  required String serviceRef,
  required int rating,
}) {
  final now = DateTime(2026, 10, 13);
  return ServiceReview(
    id: id,
    userId: userId,
    reviewerDisplayName: userId,
    serviceType: type,
    serviceRef: serviceRef,
    serviceName: 'Lisbon city break',
    rating: rating,
    title: '',
    comment: 'A good trip',
    status: ReviewModerationStatus.published,
    createdAt: now,
    updatedAt: now,
  );
}

Complaint _complaint({required String id, String userId = 'traveler-1', String category = 'Payment'}) {
  final now = DateTime(2026, 10, 13);
  return Complaint(
    id: id,
    userId: userId,
    serviceType: FeedbackServiceType.travelPack,
    serviceRef: 'pack-lisbon',
    serviceName: 'Lisbon city break',
    category: category,
    title: 'Need help',
    description: 'Please check my booking.',
    priority: ComplaintPriority.critical,
    status: ComplaintStatus.pending,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late InMemoryFeedbackRepository repository;

  setUp(() {
    repository = InMemoryFeedbackRepository();
  });

  tearDown(() {
    repository.dispose();
  });

  test('reviews are unique per traveler and service and only published ratings count', () async {
    final first = await repository.saveReview(
      _review(
        id: 'review-1',
        userId: 'traveler-1',
        type: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        rating: 5,
      ),
    );
    expect(first.status, ReviewModerationStatus.pending);
    await repository.moderateReview(first.id, ReviewModerationStatus.published, actorId: 'staff-1');
    await repository.saveReview(
      _review(
        id: 'review-2',
        userId: 'traveler-2',
        type: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        rating: 3,
      ),
    );

    await expectLater(
      repository.saveReview(
        _review(
          id: 'review-duplicate',
          userId: 'traveler-1',
          type: FeedbackServiceType.travelPack,
          serviceRef: 'pack-lisbon',
          rating: 2,
        ),
      ),
      throwsA(isA<FeedbackRepositoryException>()),
    );
    await expectLater(
      repository.deleteReview(first.id, requesterId: 'traveler-2'),
      throwsA(isA<FeedbackRepositoryException>()),
    );

    final beforeModeration = await repository.serviceRating(FeedbackServiceType.travelPack, 'pack-lisbon');
    expect(beforeModeration.average, 5);
    expect(beforeModeration.count, 1);
    expect(
      (await repository.reviewsForService(
        FeedbackServiceType.travelPack,
        'pack-lisbon',
        viewerId: 'traveler-2',
      )).map((review) => review.id),
      ['review-1', 'review-2'],
    );
    await repository.moderateReview(first.id, ReviewModerationStatus.hidden, actorId: 'staff-1');
    final afterModeration = await repository.serviceRating(FeedbackServiceType.travelPack, 'pack-lisbon');
    expect(afterModeration.average, 0);
    expect(afterModeration.count, 0);
    expect(
      (await repository.reviewsForService(
        FeedbackServiceType.travelPack,
        'pack-lisbon',
        viewerId: 'traveler-1',
      )).single.status,
      ReviewModerationStatus.hidden,
    );
  });

  test('complaints record history and keep internal notes out of traveler reads', () async {
    final complaint = await repository.createComplaint(_complaint(id: 'complaint-1'));
    expect(complaint.status, ComplaintStatus.pending);
    expect(complaint.priority, ComplaintPriority.medium);
    expect(complaint.assignedEmployeeId, isNull);

    final now = DateTime.now();
    await repository.addStaffReply(
      complaint.id,
      ComplaintMessage(
        id: '',
        complaintId: complaint.id,
        authorId: 'staff-1',
        authorDisplayName: 'Support',
        message: 'We are checking this.',
        messageType: ComplaintMessageType.publicReply,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repository.addInternalNote(
      complaint.id,
      ComplaintMessage(
        id: '',
        complaintId: complaint.id,
        authorId: 'staff-1',
        authorDisplayName: 'Support',
        message: 'Private staff-only note.',
        messageType: ComplaintMessageType.publicReply,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repository.assignComplaint(complaint.id, 'employee-1', actorId: 'staff-1');
    await repository.resolveComplaint(complaint.id, 'Refund issued.', actorId: 'staff-1');

    final travelerMessages = await repository.messagesForTraveler(complaint.id, requesterId: complaint.userId);
    expect(travelerMessages.map((message) => message.message), ['We are checking this.']);
    final travelerHistory = await repository.historyForTraveler(complaint.id, requesterId: complaint.userId);
    expect(travelerHistory.map((entry) => entry.actionType), isNot(contains(ComplaintHistoryAction.internalNoteAdded)));
    expect(
      travelerHistory.map((entry) => entry.actionType),
      containsAll([
        ComplaintHistoryAction.created,
        ComplaintHistoryAction.publicReplyAdded,
        ComplaintHistoryAction.assigned,
        ComplaintHistoryAction.resolved,
      ]),
    );

    final staffMessages = await repository.messagesForStaff(complaint.id);
    expect(staffMessages, hasLength(2));
    expect(staffMessages.last.messageType, ComplaintMessageType.internalNote);
    expect((await repository.complaintById(complaint.id))?.resolution, 'Refund issued.');
    await expectLater(
      repository.messagesForTraveler(complaint.id, requesterId: 'another-user'),
      throwsA(isA<FeedbackRepositoryException>()),
    );
    await expectLater(
      repository.addTravelerMessage(
        complaint.id,
        ComplaintMessage(
          id: '',
          complaintId: complaint.id,
          authorId: complaint.userId,
          message: 'Still waiting',
          messageType: ComplaintMessageType.publicReply,
          createdAt: now,
          updatedAt: now,
        ),
      ),
      throwsA(isA<FeedbackRepositoryException>()),
    );
  });

  test('quality statistics derive from live records and handle hidden reviews', () async {
    final published = await repository.saveReview(
      _review(
        id: 'review-1',
        userId: 'traveler-1',
        type: FeedbackServiceType.transport,
        serviceRef: 'ride-1',
        rating: 4,
      ),
    );
    await repository.moderateReview(published.id, ReviewModerationStatus.published, actorId: 'staff-1');
    final hidden = await repository.saveReview(
      _review(
        id: 'review-2',
        userId: 'traveler-2',
        type: FeedbackServiceType.travelPack,
        serviceRef: 'pack-lisbon',
        rating: 1,
      ),
    );
    await repository.moderateReview(hidden.id, ReviewModerationStatus.hidden, actorId: 'staff-1');
    await repository.createComplaint(_complaint(id: 'complaint-1', category: 'Payment'));
    await repository.createComplaint(_complaint(id: 'complaint-2', category: 'Payment'));
    await repository.updateComplaintStatus('complaint-2', ComplaintStatus.inProgress, actorId: 'staff-1');
    await repository.resolveComplaint('complaint-2', 'Issue fixed.', actorId: 'staff-1');

    final stats = await repository.qualityStatistics();
    expect(stats.totalReviews, 2);
    expect(stats.averageRating, 4);
    expect(stats.ratingsByService[FeedbackServiceType.transport]?.average, 4);
    expect(stats.ratingsByService[FeedbackServiceType.travelPack]?.count, 0);
    expect(stats.totalComplaints, 2);
    expect(stats.pendingComplaints, 1);
    expect(stats.resolvedComplaints, 1);
    expect(stats.resolutionRate, 0.5);
    expect(stats.complaintsByCategory['Payment'], 2);
    expect(stats.ratingDistribution[4], 1);
    expect(stats.ratingDistribution[1], 0);
  });

  test('service catalog maps the existing store IDs for all four distinct types', () {
    final store = TravelDataStore();
    addTearDown(store.dispose);
    final now = DateTime(2026, 10, 13);
    store.saveTransport(
      TransportReservation(
        id: 'transport-real-id',
        passengerName: 'Amina',
        departure: 'Tunis',
        arrival: 'Rome',
        departureDate: now,
        arrivalDate: now.add(const Duration(hours: 2)),
        transportType: 'Flight',
        bookingReference: 'FL-1',
        totalPrice: 100,
      ),
    );
    store.saveAirbnb(
      AirbnbReservation(
        id: 'stay-real-id',
        propertyName: 'Casa Roma',
        location: 'Rome',
        checkIn: now,
        checkOut: now.add(const Duration(days: 2)),
        numberOfGuests: 2,
        numberOfRooms: 1,
        pricePerNight: 80,
        bookingReference: 'ST-1',
      ),
    );
    store.saveTrip(
      TripPlan(
        id: 'trip-real-id',
        title: 'Rome break',
        departureCity: 'Tunis',
        destination: 'Rome',
        startDate: now,
        endDate: now.add(const Duration(days: 2)),
        numberOfTravelers: 2,
        budget: 500,
      ),
    );

    final catalog = FeedbackServiceCatalog(store);
    expect(catalog.optionsFor(FeedbackServiceType.accommodation).single.ref, 'stay-real-id');
    expect(catalog.optionsFor(FeedbackServiceType.transport).single.ref, 'transport-real-id');
    expect(catalog.optionsFor(FeedbackServiceType.tripPlan).single.ref, 'trip-real-id');
    expect(catalog.optionsFor(FeedbackServiceType.travelPack).map((option) => option.ref), [
      'pack-lisbon',
      'pack-porto',
    ]);
    expect(catalog.allOptions().map((option) => option.type).toSet(), FeedbackServiceType.values.toSet());
  });
}
