import 'package:flutter/foundation.dart';

enum GroupVisibility { public, private }

enum GroupStatus { planning, active, completed, archived }

enum GroupMemberRole { owner, admin, member }

enum MembershipStatus { active, requested, invited, declined }

@immutable
class TravelGroup {
  const TravelGroup({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.description,
    required this.destination,
    required this.startDate,
    required this.endDate,
    required this.maxMembers,
    required this.visibility,
    required this.status,
    required this.createdAt,
    this.coverImage,
  });

  final String id;
  final String ownerId;
  final String name;
  final String description;
  final String destination;
  final DateTime? startDate;
  final DateTime? endDate;
  final int maxMembers;
  final GroupVisibility visibility;
  final GroupStatus status;
  final DateTime createdAt;
  final String? coverImage;

  TravelGroup copyWith({
    String? name,
    String? description,
    String? destination,
    DateTime? startDate,
    DateTime? endDate,
    int? maxMembers,
    GroupVisibility? visibility,
    GroupStatus? status,
    String? coverImage,
  }) => TravelGroup(
    id: id,
    ownerId: ownerId,
    name: name ?? this.name,
    description: description ?? this.description,
    destination: destination ?? this.destination,
    startDate: startDate ?? this.startDate,
    endDate: endDate ?? this.endDate,
    maxMembers: maxMembers ?? this.maxMembers,
    visibility: visibility ?? this.visibility,
    status: status ?? this.status,
    createdAt: createdAt,
    coverImage: coverImage ?? this.coverImage,
  );
}

@immutable
class GroupMember {
  const GroupMember({
    required this.id,
    required this.groupId,
    required this.userId,
    required this.displayName,
    required this.role,
    required this.status,
    required this.joinedAt,
  });

  final String id;
  final String groupId;
  final String userId;
  final String displayName;
  final GroupMemberRole role;
  final MembershipStatus status;
  final DateTime joinedAt;
}

@immutable
class Guide {
  const Guide({
    required this.id,
    required this.name,
    required this.bio,
    required this.destination,
    required this.languages,
    required this.specialties,
    required this.availability,
    required this.verified,
    required this.createdAt,
    this.rating,
    this.experienceYears,
    this.qualifications = const [],
    this.travelStyles = const [],
    this.accessibilityInformation = '',
    this.dataSource = '',
    this.verificationStatus = GuideVerificationStatus.pending,
    this.active = true,
    this.profilePhoto,
    this.verificationReason = '',
    this.updatedAt,
  });

  final String id;
  final String name;
  final String bio;
  final String destination;
  final List<String> languages;
  final List<String> specialties;
  final String availability;
  final bool verified;
  final double? rating;
  final DateTime createdAt;
  final int? experienceYears;
  final List<String> qualifications;
  final List<String> travelStyles;
  final String accessibilityInformation;

  /// Provenance for the record. A blank source is not considered verified.
  final String dataSource;
  final GuideVerificationStatus verificationStatus;
  final bool active;
  final String? profilePhoto;
  final String verificationReason;
  final DateTime? updatedAt;
}

@immutable
class MeetingPoint {
  const MeetingPoint({
    required this.id,
    required this.groupId,
    required this.creatorId,
    required this.name,
    required this.description,
    required this.latitude,
    required this.longitude,
    required this.address,
    required this.at,
    required this.status,
  });

  final String id;
  final String groupId;
  final String creatorId;
  final String name;
  final String description;
  final double latitude;
  final double longitude;
  final String address;
  final DateTime? at;
  final String status;
}

@immutable
class GroupPoll {
  const GroupPoll({
    required this.id,
    required this.groupId,
    required this.creatorId,
    required this.question,
    required this.multipleChoice,
    required this.expiresAt,
    required this.closedAt,
    required this.createdAt,
    required this.options,
    required this.votes,
  });

  final String id;
  final String groupId;
  final String creatorId;
  final String question;
  final bool multipleChoice;
  final DateTime? expiresAt;
  final DateTime? closedAt;
  final DateTime createdAt;
  final List<PollOption> options;
  final Map<String, int> votes;

  bool get open => closedAt == null && (expiresAt == null || expiresAt!.isAfter(DateTime.now()));
}

