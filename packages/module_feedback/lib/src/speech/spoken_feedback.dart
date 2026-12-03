import '../feedback_models.dart';
import '../feedback_widgets.dart';

/// What is read aloud for each kind of item: full sentences, so it makes
/// sense heard without the screen.

String spokenReview(ServiceReview review) {
  final who = review.reviewerDisplayName.isEmpty ? 'a traveler' : review.reviewerDisplayName;
  return [
    '${review.rating} out of 5 stars for ${review.serviceName}, from $who.',
    if (review.title.isNotEmpty) _sentence(review.title),
    if (review.comment.isNotEmpty) _sentence(review.comment),
  ].join(' ');
}

String spokenMessage(ComplaintMessage message) {
  final who = message.authorDisplayName.isEmpty ? 'NOMAD Support' : message.authorDisplayName;
  return '$who wrote on ${feedbackDate(message.createdAt)}: ${_sentence(message.message)}';
}

String spokenResolution(Complaint complaint) =>
    'Resolution of your complaint: ${_sentence(complaint.resolution ?? '')}';

/// The complaint's status and its latest updates, newest first.
String spokenStatus(Complaint complaint, List<String> latestUpdates) => [
  'Your complaint, ${_sentence(complaint.title)} It is ${complaint.status.label.toLowerCase()}.',
  'Last updated on ${feedbackDate(complaint.updatedAt)}.',
  if (complaint.resolution case final resolution? when resolution.trim().isNotEmpty)
    'Resolution: ${_sentence(resolution)}',
  if (latestUpdates.isNotEmpty) 'Latest updates: ${latestUpdates.take(3).map(_sentence).join(' ')}',
].join(' ');

/// Ends with a full stop so the voice pauses between parts.
String _sentence(String text) {
  final t = text.trim();
  if (t.isEmpty) return t;
  return RegExp(r'[.!?…]$').hasMatch(t) ? t : '$t.';
}
