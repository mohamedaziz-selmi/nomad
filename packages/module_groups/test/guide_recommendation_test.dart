import 'package:flutter_test/flutter_test.dart';
import 'package:module_groups/src/models.dart';
import 'package:module_groups/src/services.dart';

Guide _guide({
  required String id,
  required bool verified,
  required String destination,
  required List<String> specialties,
}) => Guide(
  id: id,
  name: id,
  bio: specialties.join(' '),
  destination: destination,
  languages: const ['English'],
  specialties: specialties,
  availability: 'Not provided',
  verified: verified,
  createdAt: DateTime(2026),
  experienceYears: 4,
  qualifications: const ['Local credential'],
  travelStyles: const ['slow travel'],
  accessibilityInformation: 'step-free access',
  dataSource: 'reviewed test fixture',
  verificationStatus: GuideVerificationStatus.verified,
);

void main() {
  test('ranks verified guides with weighted content matching', () {
    final service = GuideRecommendationService();
    final matches = service.rank([
      _guide(id: 'history', verified: true, destination: 'Lisbon', specialties: const ['History & culture']),
      _guide(id: 'food', verified: true, destination: 'Porto', specialties: const ['Food']),
    ], const GuidePreferences(destination: 'Lisbon', interests: ['history']));
    expect(matches.first.guide.id, 'history');
    expect(matches.first.score, greaterThan(matches.last.score));
  });

  test('excludes unverified and provenance-less guides', () {
    final guide = _guide(id: 'unverified', verified: false, destination: 'Lisbon', specialties: const ['History']);
    expect(GuideRecommendationService().rank([guide], const GuidePreferences(destination: 'Lisbon')), isEmpty);
  });
}