@immutable
class PollOption {
  const PollOption({required this.id, required this.pollId, required this.label});

  final String id;
  final String pollId;
  final String label;
}

@immutable
class GroupInvitation {
  const GroupInvitation({
    required this.id,
    required this.groupId,
    required this.creatorId,
    required this.token,
    required this.expiresAt,
    required this.revokedAt,
  });

  final String id;
  final String groupId;
  final String creatorId;
  final String token;
  final DateTime expiresAt;
  final DateTime? revokedAt;

  bool get valid => revokedAt == null && expiresAt.isAfter(DateTime.now());
}

@immutable
class SavedAttraction {
  const SavedAttraction({
    required this.id,
    required this.userId,
    required this.name,
    required this.description,
    required this.address,
    required this.category,
    required this.latitude,
    required this.longitude,
    required this.source,
    required this.createdAt,
    this.rating,
  });

  final String id;
  final String userId;
  final String name;
  final String description;
  final String address;
  final String category;
  final double latitude;
  final double longitude;
  final String source;
  final DateTime createdAt;
  final double? rating;
}

@immutable
class SharedLocation {
  const SharedLocation({
    required this.id,
    required this.groupId,
    required this.userId,
    required this.displayName,
    required this.latitude,
    required this.longitude,
    required this.updatedAt,
    required this.sharing,
    this.expiresAt,
  });

  final String id;
  final String groupId;
  final String userId;
  final String displayName;
  final double latitude;
  final double longitude;
  final DateTime updatedAt;
  final bool sharing;
  final DateTime? expiresAt;
}

@immutable
class GroupMessage {
  const GroupMessage({
    required this.id,
    required this.groupId,
    required this.authorId,
    required this.authorName,
    required this.body,
    required this.createdAt,
    this.translation,
    this.synced = true,
  });

  final String id;
  final String groupId;
  final String authorId;
  final String authorName;
  final String body;
  final DateTime createdAt;
  final String? translation;
  final bool synced;
}

enum GuideRequestStatus {
  pending,
  accepted,
  rejected,
  proposed,
  alternativeAccepted,
  alternativeDeclined,
  cancelled,
  completed,
}

enum GuideReviewStatus { pending, published, rejected, removed }

enum GuideVerificationStatus { pending, verified, rejected, suspended, inactive }

@immutable
class GuideRequest {
  const GuideRequest({
    required this.id,
    required this.guideId,
    required this.requesterId,
    required this.destination,
    required this.startsAt,
    required this.groupSize,
    required this.requirements,
    required this.status,
    required this.createdAt,
    this.proposedAt,
    this.decisionMessage = '',
    this.updatedAt,
  });

  final String id;
  final String guideId;
  final String requesterId;
  final String destination;
  final DateTime startsAt;
  final int groupSize;
  final String requirements;
  final GuideRequestStatus status;
  final DateTime createdAt;
  final DateTime? proposedAt;
  final String decisionMessage;
  final DateTime? updatedAt;
}

@immutable
class GuideFeedback {
  const GuideFeedback({
    required this.id,
    required this.guideId,
    required this.requestId,
    required this.userId,
    required this.category,
    required this.review,
    required this.relevant,
    required this.createdAt,
    this.status = GuideReviewStatus.pending,
    this.moderatorId,
    this.moderationReason = '',
  });

  final String id;
  final String guideId;
  final String requestId;
  final String userId;
  final String category;
  final String review;
  final bool relevant;
  final DateTime createdAt;
  final GuideReviewStatus status;
  final String? moderatorId;
  final String moderationReason;
}

@immutable
class SavedGuide {
  const SavedGuide({required this.id, required this.userId, required this.guideId, required this.createdAt});
  final String id;
  final String userId;
  final String guideId;
  final DateTime createdAt;
}

@immutable
class GroupNotification {
  const GroupNotification({
    required this.id,
    required this.userId,
    required this.type,
    required this.title,
    required this.body,
    required this.createdAt,
    this.groupId,
    this.read = false,
  });
  final String id;
  final String userId;
  final String type;
  final String title;
  final String body;
  final DateTime createdAt;
  final String? groupId;
  final bool read;
}
