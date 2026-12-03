part of 'travelers_screens.dart';

/// "Consistency": each compared field with MATCH, MISMATCH or NOT COMPARED
/// and a plain sentence. The result is always written out, never colour alone.
class _ConsistencySection extends StatelessWidget {
  const _ConsistencySection(this.reports);
  final List<ConsistencyReport> reports;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return NomadSection(
      title: 'Consistency',
      children: [
        for (final report in reports) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 2),
            child: Semantics(header: true, child: NomadText(report.title, spec: NomadTypeTokens.titleM)),
          ),
          for (final line in report.lines) _ConsistencyRow(line),
          for (final note in report.notes) ...[const SizedBox(height: 6), NomadNotice(note)],
        ],
        const SizedBox(height: 8),
        NomadText(
          'NOMAD compares only what is stored on this phone. A difference is a reason to look at the documents; '
          'it says nothing about whether they are genuine.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkTertiary,
        ),
      ],
    );
  }
}

class _ConsistencyRow extends StatelessWidget {
  const _ConsistencyRow(this.line);
  final ConsistencyLine line;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Wraps instead of clipping when the text is very large.
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                NomadText(line.field, spec: NomadTypeTokens.bodyM),
                NomadPill(
                  line.result.label,
                  strong: line.result == ConsistencyResult.match,
                  warning: line.result == ConsistencyResult.mismatch,
                ),
              ],
            ),
            const SizedBox(height: 4),
            NomadText(line.explanation, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          ],
        ),
      ),
    );
  }
}

/// Saves a document that came back from [DocumentForm] and says why if it
/// can't be saved. When its MRZ was just read and the traveler's profile has
/// no date of birth yet, offers to add the one from the MRZ.
Future<TravelDocument?> _saveDocumentFromForm(
  BuildContext context,
  TravelersStore store,
  TravelDocument doc, {
  TravelDocument? previous,
}) async {
  final TravelDocument saved;
  try {
    saved = await store.saveDocument(doc);
  } catch (e) {
    if (context.mounted) _say(context, e);
    return null;
  }
  final birth = saved.mrz?.birthDate;
  final fresh = previous?.mrz?.birthDate != birth;
  if (birth == null || !fresh || saved.holder != DocumentHolder.traveler || !context.mounted) return saved;
  final t = await store.traveler(saved.ownerId, saved.holderId);
  if (t == null || t.dateOfBirth != null || !context.mounted) return saved;
  final add = await _confirm(
    context,
    'Add birth date ${_day(birth)} to this traveler?',
    'It was read from the document’s machine-readable zone. ${t.fullName}’s profile has no date of birth yet.',
    'Add',
  );
  if (!add) return saved;
  try {
    await store.saveTraveler(
      Traveler.fromParts(
        id: t.id,
        ownerId: t.ownerId,
        primary: t.primary,
        guardianId: t.guardianId,
        createdAt: t.createdAt,
        updatedAt: t.updatedAt,
        secret: {...t.secretJson(), 'dateOfBirth': birth.millisecondsSinceEpoch},
      ),
    );
  } catch (e) {
    if (context.mounted) _say(context, e);
  }
  return saved;
}
