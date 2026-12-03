import 'models.dart';

List<ConflictAlert> detectConflicts(List<NomadEvent> events, {Duration minimumGap = const Duration(minutes: 30)}) {
  final out = <ConflictAlert>[];
  final now = DateTime.now();
  for (final e in events) {
    if (!e.validRange) {
      out.add(
        ConflictAlert(
          id: 'invalid-${e.id}',
          userId: e.userId,
          eventIds: [e.id],
          type: ConflictType.invalidRange,
          description: '${e.title} has an invalid time range.',
          severity: ConflictSeverity.error,
          detectedAt: now,
        ),
      );
    }
  }
  final sorted = [...events]..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  for (var i = 0; i < sorted.length; i++)
    for (var j = i + 1; j < sorted.length; j++) {
      final a = sorted[i], b = sorted[j];
      if (b.startsAt.isBefore(a.endsAt)) {
        out.add(
          ConflictAlert(
            id: 'overlap-${a.id}-${b.id}',
            userId: a.userId,
            eventIds: [a.id, b.id],
            type: ConflictType.overlap,
            description: '${a.title} overlaps ${b.title}.',
            severity: ConflictSeverity.error,
            detectedAt: now,
          ),
        );
      } else if (b.startsAt.difference(a.endsAt) < minimumGap)
        out.add(
          ConflictAlert(
            id: 'gap-${a.id}-${b.id}',
            userId: a.userId,
            eventIds: [a.id, b.id],
            type: ConflictType.insufficientGap,
            description: 'There is less than ${minimumGap.inMinutes} minutes between ${a.title} and ${b.title}.',
            severity: ConflictSeverity.warning,
            detectedAt: now,
          ),
        );
    }
  return out;
}
