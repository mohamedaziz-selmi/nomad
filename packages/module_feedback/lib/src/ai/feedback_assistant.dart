import 'package:flutter/foundation.dart';

import '../feedback_models.dart';

/// AI help for Feedback & Support, answered by the NOMAD server (Groq). Every
/// answer is a draft: the person reads, edits and sends it themselves.
abstract interface class FeedbackAssistant {
  /// A review written from the traveler's own notes, nothing more.
  Future<ReviewDraft> writeReview(ReviewDraftRequest request);

  /// A reply for an employee to check, edit and send to the traveler.
  Future<String> draftComplaintResponse(ComplaintResponseRequest request);

  /// Themes, problems and actions from the given reviews and complaints.
  Future<QualityInsights> qualityInsights(QualityInsightsRequest request);

  /// [texts] in [target], same order and count (empty texts stay empty).
  Future<Translation> translate(List<String> texts, FeedbackLanguage target);
}

@immutable
class Translation {
  const Translation({required this.texts, this.source});

  final List<String> texts;

  /// The language the originals were written in, as the server named it ("French"); null if unknown.
  final String? source;
}

/// Why the assistant couldn't answer, in words for the person.
class FeedbackAiException implements Exception {
  const FeedbackAiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Languages offered for AI drafts (the server writes in the one picked).
enum FeedbackLanguage {
  english('English'),
  french('Français'),
  arabic('العربية'),
  spanish('Español'),
  german('Deutsch'),
  italian('Italiano');

  const FeedbackLanguage(this.label);
  final String label;

  /// The voice used to read drafts in this language.
  String get ttsLocale => switch (this) {
    english => 'en-US',
    french => 'fr-FR',
    arabic => 'ar-SA',
    spanish => 'es-ES',
    german => 'de-DE',
    italian => 'it-IT',
  };

  /// The name the server is given.
  String get englishName => switch (this) {
    english => 'English',
    french => 'French',
    arabic => 'Arabic',
    spanish => 'Spanish',
    german => 'German',
    italian => 'Italian',
  };
}

enum ReviewStyle {
  natural('Natural', 'casual and natural, like a traveller talking to other travellers'),
  formal('Formal', 'polite and formal'),
  enthusiastic('Warm', 'warm and friendly, without exaggerating'),
  concise('To the point', 'direct and factual');

  const ReviewStyle(this.label, this.description);
  final String label;

  /// How the server is asked to write.
  final String description;
}

enum ReviewLength {
  short('Short', 'short'),
  medium('Medium', 'medium'),
  detailed('Detailed', 'detailed');

  const ReviewLength(this.label, this.apiName);
  final String label;
  final String apiName;
}

@immutable
class ReviewDraftRequest {
  const ReviewDraftRequest({
    required this.notes,
    required this.rating,
    required this.serviceType,
    required this.serviceName,
    this.language = FeedbackLanguage.english,
    this.style = ReviewStyle.natural,
    this.length = ReviewLength.medium,
  });

  /// What the traveler wrote, e.g. "Hotel was clean, breakfast wasn't good".
  final String notes;
  final int rating;
  final FeedbackServiceType serviceType;
  final String serviceName;
  final FeedbackLanguage language;
  final ReviewStyle style;
  final ReviewLength length;
}

@immutable
class ReviewDraft {
  const ReviewDraft({required this.title, required this.review});

  final String title;
  final String review;
}

enum ResponseTone {
  empathetic('Empathetic'),
  formal('Formal'),
  concise('Brief');

  const ResponseTone(this.label);
  final String label;
}

@immutable
class ComplaintResponseRequest {
  const ComplaintResponseRequest({
    required this.complaint,
    required this.conversation,
    this.internalNotes = const [],
    this.language = FeedbackLanguage.english,
    this.tone = ResponseTone.empathetic,
  });

  final Complaint complaint;

  /// Replies the traveler can see, oldest first.
  final List<ComplaintMessage> conversation;

  /// Staff-only context; the server is told never to reveal it.
  final List<ComplaintMessage> internalNotes;
  final FeedbackLanguage language;
  final ResponseTone tone;
}

@immutable
class QualityInsightsRequest {
  const QualityInsightsRequest({
    required this.reviews,
    required this.complaints,
    required this.periodLabel,
    this.language = FeedbackLanguage.english,
  });

  final List<ServiceReview> reviews;
  final List<Complaint> complaints;

  /// What the slice covers, e.g. "Last 30 days · Transport".
  final String periodLabel;
  final FeedbackLanguage language;
}

enum InsightPriority { high, medium, low }

@immutable
class InsightItem {
  const InsightItem({required this.title, required this.detail, this.evidence = 0, this.priority});

  final String title;
  final String detail;

  /// How many of the given reviews and complaints back it up.
  final int evidence;
  final InsightPriority? priority;
}

@immutable
class QualityInsights {
  const QualityInsights({
    required this.summary,
    required this.strengths,
    required this.issues,
    required this.servicesToWatch,
    required this.recommendations,
    required this.generatedAt,
    this.reviewsAnalyzed = 0,
    this.complaintsAnalyzed = 0,
  });

  final String summary;
  final List<InsightItem> strengths;
  final List<InsightItem> issues;
  final List<InsightItem> servicesToWatch;
  final List<InsightItem> recommendations;
  final DateTime generatedAt;
  final int reviewsAnalyzed;
  final int complaintsAnalyzed;
}
