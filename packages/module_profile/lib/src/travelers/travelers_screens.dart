import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:printing/printing.dart';
import 'package:qr/qr.dart';

import '../accounts/local_accounts.dart';
import 'document_consistency.dart';
import 'document_validation.dart';
import 'health_certificate.dart';
import 'profile_backup.dart';
import 'traveler_models.dart';
import 'travelers_store.dart';
import 'visa_scan.dart';

part 'consistency_widgets.dart';
part 'document_scan_widgets.dart';
part 'renewal_screens.dart';
part 'summary_backup_screens.dart';
part 'trips_screens.dart';

String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _moment(DateTime d) => '${_day(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

void _say(BuildContext context, Object message) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
  SnackBar(
    content: Text(
      message is ProfileRecordException
          ? message.message
          : message is String
          ? message
          : 'Something went wrong. Try again.',
    ),
  ),
);

Future<bool> _confirm(BuildContext context, String title, String body, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// "🇹🇳 Tunisian" for a stored ISO code; older free text is shown as typed.
String nationalityLabel(String stored) {
  if (stored.trim().isEmpty) return 'Not added';
  final c = Countries.lookup(stored);
  return c == null ? stored : '${c.flag} ${c.nationality}';
}

/// "🇫🇷 France" for a stored ISO code; older free text is shown as typed.
String countryLabel(String stored) {
  if (stored.trim().isEmpty) return 'Not added';
  final c = Countries.lookup(stored);
  return c == null ? stored : '${c.flag} ${c.name}';
}

String _countdown(TravelDocument d, DateTime today) {
  final left = d.daysLeft(today);
  if (left == null) return 'No expiry date';
  if (left < 0) return 'Expired ${-left} ${-left == 1 ? 'day' : 'days'} ago';
  if (left == 0) return 'Expires today';
  return 'Expires in $left ${left == 1 ? 'day' : 'days'}';
}

/// A decrypted PDF shown page by page, rendered in memory (never written to
/// disk). Pages appear as they are rasterised.
class EncryptedPdfPreview extends StatelessWidget {
  const EncryptedPdfPreview({super.key, required this.bytes});
  final Uint8List bytes;

  Stream<Uint8List> _pages() async* {
    await for (final page in Printing.raster(bytes, dpi: 110)) {
      yield await page.toPng();
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<Uint8List>>(
    stream: _pages().fold<List<Uint8List>>([], (all, p) => [...all, p]).asStream(),
    builder: (context, snap) {
      if (snap.hasError) {
        return const Padding(
          padding: EdgeInsets.all(16),
          child: NomadNotice('This PDF could not be displayed.', problem: true),
        );
      }
      final pages = snap.data;
      if (pages == null) {
        return const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      if (pages.isEmpty) {
        return const Padding(padding: EdgeInsets.all(16), child: NomadNotice('This PDF has no pages.'));
      }
      return InteractiveViewer(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (var i = 0; i < pages.length; i++) ...[
              Image.memory(pages[i], semanticLabel: 'PDF page ${i + 1} of ${pages.length}'),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    },
  );
}

/// Android's camera app and photo picker (`nomad/photos`).
abstract final class _Photos {
  static const _channel = MethodChannel('nomad/photos');

  static Future<Uint8List?> get(BuildContext context, {required bool camera}) async {
    try {
      return await _channel.invokeMethod<Uint8List>(camera ? 'take' : 'choose');
    } on MissingPluginException {
      if (context.mounted) _say(context, 'Adding photos isn’t available on this device.');
    } on PlatformException catch (e) {
      if (context.mounted) _say(context, e.message ?? 'The camera or gallery could not be opened.');
    }
    return null;
  }
}

Widget _page(
  BuildContext context, {
  required String kicker,
  required String title,
  required List<Widget> children,
  List<NomadAppBarAction> actions = const [],
  Widget? fab,
}) {
  final m = NomadLayout.of(context).screenMargin;
  return Scaffold(
    backgroundColor: context.nomadColors.surfaceGround,
    floatingActionButton: fab,
    // Bottom corners belong to the shell (Kit tag left, Uncle Iroh right).
    floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    body: CustomScrollView(
      slivers: [
        NomadSliverAppBar(
          kicker: kicker,
          title: title,
          onBack: () => Navigator.of(context).maybePop(),
          actions: actions,
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(m, 8, m, 120),
          sliver: SliverList.list(children: children),
        ),
      ],
    ),
  );
}

// Home -----------------------------------------------------------------------

/// Travelers, documents and companions for the signed-in account.
class TravelersHome extends StatefulWidget {
  const TravelersHome({super.key, required this.store, required this.accounts});
  final TravelersStore store;
  final LocalAccounts accounts;
  @override
  State<TravelersHome> createState() => _TravelersHomeState();
}

class _TravelersHomeState extends State<TravelersHome> {
  String get owner => widget.accounts.session.value?.userId ?? LocalAccounts.offlineId;
  late Future<(List<Traveler>, List<TravelDocument>)> _data = _fetch();

  Future<(List<Traveler>, List<TravelDocument>)> _fetch() async =>
      (await widget.store.travelers(owner), await widget.store.documents(owner));

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = _fetch();
      });
    }
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _addTraveler(List<Traveler> existing) async {
    final t = await showModalBottomSheet<Traveler>(
      context: context,
      isScrollControlled: true,
      builder: (_) => TravelerForm(ownerId: owner, others: existing),
    );
    if (t == null) return;
    try {
      await widget.store.saveTraveler(t);
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    if (!widget.store.secure) {
      return _page(
        context,
        kicker: 'Profile',
        title: 'Travelers & documents',
        children: const [
          NomadNotice(
            'Secure storage isn’t available on this device, so NOMAD won’t store travelers or documents here. Nothing is saved unencrypted.',
            problem: true,
          ),
        ],
      );
    }
    return FutureBuilder<(List<Traveler>, List<TravelDocument>)>(
      future: _data,
      builder: (context, snap) {
        final data = snap.data;
        final today = DateTime.now();
        final travelers = data?.$1 ?? const <Traveler>[];
        // Archived documents are out of the way; renewed ones raise no banner.
        final docs = (data?.$2 ?? const <TravelDocument>[]).where((d) => !d.archived).toList();
        final expiredDocs = docs.where((d) => d.needsAttentionOn(today)).toList();
        final soonDocs = docs.where((d) => d.watched && d.stateOn(today) == DocumentState.expiringSoon).toList();
        final expired = expiredDocs.length;
        final soon = soonDocs.length;
        return _page(
          context,
          kicker: 'Profile · stored encrypted on this phone',
          title: 'Travelers & documents',
          fab: data == null
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => _addTraveler(travelers),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Add traveler'),
                ),
          children: [
            if (snap.hasError)
              NomadErrorCard(message: 'Your travelers could not be loaded.', actionLabel: 'Retry', onAction: _reload),
            if (data == null && !snap.hasError) const NomadSkeleton(lines: 3),
            if (expired > 0) ...[
              NomadNotice('$expired ${expired == 1 ? 'document has' : 'documents have'} expired.', problem: true),
              const SizedBox(height: 8),
            ],
            if (soon > 0) ...[
              NomadNotice('$soon ${soon == 1 ? 'document expires' : 'documents expire'} soon.'),
              const SizedBox(height: 8),
            ],
            if (expired + soon > 0) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NomadButton.secondary(
                  label: expired + soon == 1 ? 'Start the renewal' : 'Renew a document',
                  compact: true,
                  onPressed: () => _chooseRenewal(
                    context,
                    widget.store,
                    widget.accounts,
                    owner,
                    [...expiredDocs, ...soonDocs],
                    {for (final t in travelers) 'traveler:${t.id}': t.fullName},
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            NomadSection(
              title: 'Travelers',
              children: [
                NomadText(
                  'You and the people whose trips you organise (children, parents): full profiles with documents.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
                if (data != null && travelers.isEmpty)
                  NomadText(
                    'Add yourself first, then the people you travel for.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkTertiary,
                  ),
                for (final t in travelers)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      child: Text(t.fullName.trim().isEmpty ? '?' : t.fullName.trim().characters.first.toUpperCase()),
                    ),
                    title: Text(t.fullName),
                    subtitle: Text(
                      [
                        if (t.primary) 'Primary',
                        if (t.isMinorOn(today)) 'Minor',
                        '${(t.completeness * 100).round()}% complete',
                        '${docs.where((d) => d.holder == DocumentHolder.traveler && d.travelerId == t.id).length} documents',
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _push(
                      TravelerScreen(store: widget.store, accounts: widget.accounts, ownerId: owner, travelerId: t.id),
                    ),
                  ),
              ],
            ),
            NomadSection(
              title: 'More',
              children: [
                NomadLinkRow(
                  title: 'Document wallet',
                  value: docs.isEmpty ? 'No documents yet' : '${docs.length} documents',
                  onTap: () => _push(DocumentsScreen(store: widget.store, accounts: widget.accounts, ownerId: owner)),
                ),
                NomadLinkRow(
                  title: 'Companions',
                  value: 'Friends and relatives who travel with you',
                  onTap: () => _push(CompanionsScreen(store: widget.store, ownerId: owner, accounts: widget.accounts)),
                ),
                NomadLinkRow(
                  title: 'Shared with me',
                  value: 'Documents other accounts shared',
                  onTap: () => _push(SharedWithMeScreen(store: widget.store, viewerId: owner)),
                ),
                NomadLinkRow(
                  title: 'Backup & restore',
                  value: 'An encrypted file you keep, for a new phone',
                  onTap: () => _push(BackupScreen(store: widget.store, ownerId: owner)),
                ),
                if (widget.store.canAssignTrips)
                  NomadLinkRow(
                    title: 'Trips',
                    value: 'Travel history, who goes, checklists, entry requirements',
                    onTap: () => _push(TripsScreen(store: widget.store, accounts: widget.accounts, ownerId: owner)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            NomadText(
              'Available offline. Everything here stays on this phone, encrypted, and is never uploaded.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkTertiary,
            ),
          ],
        );
      },
    );
  }
}

// Traveler -------------------------------------------------------------------

class TravelerScreen extends StatefulWidget {
  const TravelerScreen({
    super.key,
    required this.store,
    required this.accounts,
    required this.ownerId,
    required this.travelerId,
  });
  final TravelersStore store;
  final LocalAccounts accounts;
  final String ownerId;
  final String travelerId;
  @override
  State<TravelerScreen> createState() => _TravelerScreenState();
}

class _TravelerScreenState extends State<TravelerScreen> {
  late Future<(Traveler?, List<Traveler>, List<TravelDocument>, List<(OwnedTrip, List<TripParticipant>)>)> _data =
      _fetch();

  Future<(Traveler?, List<Traveler>, List<TravelDocument>, List<(OwnedTrip, List<TripParticipant>)>)> _fetch() async =>
      (
        await widget.store.traveler(widget.ownerId, widget.travelerId),
        await widget.store.travelers(widget.ownerId),
        await widget.store.documents(widget.ownerId, travelerId: widget.travelerId, holder: DocumentHolder.traveler),
        await widget.store.travelHistory(widget.ownerId, personId: widget.travelerId),
      );

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = _fetch();
      });
    }
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  /// Things to check before travelling, from what is on file (no trip data).
  /// Archived documents don't count; a renewed one is not an expired document.
  List<(bool, String)> _checklist(Traveler t, List<TravelDocument> all, DateTime today) {
    final docs = all.where((d) => !d.archived).toList();
    final ids = docs.where((d) => d.type == DocumentType.passport || d.type == DocumentType.nationalId).toList();
    final validId = ids.where((d) => d.stateOn(today) != DocumentState.expired).toList();
    final passportOk = docs.any((d) => d.type == DocumentType.passport && (d.daysLeft(today) ?? 0) > 183);
    return [
      (t.completeness == 1, 'Profile details complete'),
      (validId.isNotEmpty, 'A valid passport or identity card on file'),
      (passportOk, 'Passport valid for more than six months'),
      (
        docs.any((d) => d.type == DocumentType.insurance && d.stateOn(today) != DocumentState.expired),
        'Travel insurance on file',
      ),
      (!docs.any((d) => d.needsAttentionOn(today)), 'No expired documents'),
      if (t.isMinorOn(today)) (t.guardianId != null, 'A guardian is set for this minor'),
    ];
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<(Traveler?, List<Traveler>, List<TravelDocument>, List<(OwnedTrip, List<TripParticipant>)>)>(
    future: _data,
    builder: (context, snap) {
      final c = context.nomadColors;
      final data = snap.data;
      final t = data?.$1;
      if (snap.hasError) {
        return _page(
          context,
          kicker: 'Traveler',
          title: 'Traveler',
          children: [
            NomadErrorCard(message: 'This traveler could not be loaded.', actionLabel: 'Retry', onAction: _reload),
          ],
        );
      }
      if (data == null) {
        return _page(context, kicker: 'Traveler', title: '…', children: const [NomadSkeleton(lines: 4)]);
      }
      if (t == null) {
        return _page(
          context,
          kicker: 'Traveler',
          title: 'Not found',
          children: const [NomadNotice('This traveler was deleted.')],
        );
      }
      final today = DateTime.now();
      final guardian = data.$2.where((x) => x.id == t.guardianId).firstOrNull;
      final wards = data.$2.where((x) => x.guardianId == t.id).toList();
      String or(String v) => v.trim().isEmpty ? 'Not added' : v.trim();
      return _page(
        context,
        kicker: [if (t.primary) 'Primary traveler' else 'Traveler', if (t.isMinorOn(today)) 'minor'].join(' · '),
        title: t.fullName,
        actions: [
          NomadAppBarAction(
            icon: NomadGlyphs.tag,
            label: 'Edit traveler',
            onPressed: () async {
              final edited = await showModalBottomSheet<Traveler>(
                context: context,
                isScrollControlled: true,
                builder: (_) => TravelerForm(ownerId: widget.ownerId, others: data.$2, initial: t),
              );
              if (edited == null) return;
              try {
                await widget.store.saveTraveler(edited);
              } catch (e) {
                if (context.mounted) _say(context, e);
              }
            },
          ),
        ],
        children: [
          NomadCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NomadText('Profile ${(t.completeness * 100).round()}% complete', spec: NomadTypeTokens.titleM),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: t.completeness,
                  minHeight: 8,
                  backgroundColor: c.surfaceGround,
                  color: c.accentMeadow,
                ),
                if (t.missing.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  NomadText('Missing: ${t.missing.join(', ')}', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                ],
              ],
            ),
          ),
          NomadSection(
            title: 'Details',
            children: [
              NomadLinkRow(
                title: 'Date of birth',
                value: t.dateOfBirth == null
                    ? 'Not added'
                    : '${_day(t.dateOfBirth!)} · ${ageOn(t.dateOfBirth!, today)} years',
                missing: t.dateOfBirth == null,
              ),
              NomadLinkRow(
                title: 'Nationality',
                value: nationalityLabel(t.nationality),
                missing: t.nationality.isEmpty,
              ),
              NomadLinkRow(title: 'Phone', value: or(PhoneNumbers.display(t.phone)), missing: t.phone.isEmpty),
              NomadLinkRow(
                title: 'Preferred language',
                value: or(t.preferredLanguage),
                missing: t.preferredLanguage.isEmpty,
              ),
              if (t.relationshipToAccount.isNotEmpty)
                NomadLinkRow(title: 'Relationship', value: t.relationshipToAccount),
              NomadLinkRow(title: 'Special requirements', value: or(t.specialRequirements)),
              NomadLinkRow(title: 'Accessibility', value: or(t.accessibility)),
              NomadLinkRow(title: 'Dietary preferences', value: t.dietary.isEmpty ? 'Not shared' : t.dietary),
              if (t.tags.isNotEmpty)
                Wrap(spacing: 6, runSpacing: 6, children: [for (final tag in t.tags) NomadPill(tag)]),
            ],
          ),
          NomadSection(
            title: 'Family',
            children: [
              NomadLinkRow(
                title: 'Guardian',
                value: guardian?.fullName ?? (t.isMinorOn(today) ? 'Not set' : 'None'),
                missing: guardian == null && t.isMinorOn(today),
              ),
              if (wards.isNotEmpty) NomadLinkRow(title: 'Guardian of', value: wards.map((w) => w.fullName).join(', ')),
            ],
          ),
          NomadSection(
            title: 'Preparation checklist',
            children: [
              for (final (ok, label) in _checklist(t, data.$3, today))
                Row(
                  children: [
                    Icon(
                      ok ? Icons.check_circle : Icons.radio_button_unchecked,
                      size: 20,
                      color: ok ? c.accentMeadow : c.inkTertiary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: NomadText(label, spec: NomadTypeTokens.bodyM),
                      ),
                    ),
                  ],
                ),
              NomadText(
                'Each trip has its own checklist under Travelers & documents → Trips.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkTertiary,
              ),
            ],
          ),
          NomadSection(
            title: 'Documents',
            children: [
              if (data.$3.isEmpty) NomadText('No documents yet.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
              if (data.$3.where((d) => d.archived).length case final n when n > 0)
                NomadText(
                  '$n archived ${n == 1 ? 'document is' : 'documents are'} in the document wallet, under “Archived”.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
              for (final d in data.$3.where((d) => !d.archived))
                _DocumentTile(
                  document: d,
                  onTap: () => _push(
                    DocumentScreen(
                      store: widget.store,
                      accounts: widget.accounts,
                      ownerId: widget.ownerId,
                      documentId: d.id,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              NomadButton.secondary(
                label: 'Add document',
                compact: true,
                onPressed: () async {
                  final doc = await showModalBottomSheet<TravelDocument>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => DocumentForm(
                      ownerId: widget.ownerId,
                      travelers: data.$2,
                      travelerId: t.id,
                      mrzScanner: documentMrzScanner,
                    ),
                  );
                  if (doc == null || !context.mounted) return;
                  await _saveDocumentFromForm(context, widget.store, doc);
                },
              ),
            ],
          ),
          if (Consistency.forPerson(
                profileName: t.fullName,
                profileBirthDate: t.dateOfBirth,
                profileNationality: t.nationality,
                documents: data.$3,
              )
              case final reports when reports.isNotEmpty)
            _ConsistencySection(reports),
          NomadSection(
            title: 'Travel history',
            children: [
              if (data.$4.isEmpty)
                NomadText(
                  'Not on any trip yet. Add travelers to your Bookings trips under Travelers & documents → Trips.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
              for (final (trip, people) in data.$4)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.flight_outlined),
                  title: Text(trip.title),
                  subtitle: Text(
                    [
                      trip.phaseOn(DateTime.now()).label,
                      '${_day(trip.startDate)} – ${_day(trip.endDate)}',
                      ?people.where((p) => p.personId == t.id).firstOrNull?.assignment.role.label,
                    ].join(' · '),
                  ),
                  onTap: () => _push(
                    TripDetailScreen(
                      store: widget.store,
                      accounts: widget.accounts,
                      ownerId: widget.ownerId,
                      tripId: trip.id,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NomadButton.secondary(
                label: 'Traveler card (QR)',
                compact: true,
                onPressed: () => _push(TravelerCardScreen(traveler: t)),
              ),
              NomadButton(
                label: 'Delete traveler',
                variant: NomadButtonVariant.destructive,
                compact: true,
                onPressed: () async {
                  if (!await _confirm(
                    context,
                    'Delete ${t.fullName}?',
                    'Their profile and ${data.$3.length} documents, with all attached pages, are removed from this phone for good.',
                    'Delete',
                  )) {
                    return;
                  }
                  try {
                    await widget.store.deleteTraveler(widget.ownerId, t.id);
                    if (context.mounted) Navigator.of(context).maybePop();
                  } catch (e) {
                    if (context.mounted) _say(context, e);
                  }
                },
              ),
            ],
          ),
        ],
      );
    },
  );
}

/// The icon for each kind of document (always shown next to its label).
IconData documentTypeIcon(DocumentType type) => switch (type) {
  DocumentType.passport => Icons.menu_book_outlined,
  DocumentType.nationalId => Icons.badge_outlined,
  DocumentType.visa => Icons.approval_outlined,
  DocumentType.drivingLicence => Icons.directions_car_outlined,
  DocumentType.insurance => Icons.health_and_safety_outlined,
  DocumentType.residencePermit => Icons.home_work_outlined,
  DocumentType.vaccination => Icons.vaccines_outlined,
  DocumentType.travelAuthorisation => Icons.airplane_ticket_outlined,
  DocumentType.birthCertificate => Icons.child_care_outlined,
  DocumentType.other => Icons.description_outlined,
};

class _DocumentTile extends StatelessWidget {
  const _DocumentTile({required this.document, required this.onTap});
  final TravelDocument document;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final today = DateTime.now();
    final state = document.stateOn(today);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      leading: Icon(documentTypeIcon(document.type)),
      title: Text(document.displayName),
      subtitle: Text(
        [
          document.maskedNumber,
          document.type == DocumentType.visa ? _visaCountdown(document, today) : _countdown(document, today),
          if (document.vaccination?.summary case final s? when s.isNotEmpty) s,
        ].join(' · '),
      ),
      // An archived or renewed document is no longer a warning.
      trailing: Text(
        document.archived
            ? 'Archived'
            : document.renewal == RenewalStatus.renewed
            ? 'Renewed'
            : state.label,
        style: TextStyle(
          color: !document.watched
              ? c.inkSecondary
              : switch (state) {
                  DocumentState.expired => c.signalSos,
                  DocumentState.expiringSoon => c.accentArrow,
                  _ => c.inkSecondary,
                },
        ),
      ),
    );
  }
}

/// Starting points for a new traveler; they only pre-fill, nothing is assumed.
enum _Template {
  blank('Blank', '', []),
  myself('Myself', 'Me', []),
  child('Child', 'Child', ['Family']),
  senior('Parent / senior', 'Parent', ['Family']);

  const _Template(this.label, this.relationship, this.tags);
  final String label;
  final String relationship;
  final List<String> tags;
}

class TravelerForm extends StatefulWidget {
  const TravelerForm({super.key, required this.ownerId, required this.others, this.initial});
  final String ownerId;
  final List<Traveler> others;
  final Traveler? initial;
  @override
  State<TravelerForm> createState() => _TravelerFormState();
}

class _TravelerFormState extends State<TravelerForm> {
  late final t = widget.initial;
  late final name = TextEditingController(text: t?.fullName ?? '');
  // Older free-text values ("Tunisian") are recognised and become ISO codes.
  late Country? nationality = Countries.lookup(t?.nationality);
  late String phone = t?.phone ?? '';
  late final language = TextEditingController(text: t?.preferredLanguage ?? '');
  late final special = TextEditingController(text: t?.specialRequirements ?? '');
  late final access = TextEditingController(text: t?.accessibility ?? '');
  late final dietary = TextEditingController(text: t?.dietary ?? '');
  late final tags = TextEditingController(text: t?.tags.join(', ') ?? '');
  late final relationship = TextEditingController(text: t?.relationshipToAccount ?? '');
  late DateTime? birth = t?.dateOfBirth;
  late bool primary = t?.primary ?? widget.others.isEmpty;
  late String? guardianId = t?.guardianId;
  String? problem;

  List<TextEditingController> get _all => [name, language, special, access, dietary, tags, relationship];

  /// The phone field's starting country: the traveler's nationality, else Tunisia.
  String get _phoneCountry => nationality?.iso ?? 'TN';

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  void _apply(_Template template) => setState(() {
    relationship.text = template.relationship;
    tags.text = template.tags.join(', ');
    if (template == _Template.myself) primary = true;
  });

  @override
  Widget build(BuildContext context) {
    final guardians = [
      for (final o in widget.others)
        if (o.id != t?.id) o,
    ];
    return _Sheet(
      title: t == null ? 'Add traveler' : 'Edit traveler',
      children: [
        if (t == null) ...[
          NomadText('Start from', spec: NomadTypeTokens.bodyS),
          Wrap(
            spacing: 6,
            children: [
              for (final tp in _Template.values) ActionChip(label: Text(tp.label), onPressed: () => _apply(tp)),
            ],
          ),
          const SizedBox(height: 10),
        ],
        NomadTextField(label: 'Full name', controller: name),
        const SizedBox(height: 10),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Date of birth'),
          subtitle: Text(birth == null ? 'Not added' : _day(birth!)),
          trailing: birth == null
              ? const Icon(Icons.calendar_today)
              : IconButton(
                  tooltip: 'Clear date',
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(() => birth = null),
                ),
          onTap: () async {
            final now = DateTime.now();
            final picked = await showDatePicker(
              context: context,
              firstDate: DateTime(now.year - 120),
              lastDate: now,
              initialDate: birth ?? DateTime(now.year - 30),
            );
            if (picked != null) setState(() => birth = picked);
          },
        ),
        CountryField(
          label: 'Nationality',
          value: nationality,
          nationality: true,
          hint: 'Choose a nationality',
          onChanged: (c) => setState(() => nationality = c),
        ),
        const SizedBox(height: 10),
        PhoneNumberField(
          label: 'Phone number',
          initialValue: phone,
          defaultCountry: _phoneCountry,
          onChanged: (v) => phone = v,
        ),
        const SizedBox(height: 10),
        NomadTextField(label: 'Preferred language', controller: language),
        const SizedBox(height: 10),
        NomadTextField(label: 'Relationship to you (optional)', hint: 'e.g. Me, Daughter', controller: relationship),
        const SizedBox(height: 10),
        NomadTextField(label: 'Special requirements (optional)', controller: special, minLines: 1, maxLines: 3),
        const SizedBox(height: 10),
        NomadTextField(label: 'Accessibility requirements (optional)', controller: access, minLines: 1, maxLines: 3),
        const SizedBox(height: 10),
        NomadTextField(
          label: 'Dietary preferences (optional, only if you want)',
          controller: dietary,
          minLines: 1,
          maxLines: 2,
        ),
        const SizedBox(height: 10),
        NomadTextField(label: 'Tags (comma separated)', hint: 'e.g. Family, Business', controller: tags),
        if (guardians.isNotEmpty) ...[
          const SizedBox(height: 10),
          DropdownButton<String?>(
            value: guardians.any((g) => g.id == guardianId) ? guardianId : null,
            isExpanded: true,
            hint: const Text('Guardian (optional)'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('No guardian')),
              for (final g in guardians) DropdownMenuItem<String?>(value: g.id, child: Text('Guardian: ${g.fullName}')),
            ],
            onChanged: (v) => setState(() => guardianId = v),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: primary,
          onChanged: (v) => setState(() => primary = v),
          title: const Text('Primary traveler'),
          subtitle: const Text('Usually yourself. There is one per account.'),
        ),
        if (problem != null) ...[NomadNotice(problem!, problem: true), const SizedBox(height: 8)],
        NomadButton(
          label: 'Save traveler',
          expand: true,
          onPressed: () {
            if (name.text.trim().isEmpty) return setState(() => problem = 'Enter the full name.');
            if (phone.isNotEmpty && !PhoneNumbers.isValid(phone)) {
              return setState(() => problem = 'Check the phone number: it isn’t valid for the chosen country.');
            }
            final now = DateTime.now();
            Navigator.pop(
              context,
              Traveler(
                id: t?.id ?? TravelersStore.newId('trv'),
                ownerId: widget.ownerId,
                fullName: name.text,
                primary: primary,
                dateOfBirth: birth,
                nationality: nationality?.iso ?? '',
                phone: phone,
                preferredLanguage: language.text,
                specialRequirements: special.text,
                accessibility: access.text,
                dietary: dietary.text,
                tags: [
                  for (final x in tags.text.split(','))
                    if (x.trim().isNotEmpty) x.trim(),
                ],
                guardianId: guardianId,
                relationshipToAccount: relationship.text,
                createdAt: t?.createdAt ?? now,
                updatedAt: now,
              ),
            );
          },
        ),
      ],
    );
  }
}

/// A QR code with only the fields the person ticks. No document numbers.
class TravelerCardScreen extends StatefulWidget {
  const TravelerCardScreen({super.key, required this.traveler});
  final Traveler traveler;
  @override
  State<TravelerCardScreen> createState() => _TravelerCardScreenState();
}

class _TravelerCardScreenState extends State<TravelerCardScreen> {
  bool nationality = false, language = true, accessibility = false, dietary = false, special = false;

  String get payload {
    final t = widget.traveler;
    return [
      'NOMAD traveler card',
      'Name: ${t.fullName}',
      if (nationality && t.nationality.isNotEmpty)
        'Nationality: ${Countries.lookup(t.nationality)?.nationality ?? t.nationality}',
      if (language && t.preferredLanguage.isNotEmpty) 'Language: ${t.preferredLanguage}',
      if (accessibility && t.accessibility.isNotEmpty) 'Accessibility: ${t.accessibility}',
      if (dietary && t.dietary.isNotEmpty) 'Dietary: ${t.dietary}',
      if (special && t.specialRequirements.isNotEmpty) 'Needs: ${t.specialRequirements}',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.traveler;
    final text = payload;
    final fits = text.length <= 900;
    return _page(
      context,
      kicker: 'Traveler card',
      title: t.fullName,
      children: [
        const NomadNotice(
          'Choose what the code shows. Anyone who scans it can read it. Document numbers are never included.',
        ),
        CheckboxListTile(
          value: nationality,
          onChanged: (v) => setState(() => nationality = v ?? false),
          title: const Text('Nationality'),
        ),
        CheckboxListTile(
          value: language,
          onChanged: (v) => setState(() => language = v ?? false),
          title: const Text('Preferred language'),
        ),
        CheckboxListTile(
          value: accessibility,
          onChanged: (v) => setState(() => accessibility = v ?? false),
          title: const Text('Accessibility requirements'),
        ),
        CheckboxListTile(
          value: special,
          onChanged: (v) => setState(() => special = v ?? false),
          title: const Text('Special requirements'),
        ),
        CheckboxListTile(
          value: dietary,
          onChanged: (v) => setState(() => dietary = v ?? false),
          title: const Text('Dietary preferences'),
        ),
        const SizedBox(height: 12),
        if (fits)
          Center(
            child: Semantics(
              label: 'Traveler card QR code',
              child: SizedBox(width: 240, height: 240, child: CustomPaint(painter: _QrPainter(text))),
            ),
          )
        else
          const NomadNotice('Too much text for one code. Untick a field.', problem: true),
        const SizedBox(height: 12),
        SelectableText(text),
      ],
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.value);
  final String value;
  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(QrCode.fromData(data: value, errorCorrectLevel: QrErrorCorrectLevel.M));
    final cell = size.shortestSide / image.moduleCount;
    // A code must stay dark on light whatever the theme: the fixed
    // high-contrast card tokens, not the themed surface and ink.
    canvas.drawRect(Offset.zero & size, Paint()..color = NomadEmergencyColors.cardBg);
    final paint = Paint()..color = NomadEmergencyColors.cardFg;
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + .2, cell + .2), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.value != value;
}

// Documents ------------------------------------------------------------------

class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key, required this.store, required this.accounts, required this.ownerId});
  final TravelersStore store;
  final LocalAccounts accounts;
  final String ownerId;
  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends State<DocumentsScreen> {
  DocumentType? type;
  DocumentState? state;

  /// The "Archived" filter: archived documents show only under it.
  bool archived = false;
  late Future<(List<TravelDocument>, List<Traveler>, List<Companion>)> _data = _fetch();

  Future<(List<TravelDocument>, List<Traveler>, List<Companion>)> _fetch() async => (
    await widget.store.documents(widget.ownerId),
    await widget.store.travelers(widget.ownerId),
    await widget.store.companions(widget.ownerId),
  );

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = _fetch();
      });
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(List<TravelDocument>, List<Traveler>, List<Companion>)>(
    future: _data,
    builder: (context, snap) {
      final c = context.nomadColors;
      final data = snap.data;
      final today = DateTime.now();
      final names = {
        for (final t in data?.$2 ?? const <Traveler>[]) 'traveler:${t.id}': t.fullName,
        for (final p in data?.$3 ?? const <Companion>[]) 'companion:${p.id}': '${p.fullName} (companion)',
      };
      final shown = [
        for (final d in data?.$1 ?? const <TravelDocument>[])
          if (d.archived == archived &&
              (type == null || d.type == type) &&
              (state == null || d.stateOn(today) == state))
            d,
      ];
      final archivedCount = (data?.$1 ?? const <TravelDocument>[]).where((d) => d.archived).length;
      return _page(
        context,
        kicker: 'Wallet · encrypted on this phone',
        title: 'Documents',
        fab: data == null || data.$2.isEmpty
            ? null
            : FloatingActionButton.extended(
                icon: const Icon(Icons.add),
                label: const Text('Add document'),
                onPressed: () async {
                  final doc = await showModalBottomSheet<TravelDocument>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => DocumentForm(
                      ownerId: widget.ownerId,
                      travelers: data.$2,
                      companions: data.$3,
                      mrzScanner: documentMrzScanner,
                    ),
                  );
                  if (doc == null || !context.mounted) return;
                  await _saveDocumentFromForm(context, widget.store, doc);
                },
              ),
        children: [
          if (snap.hasError)
            NomadErrorCard(message: 'Documents could not be loaded.', actionLabel: 'Retry', onAction: _reload),
          if (data == null && !snap.hasError) const NomadSkeleton(lines: 3),
          if (data != null && data.$2.isEmpty)
            const NomadNotice('Add a traveler first: every document belongs to a traveler or a companion.'),
          NomadChoiceRow<bool>(
            value: archived,
            options: [(false, 'In use'), (true, 'Archived ($archivedCount)')],
            onChanged: (v) => setState(() => archived = v),
          ),
          DropdownButton<DocumentType?>(
            value: type,
            isExpanded: true,
            items: [
              const DropdownMenuItem<DocumentType?>(value: null, child: Text('All types')),
              for (final t in DocumentType.values) DropdownMenuItem<DocumentType?>(value: t, child: Text(t.label)),
            ],
            onChanged: (v) => setState(() => type = v),
          ),
          DropdownButton<DocumentState?>(
            value: state,
            isExpanded: true,
            items: [
              const DropdownMenuItem<DocumentState?>(value: null, child: Text('Any status')),
              for (final s in DocumentState.values) DropdownMenuItem<DocumentState?>(value: s, child: Text(s.label)),
            ],
            onChanged: (v) => setState(() => state = v),
          ),
          const SizedBox(height: 8),
          if (data != null && shown.isEmpty)
            NomadText(
              data.$1.isEmpty
                  ? 'No documents yet.'
                  : archived && archivedCount == 0
                  ? 'No archived documents. A document you archive (after renewing it, for example) is kept here.'
                  : 'No document matches these filters.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkTertiary,
            ),
          for (final d in shown)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DocumentTile(
                  document: d,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DocumentScreen(
                        store: widget.store,
                        accounts: widget.accounts,
                        ownerId: widget.ownerId,
                        documentId: d.id,
                      ),
                    ),
                  ),
                ),
                NomadText(
                  names['${d.holder.name}:${d.holderId}'] ?? '',
                  spec: NomadTypeTokens.labelMicro,
                  color: c.inkTertiary,
                ),
                const Divider(),
              ],
            ),
        ],
      );
    },
  );
}

class DocumentScreen extends StatefulWidget {
  const DocumentScreen({
    super.key,
    required this.store,
    required this.accounts,
    required this.ownerId,
    required this.documentId,
  });
  final TravelersStore store;
  final LocalAccounts accounts;
  final String ownerId;
  final String documentId;
  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  bool reveal = false;
  bool busy = false;
  Future<_DocData>? _data;
  final Map<String, Uint8List> _images = {};

  @override
  void initState() {
    super.initState();
    _data = _fetch(log: true);
  }

  @override
  void dispose() {
    // Decrypted images live only in memory, for this screen.
    _images.clear();
    super.dispose();
  }

  Future<_DocData> _fetch({bool log = false}) async {
    final doc = await widget.store.document(widget.ownerId, widget.documentId, log: log);
    return _DocData(
      doc,
      await widget.store.travelers(widget.ownerId),
      doc == null ? const [] : await widget.store.pages(widget.ownerId, doc.id),
      doc == null ? const [] : await widget.store.shares(widget.ownerId, doc.id),
      doc == null ? const [] : await widget.store.versions(widget.ownerId, doc.id),
      doc == null ? const [] : await widget.store.accessHistory(widget.ownerId, doc.id),
      await widget.store.companions(widget.ownerId),
      doc == null
          ? const []
          : await widget.store.documents(widget.ownerId, travelerId: doc.holderId, holder: doc.holder),
      doc == null ? null : await widget.store.renewalTask(widget.ownerId, doc.id),
    );
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = _fetch();
      });
    }
  }

  Future<void> _setArchived(TravelDocument doc, bool archived) async {
    try {
      await widget.store.setArchived(widget.ownerId, doc.id, archived: archived);
      if (mounted) {
        _say(context, archived ? 'Archived. Find it in the wallet under “Archived”.' : 'Back in use.');
      }
    } catch (e) {
      if (mounted) _say(context, e);
    } finally {
      _reload();
    }
  }

  Future<void> _addPage(bool camera) async {
    final bytes = await _Photos.get(context, camera: camera);
    if (bytes == null || bytes.isEmpty || !mounted) return;
    setState(() => busy = true);
    try {
      await widget.store.addPage(widget.ownerId, widget.documentId, bytes);
      _reload();
    } catch (e) {
      if (mounted) _say(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Scans pages with the phone's document scanner (edges, crop, clean-up,
  /// several at once) and stores each one encrypted.
  Future<void> _scanPages(int existing) async {
    final scan = documentPageScanner;
    if (scan == null) return;
    final room = TravelersStore.maxPages - existing;
    if (room < 1) return _say(context, 'This document already has ${TravelersStore.maxPages} pages.');
    final pages = await scan(context, maxPages: room);
    if (pages == null || pages.isEmpty || !mounted) return;
    setState(() => busy = true);
    var added = 0;
    try {
      for (final bytes in pages) {
        await widget.store.addPage(widget.ownerId, widget.documentId, bytes);
        added++;
      }
      if (mounted) _say(context, added == 1 ? '1 page added.' : '$added pages added.');
    } catch (e) {
      if (mounted) _say(context, added == 0 ? e : '$added pages added, then: $e');
    } finally {
      _reload();
      if (mounted) setState(() => busy = false);
    }
  }

  /// Attaches a PDF (scanned document, insurance certificate…), encrypted.
  Future<void> _addPdf() async {
    setState(() => busy = true);
    try {
      final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf']);
      if (file == null || !mounted) return;
      final Uint8List bytes;
      try {
        bytes = await file.xFile.readAsBytes();
      } finally {
        await _clearPickerCopies();
      }
      await widget.store.addPage(widget.ownerId, widget.documentId, bytes);
      _reload();
    } on MissingPluginException {
      if (mounted) _say(context, 'Choosing files isn’t available on this device.');
    } catch (e) {
      if (mounted) _say(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _openPage(DocumentPage page) async {
    try {
      final bytes = _images[page.id] ?? await widget.store.readPage(widget.ownerId, page.id);
      _images[page.id] = bytes;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => Dialog(
          insetPadding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: page.isPdf
                    ? EncryptedPdfPreview(bytes: bytes)
                    : InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true)),
              ),
              TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close')),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  Future<void> _share(TravelDocument doc) async {
    final others = [
      for (final a in widget.accounts.all)
        if (a.id != widget.ownerId && !a.disabled) a,
    ];
    if (others.isEmpty) {
      _say(context, 'There is no other account on this phone to share with.');
      return;
    }
    var grantee = others.first.id;
    var days = 1;
    var files = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Share temporarily'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Another account on this phone can see this document until the time runs out or you stop sharing. Nothing leaves the phone.',
                ),
                DropdownButton<String>(
                  value: grantee,
                  isExpanded: true,
                  items: [for (final a in others) DropdownMenuItem(value: a.id, child: Text(a.displayName))],
                  onChanged: (v) => set(() => grantee = v ?? grantee),
                ),
                DropdownButton<int>(
                  value: days,
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('For 1 day')),
                    DropdownMenuItem(value: 3, child: Text('For 3 days')),
                    DropdownMenuItem(value: 7, child: Text('For 7 days')),
                    DropdownMenuItem(value: 30, child: Text('For 30 days')),
                  ],
                  onChanged: (v) => set(() => days = v ?? days),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: files,
                  onChanged: (v) => set(() => files = v ?? false),
                  title: const Text('Include attached pages'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Share')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await widget.store.shareDocument(
        widget.ownerId,
        doc.id,
        granteeId: grantee,
        validFor: Duration(days: days),
        includeFiles: files,
      );
      _reload();
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return FutureBuilder<_DocData>(
      future: _data,
      builder: (context, snap) {
        final data = snap.data;
        if (snap.hasError) {
          return _page(
            context,
            kicker: 'Document',
            title: 'Document',
            children: [
              NomadErrorCard(message: 'This document could not be opened.', actionLabel: 'Retry', onAction: _reload),
            ],
          );
        }
        if (data == null) {
          return _page(context, kicker: 'Document', title: '…', children: const [NomadSkeleton(lines: 4)]);
        }
        final doc = data.document;
        if (doc == null) {
          return _page(
            context,
            kicker: 'Document',
            title: 'Not found',
            children: const [NomadNotice('This document was deleted.')],
          );
        }
        final today = DateTime.now();
        final holderName = doc.holder == DocumentHolder.companion
            ? data.companions.where((p) => p.id == doc.holderId).firstOrNull?.fullName
            : data.travelers.where((t) => t.id == doc.holderId).firstOrNull?.fullName;
        final names = {for (final a in widget.accounts.all) a.id: a.displayName};
        final state = doc.stateOn(today);
        final holderTraveler = doc.holder == DocumentHolder.traveler
            ? data.travelers.where((t) => t.id == doc.holderId).firstOrNull
            : null;
        final consistency = Consistency.forDocument(
          document: doc,
          profileName: holderName ?? '',
          profileBirthDate: holderTraveler?.dateOfBirth,
          profileNationality: holderTraveler?.nationality ?? '',
          holderDocuments: data.holderDocuments,
          companion: doc.holder == DocumentHolder.companion,
        );
        final check = DocumentValidation.check(
          doc,
          today: today,
          birthDate: doc.holder == DocumentHolder.traveler
              ? data.travelers.where((t) => t.id == doc.holderId).firstOrNull?.dateOfBirth
              : null,
        );
        return _page(
          context,
          kicker: '${state.label} · ${holderName ?? ''}${doc.holder == DocumentHolder.companion ? ' (companion)' : ''}',
          title: doc.displayName,
          actions: [
            NomadAppBarAction(
              icon: NomadGlyphs.tag,
              label: 'Edit document',
              onPressed: () async {
                final edited = await showModalBottomSheet<TravelDocument>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => DocumentForm(
                    ownerId: widget.ownerId,
                    travelers: data.travelers,
                    companions: data.companions,
                    initial: doc,
                    mrzScanner: documentMrzScanner,
                  ),
                );
                if (edited == null || !context.mounted) return;
                if (await _saveDocumentFromForm(context, widget.store, edited, previous: doc) != null) _reload();
              },
            ),
          ],
          children: [
            if (doc.archived) ...[
              NomadNotice('Archived on ${_day(doc.archivedAt!)}. It no longer counts for alerts, banners or checks.'),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NomadButton.secondary(
                  label: 'Take out of the archive',
                  compact: true,
                  onPressed: () => _setArchived(doc, false),
                ),
              ),
            ] else if (doc.renewal == RenewalStatus.renewed && state == DocumentState.expired)
              NomadNotice('${_countdown(doc, today)}. Renewed: no alerts for this document.')
            else if (state == DocumentState.expired)
              NomadNotice(_countdown(doc, today), problem: true)
            else if (state == DocumentState.expiringSoon)
              NomadNotice('${_countdown(doc, today)}. Renewal: ${doc.renewal.label.toLowerCase()}.'),
            if (doc.watched &&
                data.renewal == null &&
                (state == DocumentState.expired || state == DocumentState.expiringSoon))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NomadButton.secondary(
                  label: 'Start the renewal',
                  compact: true,
                  onPressed: () async {
                    await _openRenewal(context, widget.store, widget.accounts, widget.ownerId, doc.id);
                    _reload();
                  },
                ),
              ),
            NomadSection(
              title: 'Details',
              children: [
                NomadLinkRow(
                  title: 'Number',
                  value: reveal ? doc.number : doc.maskedNumber,
                  onTap: () => setState(() => reveal = !reveal),
                ),
                NomadLinkRow(title: 'Issuing country', value: countryLabel(doc.issuingCountry)),
                NomadLinkRow(title: 'Issued', value: doc.issuedOn == null ? 'Not added' : _day(doc.issuedOn!)),
                NomadLinkRow(
                  title: 'Expires',
                  value: doc.expiresOn == null
                      ? 'No expiry date'
                      : '${_day(doc.expiresOn!)} · ${_countdown(doc, today)}',
                ),
                NomadLinkRow(title: 'Renewal', value: doc.renewal.label),
                if (doc.notes.isNotEmpty) NomadLinkRow(title: 'Notes', value: doc.notes),
                if (doc.replacesId case final old? when data.holderDocuments.any((d) => d.id == old))
                  NomadLinkRow(
                    title: 'Replaces',
                    value: data.holderDocuments.firstWhere((d) => d.id == old).displayName,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DocumentScreen(
                          store: widget.store,
                          accounts: widget.accounts,
                          ownerId: widget.ownerId,
                          documentId: old,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            NomadSection(
              title: 'Renewal assistant',
              children: [
                if (data.renewal case final task?)
                  NomadLinkRow(
                    title: 'Step ${task.reached.index + 1} of ${RenewalStep.values.length}',
                    value: task.finished
                        ? RenewalStep.documentReceived.label
                        : '${task.reached.label} · next: ${RenewalStep.values[task.reached.index + 1].label.toLowerCase()}',
                    onTap: () async {
                      await _openRenewal(context, widget.store, widget.accounts, widget.ownerId, doc.id);
                      _reload();
                    },
                  )
                else ...[
                  NomadText(
                    'Keep track of the appointment, the application and the new document, with reminders.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: NomadButton.secondary(
                      label: 'Renew this document',
                      compact: true,
                      onPressed: () async {
                        await _openRenewal(context, widget.store, widget.accounts, widget.ownerId, doc.id);
                        _reload();
                      },
                    ),
                  ),
                ],
              ],
            ),
            NomadSection(
              title: 'Checks',
              children: [
                NomadLinkRow(
                  title: 'Number format',
                  value: check.formatOk ? 'Looks right for a ${doc.type.label.toLowerCase()}' : 'Doesn’t look right',
                ),
                NomadLinkRow(
                  title: 'Information',
                  value: check.problems.isEmpty ? 'Complete and consistent' : check.problems.first,
                  missing: check.problems.isNotEmpty,
                ),
                NomadLinkRow(title: 'Expiry', value: state.label),
                NomadLinkRow(title: 'Authenticity', value: 'Not verified'),
                NomadText(DocumentCheck.authenticityNote, spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
              ],
            ),
            if (doc.type == DocumentType.visa) _VisaSection(doc),
            if (doc.vaccination case final record? when record.doses.isNotEmpty) _VaccinationSection(record),
            if (consistency.isNotEmpty) _ConsistencySection(consistency),
            NomadSection(
              title: 'Pages (${data.pages.length})',
              children: [
                for (final page in data.pages)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(page.isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined),
                    title: Text('${page.isPdf ? 'PDF' : 'Page'} ${page.position + 1}'),
                    subtitle: Text('Added ${_moment(page.addedAt)} · encrypted · tap to view'),
                    onTap: () => _openPage(page),
                    trailing: IconButton(
                      tooltip: 'Remove page',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (!await _confirm(
                          context,
                          'Remove this page?',
                          'The encrypted image is deleted from this phone.',
                          'Remove',
                        )) {
                          return;
                        }
                        await widget.store.removePage(widget.ownerId, page.id);
                        _images.remove(page.id);
                        _reload();
                      },
                    ),
                  ),
                if (documentPageScanner != null) ...[
                  NomadButton(
                    label: 'Scan pages',
                    expand: true,
                    onPressed: busy ? null : () => _scanPages(data.pages.length),
                  ),
                  const SizedBox(height: 8),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    NomadButton.secondary(
                      label: 'Take photo',
                      compact: true,
                      onPressed: busy ? null : () => _addPage(true),
                    ),
                    NomadButton.secondary(
                      label: 'Choose image',
                      compact: true,
                      onPressed: busy ? null : () => _addPage(false),
                    ),
                    NomadButton.secondary(label: 'Add PDF', compact: true, onPressed: busy ? null : _addPdf),
                  ],
                ),
                NomadText(
                  '${documentPageScanner != null ? 'Scan finds the page edges, straightens and cleans it, several pages at once. ' : ''}'
                  'Photos (JPEG/PNG) and PDFs up to 8 MB, ${TravelersStore.maxPages} per document. Stored encrypted; viewable offline.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
              ],
            ),
            NomadSection(
              title: 'Sharing',
              children: [
                for (final s in data.shares)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(names[s.granteeId] ?? 'A deleted account'),
                    subtitle: Text(
                      s.revokedAt != null
                          ? 'Stopped ${_moment(s.revokedAt!)}'
                          : s.activeAt(DateTime.now())
                          ? 'Until ${_moment(s.expiresAt)}${s.includeFiles ? ' · with pages' : ''}'
                          : 'Ended ${_moment(s.expiresAt)}',
                    ),
                    trailing: s.activeAt(DateTime.now())
                        ? TextButton(
                            onPressed: () async {
                              await widget.store.revokeShare(widget.ownerId, s.id);
                              _reload();
                            },
                            child: const Text('Stop'),
                          )
                        : null,
                  ),
                NomadButton.secondary(label: 'Share temporarily', compact: true, onPressed: () => _share(doc)),
              ],
            ),
            if (data.versions.isNotEmpty)
              NomadSection(
                title: 'Earlier versions',
                children: [
                  for (final v in data.versions)
                    NomadLinkRow(
                      title: 'Before ${_moment(v.savedAt)}',
                      value:
                          '${v.document.maskedNumber} · expires ${v.document.expiresOn == null ? '—' : _day(v.document.expiresOn!)}',
                    ),
                ],
              ),
            NomadSection(
              title: 'Access history',
              children: [
                for (final a in data.access)
                  NomadLinkRow(
                    title: a.action.label,
                    value:
                        '${_moment(a.at)}${a.actorId == widget.ownerId ? '' : ' · ${names[a.actorId] ?? 'another account'}'}',
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (!doc.archived) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NomadButton.secondary(
                  label: 'Archive document',
                  compact: true,
                  onPressed: () async {
                    if (!await _confirm(
                      context,
                      'Archive ${doc.displayName}?',
                      'It stays in your wallet under “Archived”, with its pages, and stops counting for alerts, '
                          'banners and checks. You can take it back out at any time.',
                      'Archive',
                    )) {
                      return;
                    }
                    await _setArchived(doc, true);
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
            NomadButton(
              label: 'Delete document',
              variant: NomadButtonVariant.destructive,
              compact: true,
              onPressed: () async {
                if (!await _confirm(
                  context,
                  'Delete ${doc.displayName}?',
                  'The document, its ${data.pages.length} encrypted pages, versions and sharing are removed from this phone for good.',
                  'Delete',
                )) {
                  return;
                }
                try {
                  await widget.store.deleteDocument(widget.ownerId, doc.id);
                  if (context.mounted) Navigator.of(context).maybePop();
                } catch (e) {
                  if (context.mounted) _say(context, e);
                }
              },
            ),
          ],
        );
      },
    );
  }
}

class _DocData {
  const _DocData(
    this.document,
    this.travelers,
    this.pages,
    this.shares,
    this.versions,
    this.access,
    this.companions,
    this.holderDocuments,
    this.renewal,
  );

  /// The document's renewal task, if one was started.
  final RenewalTask? renewal;

  /// Every document of the same person (for comparisons).
  final List<TravelDocument> holderDocuments;
  final TravelDocument? document;
  final List<Traveler> travelers;
  final List<DocumentPage> pages;
  final List<DocumentShare> shares;
  final List<DocumentVersion> versions;
  final List<DocumentAccess> access;
  final List<Companion> companions;
}

class DocumentForm extends StatefulWidget {
  const DocumentForm({
    super.key,
    required this.ownerId,
    required this.travelers,
    this.companions = const [],
    this.travelerId,
    this.companionId,
    this.initial,
    this.mrzScanner,
    this.renews,
    this.qrScanner,
    this.visaScanner,
  });

  /// Reads a QR code's text; defaults to [documentQrScanner].
  final Future<String?> Function(BuildContext context)? qrScanner;

  /// Reads a visa sticker's text; defaults to [documentVisaScanner], then
  /// to [mrzScanner].
  final Future<String?> Function(BuildContext context)? visaScanner;
  final String ownerId;
  final List<Traveler> travelers;
  final List<Companion> companions;

  /// The older document this new one renews: same holder and type to start
  /// with, and the new document is linked to it.
  final TravelDocument? renews;

  /// Preselects a traveler, or a companion with [companionId].
  final String? travelerId;
  final String? companionId;
  final TravelDocument? initial;

  /// Reads MRZ text from a photo (on-device OCR); null hides "Scan".
  final Future<String?> Function(BuildContext context)? mrzScanner;
  @override
  State<DocumentForm> createState() => _DocumentFormState();
}

class _DocumentFormState extends State<DocumentForm> {
  late final d = widget.initial;
  late DocumentType type = d?.type ?? widget.renews?.type ?? DocumentType.passport;

  /// "traveler:<id>" or "companion:<id>".
  late String? holderKey = d != null
      ? '${d!.holder.name}:${d!.holderId}'
      : widget.renews != null
      ? '${widget.renews!.holder.name}:${widget.renews!.holderId}'
      : widget.companionId != null
      ? 'companion:${widget.companionId}'
      : widget.travelerId != null
      ? 'traveler:${widget.travelerId}'
      : (widget.travelers.firstOrNull == null ? null : 'traveler:${widget.travelers.first.id}');
  late final number = TextEditingController(text: d?.number ?? '');
  late final title = TextEditingController(text: d?.title ?? widget.renews?.title ?? '');
  late Country? country = Countries.lookup(d?.issuingCountry ?? widget.renews?.issuingCountry);
  late final notes = TextEditingController(text: d?.notes ?? '');
  late DateTime? issued = d?.issuedOn;
  late DateTime? expires = d?.expiresOn;
  late RenewalStatus renewal = d?.renewal ?? RenewalStatus.notNeeded;
  String? problem;
  String? mrzNote;

  /// What the MRZ says about the holder, and the number it belongs to: kept
  /// only while the document number is still the one that was read.
  late MrzIdentity? mrz = d?.mrz;
  late String? mrzNumber = d?.mrz == null ? null : d!.number;

  // Visa details (kept only for a visa).
  late VisaCategory? visaCategory = d?.visa?.category;
  late DateTime? validFrom = d?.visa?.validFrom;
  late VisaEntries? visaEntries = d?.visa?.entries;
  late final stayDays = TextEditingController(text: d?.visa?.stayDays?.toString() ?? '');
  late final remarks = TextEditingController(text: d?.visa?.remarks ?? '');

  /// Doses read from vaccination certificate codes.
  late VaccinationRecord? vaccination = d?.vaccination;
  String? scanNote;

  @override
  void dispose() {
    for (final c in [number, title, notes, stayDays, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<DateTime?> _pick(DateTime? current, {required bool future}) {
    final now = DateTime.now();
    return showDatePicker(
      context: context,
      firstDate: DateTime(now.year - 30),
      lastDate: future ? DateTime(now.year + 30) : now,
      initialDate: current ?? now,
    );
  }

  TravelDocument? _build() {
    final key = holderKey;
    if (key == null) return null;
    final [kind, id] = key.split(':');
    final now = DateTime.now();
    final typed = DocumentValidation.normalizeNumber(number.text);
    return TravelDocument(
      mrz: type.hasMrz && mrz != null && typed == mrzNumber ? mrz : null,
      visa: type == DocumentType.visa
          ? VisaDetails(
              category: visaCategory,
              validFrom: validFrom,
              entries: visaEntries,
              stayDays: int.tryParse(stayDays.text.trim()),
              remarks: remarks.text,
            )
          : null,
      vaccination: type == DocumentType.vaccination && (vaccination?.doses.isNotEmpty ?? false) ? vaccination : null,
      archivedAt: d?.archivedAt,
      replacesId: d?.replacesId ?? widget.renews?.id,
      id: d?.id ?? TravelersStore.newId('doc'),
      ownerId: widget.ownerId,
      travelerId: id,
      holder: DocumentHolder.parse(kind),
      type: type,
      number: DocumentValidation.normalizeNumber(number.text),
      title: title.text,
      issuingCountry: country?.iso ?? '',
      issuedOn: issued,
      expiresOn: expires,
      renewal: renewal,
      notes: notes.text,
      createdAt: d?.createdAt ?? now,
      updatedAt: now,
    );
  }

  DateTime? get _birthDate {
    final key = holderKey;
    if (key == null || !key.startsWith('traveler:')) return null;
    return widget.travelers.where((t) => 'traveler:${t.id}' == key).firstOrNull?.dateOfBirth;
  }

  /// Fills the form from MRZ text after the person confirms what was read.
  Future<void> _applyMrz(String text) async {
    final m = Mrz.parse(text);
    if (m == null) {
      setState(
        () => mrzNote = 'No machine-readable zone was found. Photograph only the lines of letters and < at the bottom, flat, without glare.',
      );
      return;
    }
    final c = Mrz.country(m.issuingState);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlg) => AlertDialog(
        title: Text(m.checksOk ? 'Use these details?' : 'Check digits don’t match'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Type: ${m.isPassport
                  ? 'Passport'
                  : m.isVisa
                  ? 'Visa'
                  : type == DocumentType.residencePermit
                  ? 'Residence permit'
                  : 'Identity card'} (${m.format})',
            ),
            Text('Number: ${m.documentNumber}'),
            Text('Issued by: ${c?.name ?? m.issuingState}'),
            Text('Expires: ${m.expiryDate == null ? 'unreadable' : _day(m.expiryDate!)}'),
            Text('Name: ${m.surname} ${m.givenNames}'.trim()),
            Text('Date of birth: ${m.birthDate == null ? 'unreadable' : _day(m.birthDate!)}'),
            Text('Nationality: ${Mrz.country(m.nationality)?.name ?? m.nationality}'),
            if (m.sex.isNotEmpty) Text('Sex: ${m.sex}'),
            const SizedBox(height: 8),
            Text(
              m.checksOk
                  ? 'The check digits match. That means the text was read correctly, not that the document is genuine.'
                  : 'These fields failed their check digits: ${m.failedChecks.join(', ')}. The text may have been misread; compare with the document.',
            ),
            if (m.corrections.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Likely misreads corrected: ${m.corrections.join('; ')}.'),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dlg, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dlg, true), child: const Text('Fill the form')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      // A residence permit card has the same MRZ as an identity card: the
      // type the person chose is kept.
      type = m.isPassport
          ? DocumentType.passport
          : m.isVisa
          ? DocumentType.visa
          : type == DocumentType.residencePermit
          ? DocumentType.residencePermit
          : DocumentType.nationalId;
      number.text = m.documentNumber;
      mrzNumber = DocumentValidation.normalizeNumber(m.documentNumber);
      mrz = MrzIdentity(
        surname: m.surname,
        givenNames: m.givenNames,
        birthDate: m.birthDate,
        nationality: m.nationality,
        sex: m.sex,
        format: m.format,
        checksOk: m.checksOk,
      );
      if (c != null) country = c;
      if (m.expiryDate != null) expires = m.expiryDate;
      mrzNote = m.checksOk
          ? 'Filled from the MRZ. Review before saving.'
          : 'Filled from the MRZ with failed check digits. Review carefully.';
    });
  }

  String? get _holderName {
    final key = holderKey;
    if (key == null) return null;
    return widget.travelers.where((t) => 'traveler:${t.id}' == key).firstOrNull?.fullName ??
        widget.companions.where((p) => 'companion:${p.id}' == key).firstOrNull?.fullName;
  }

  /// Reads a vaccination certificate code and, once confirmed, adds its dose
  /// and fills the form. Nothing is saved here.
  Future<void> _applyCertificate(String text) async {
    final HealthCertificate cert;
    try {
      cert = DigitalCovidCertificate.parse(text);
    } on HealthCertificateException catch (e) {
      setState(() => scanNote = e.message);
      return;
    }
    if (cert.kind != HealthCertificateKind.vaccination || cert.doses.isEmpty) {
      setState(
        () => scanNote = 'This code is a ${cert.kind.label}, not a vaccination certificate. Nothing was filled in.',
      );
      return;
    }
    final ok = await _reviewCertificate(context, cert, existing: vaccination, profileName: _holderName);
    if (!ok || !mounted) return;
    setState(() {
      type = DocumentType.vaccination;
      vaccination = (vaccination ?? const VaccinationRecord()).merge(cert.toRecord());
      final last = vaccination!.latest!;
      if (last.certificateId.isNotEmpty) number.text = last.certificateId;
      country = Countries.byIso(last.country) ?? country;
      issued = last.date ?? issued;
      if (title.text.trim().isEmpty) title.text = 'COVID-19';
      scanNote = 'Filled from the code. Its signature was not verified. Review before saving.';
    });
  }

  /// Reads a visa sticker's text, shows the review screen and fills the form
  /// with what the person confirmed. Nothing is saved here.
  Future<void> _applyVisaText(String text) async {
    final scan = VisaTextParser.parse(text);
    if (scan.isEmpty) {
      setState(
        () => scanNote = 'Nothing on the visa could be read. Photograph the whole sticker, flat and without glare, or enter the details by hand.',
      );
      return;
    }
    final result = await showModalBottomSheet<_VisaReviewResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _VisaReviewSheet(scan),
    );
    if (result == null || !mounted) return;
    setState(() {
      type = DocumentType.visa;
      number.text = result.number;
      if (result.validUntil != null) expires = result.validUntil;
      validFrom = result.validFrom ?? validFrom;
      visaCategory = result.category ?? visaCategory;
      visaEntries = result.entries ?? visaEntries;
      if (result.stayDays != null) stayDays.text = '${result.stayDays}';
      if (result.country != null) country = result.country;
      final m = scan.mrz;
      if (m != null) {
        // Kept only while the number is still the one the MRZ carries.
        mrzNumber = DocumentValidation.normalizeNumber(m.documentNumber);
        mrz = MrzIdentity(
          surname: m.surname,
          givenNames: m.givenNames,
          birthDate: m.birthDate,
          nationality: m.nationality,
          sex: m.sex,
          format: m.format,
          checksOk: m.checksOk,
        );
      }
      scanNote = 'Filled from the visa. Review before saving.';
    });
  }

  Future<void> _typeMrz() async {
    final entered = await showDialog<String>(
      context: context,
      builder: (dlg) => _DialogFields(
        values: [''],
        builder: (_, fields) => AlertDialog(
          title: const Text('Enter the MRZ'),
          content: TextField(
            controller: fields[0],
            maxLines: 3,
            style: const TextStyle(fontFamily: 'monospace'),
            decoration: const InputDecoration(
              hintText: 'The 2 lines at the bottom of the photo page (passport, visa), or 3 lines (card)',
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dlg), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dlg, fields[0].text), child: const Text('Read')),
          ],
        ),
      ),
    );
    if (entered != null && entered.trim().isNotEmpty) await _applyMrz(entered);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final draft = _build();
    final check = draft == null ? null : DocumentValidation.check(draft, birthDate: _birthDate);
    final people = <DropdownMenuItem<String>>[
      for (final t in widget.travelers)
        DropdownMenuItem(value: 'traveler:${t.id}', child: Text('${t.fullName} · traveler')),
      for (final p in widget.companions)
        DropdownMenuItem(value: 'companion:${p.id}', child: Text('${p.fullName} · companion')),
    ];
    return _Sheet(
      title: d != null
          ? 'Edit document'
          : widget.renews != null
          ? 'New document'
          : 'Add document',
      children: [
        if (d == null && widget.renews != null) ...[
          NomadNotice('This replaces ${widget.renews!.displayName}. Enter the new number and dates.'),
          const SizedBox(height: 10),
        ],
        DropdownButton<DocumentType>(
          value: type,
          isExpanded: true,
          items: [
            for (final t in DocumentType.values)
              DropdownMenuItem(
                value: t,
                child: Row(
                  children: [
                    Icon(documentTypeIcon(t), size: 20),
                    const SizedBox(width: 10),
                    Expanded(child: Text(t.label, overflow: TextOverflow.ellipsis)),
                  ],
                ),
              ),
          ],
          onChanged: (v) => setState(() {
            type = v ?? type;
            // A document that never expires keeps no expiry date.
            if (!type.hasExpiry) expires = null;
          }),
        ),
        NomadText('Belongs to', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
        DropdownButton<String>(
          value: people.any((i) => i.value == holderKey) ? holderKey : null,
          isExpanded: true,
          hint: const Text('Choose the person'),
          items: people,
          onChanged: (v) => setState(() => holderKey = v),
        ),
        if (type == DocumentType.visa) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if ((widget.visaScanner ?? documentVisaScanner ?? widget.mrzScanner) case final scan?)
                NomadButton.secondary(
                  label: 'Scan visa',
                  compact: true,
                  onPressed: () async {
                    final text = await scan(context);
                    if (text != null && mounted) await _applyVisaText(text);
                  },
                ),
              NomadButton.secondary(
                label: 'Type the visa text',
                compact: true,
                onPressed: () async {
                  final text = await _askText(
                    context,
                    title: 'Enter the visa text',
                    hint: 'The two lines of letters and < at the bottom of the visa, and any printed lines above them',
                    action: 'Read',
                    maxLines: 6,
                  );
                  if (text != null && text.trim().isNotEmpty && mounted) await _applyVisaText(text);
                },
              ),
            ],
          ),
          if (scanNote != null) NomadText(scanNote!, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          const SizedBox(height: 8),
        ],
        if (type == DocumentType.vaccination) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if ((widget.qrScanner ?? documentQrScanner) case final scan?)
                NomadButton.secondary(
                  label: 'Scan vaccination QR',
                  compact: true,
                  onPressed: () async {
                    final text = await scan(context);
                    if (text != null && mounted) await _applyCertificate(text);
                  },
                ),
              NomadButton.secondary(
                label: 'Paste the code text',
                compact: true,
                onPressed: () async {
                  final text = await _askText(
                    context,
                    title: 'Paste the code',
                    hint: 'The text of the QR code: it starts with HC1:',
                    action: 'Read',
                  );
                  if (text != null && text.trim().isNotEmpty && mounted) await _applyCertificate(text);
                },
              ),
            ],
          ),
          if (scanNote != null) NomadText(scanNote!, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          if (vaccination case final record? when record.doses.isNotEmpty) ...[
            const SizedBox(height: 6),
            _DoseList(record, onRemove: (dose) => setState(() => vaccination = record.without(dose))),
            NomadText(_signatureNote, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          ] else
            NomadText(
              'Reads EU Digital COVID Certificate codes, on this phone. You can also fill in the fields by hand.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
          const SizedBox(height: 8),
        ],
        if (type.hasMrz && type != DocumentType.visa) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.mrzScanner != null)
                NomadButton.secondary(
                  label: 'Scan MRZ',
                  compact: true,
                  onPressed: () async {
                    final text = await widget.mrzScanner!(context);
                    if (text != null && mounted) await _applyMrz(text);
                  },
                ),
              NomadButton.secondary(label: 'Type MRZ', compact: true, onPressed: _typeMrz),
            ],
          ),
          if (mrzNote != null) NomadText(mrzNote!, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          if (draft?.mrz != null)
            NomadText(
              'The name, date of birth and nationality read from the MRZ are kept with this document, encrypted, '
              'to compare with the profile.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
          const SizedBox(height: 8),
        ],
        NomadTextField(
          label: type.numberLabel,
          controller: number,
          monospace: true,
          textCapitalization: TextCapitalization.characters,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        NomadTextField(
          label: type == DocumentType.insurance ? 'Insurer (optional)' : 'Label (optional)',
          hint: switch (type) {
            DocumentType.visa => 'e.g. Schengen',
            DocumentType.travelAuthorisation => 'e.g. ESTA, eTA',
            DocumentType.vaccination => 'e.g. Yellow fever, COVID-19',
            _ => null,
          },
          controller: title,
        ),
        const SizedBox(height: 10),
        CountryField(
          label: type == DocumentType.passport ? 'Issuing country' : 'Issuing country (optional)',
          value: country,
          hint: 'Choose the country',
          onChanged: (v) => setState(() => country = v),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Issue date (optional)'),
          subtitle: Text(issued == null ? 'Not added' : _day(issued!)),
          onTap: () async {
            final v = await _pick(issued, future: false);
            if (v != null) setState(() => issued = v);
          },
          trailing: issued == null
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(() => issued = null),
                ),
        ),
        if (!type.hasExpiry)
          NomadText(
            'A ${type.label.toLowerCase()} doesn’t expire: no expiry date is kept.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          )
        else
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              type == DocumentType.visa
                  ? 'Valid until (expiry date)'
                  : type.requiresExpiry
                  ? 'Expiry date'
                  : 'Expiry date (if any)',
            ),
            subtitle: Text(expires == null ? 'No expiry date' : _day(expires!)),
            onTap: () async {
              final v = await _pick(expires, future: true);
              if (v != null) setState(() => expires = v);
            },
            trailing: expires == null
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() => expires = null),
                  ),
          ),
        if (type == DocumentType.visa) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Valid from (optional)'),
            subtitle: Text(validFrom == null ? 'Not added' : _day(validFrom!)),
            onTap: () async {
              final now = DateTime.now();
              final v = await showDatePicker(
                context: context,
                firstDate: DateTime(now.year - 30),
                lastDate: DateTime(now.year + 30),
                initialDate: validFrom ?? now,
              );
              if (v != null) setState(() => validFrom = v);
            },
            trailing: validFrom == null
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() => validFrom = null),
                  ),
          ),
          DropdownButton<VisaCategory?>(
            value: visaCategory,
            isExpanded: true,
            hint: const Text('Visa type (optional)'),
            items: [
              const DropdownMenuItem<VisaCategory?>(value: null, child: Text('Visa type: not added')),
              for (final v in VisaCategory.values) DropdownMenuItem<VisaCategory?>(value: v, child: Text(v.label)),
            ],
            onChanged: (v) => setState(() => visaCategory = v),
          ),
          DropdownButton<VisaEntries?>(
            value: visaEntries,
            isExpanded: true,
            hint: const Text('Number of entries (optional)'),
            items: [
              const DropdownMenuItem<VisaEntries?>(value: null, child: Text('Entries: not added')),
              for (final v in VisaEntries.values) DropdownMenuItem<VisaEntries?>(value: v, child: Text(v.label)),
            ],
            onChanged: (v) => setState(() => visaEntries = v),
          ),
          const SizedBox(height: 6),
          NomadTextField(
            label: 'Duration of stay in days (optional)',
            controller: stayDays,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          NomadTextField(label: 'Remarks on the visa (optional)', controller: remarks, minLines: 1, maxLines: 2),
          const SizedBox(height: 10),
        ],
        DropdownButton<RenewalStatus>(
          value: renewal,
          isExpanded: true,
          items: [for (final r in RenewalStatus.values) DropdownMenuItem(value: r, child: Text(r.label))],
          onChanged: (v) => setState(() => renewal = v ?? renewal),
        ),
        NomadTextField(label: 'Notes (optional)', controller: notes, minLines: 1, maxLines: 3),
        if (check != null && number.text.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final w in check.warnings) NomadNotice(w),
          if (check.problems.isNotEmpty) NomadNotice(check.problems.first, problem: true),
        ],
        if (problem != null) ...[const SizedBox(height: 8), NomadNotice(problem!, problem: true)],
        const SizedBox(height: 6),
        NomadText(DocumentCheck.authenticityNote, spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
        const SizedBox(height: 12),
        NomadButton(
          label: 'Save document',
          expand: true,
          onPressed: () {
            final built = _build();
            if (built == null) return setState(() => problem = 'Choose the person this document belongs to.');
            final result = DocumentValidation.check(built, birthDate: _birthDate);
            if (!result.canSave) return setState(() => problem = result.problems.first);
            Navigator.pop(context, built);
          },
        ),
      ],
    );
  }
}

class SharedWithMeScreen extends StatefulWidget {
  const SharedWithMeScreen({super.key, required this.store, required this.viewerId});
  final TravelersStore store;
  final String viewerId;
  @override
  State<SharedWithMeScreen> createState() => _SharedWithMeScreenState();
}

class _SharedWithMeScreenState extends State<SharedWithMeScreen> {
  Future<List<(DocumentShare, TravelDocument)>>? _data;

  @override
  void initState() {
    super.initState();
    _data = widget.store.sharedWith(widget.viewerId);
  }

  Future<void> _pages(DocumentShare share) async {
    try {
      final pages = await widget.store.sharedPages(widget.viewerId, share.documentId);
      if (pages.isEmpty) {
        if (mounted) _say(context, 'No pages were shared with this document.');
        return;
      }
      final first = await widget.store.readPage(widget.viewerId, pages.first.id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => Dialog(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: InteractiveViewer(child: Image.memory(first, fit: BoxFit.contain)),
              ),
              Text('Page 1 of ${pages.length}'),
              TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close')),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return FutureBuilder<List<(DocumentShare, TravelDocument)>>(
      future: data,
      builder: (context, snap) {
        final rows = snap.data;
        return _page(
          context,
          kicker: 'Shared with me',
          title: 'Documents',
          children: [
            if (snap.hasError) const NomadNotice('Shared documents could not be loaded.', problem: true),
            if (rows == null && !snap.hasError) const NomadSkeleton(lines: 3),
            if (rows != null && rows.isEmpty)
              const NomadEmptyState(
                title: 'Nothing shared',
                message: 'Documents another account shares with you appear here until the sharing ends.',
              ),
            if (rows != null)
              for (final (share, doc) in rows)
                NomadCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(doc.displayName, spec: NomadTypeTokens.titleM),
                      NomadText('Number: ${doc.number}', spec: NomadTypeTokens.bodyM),
                      if (doc.expiresOn != null)
                        NomadText('Expires ${_day(doc.expiresOn!)}', spec: NomadTypeTokens.bodyS),
                      NomadText(
                        'Shared until ${_moment(share.expiresAt)}',
                        spec: NomadTypeTokens.bodyS,
                        color: context.nomadColors.inkSecondary,
                      ),
                      if (share.includeFiles)
                        TextButton(onPressed: () => _pages(share), child: const Text('View pages')),
                    ],
                  ),
                ),
          ],
        );
      },
    );
  }
}

// Companions -----------------------------------------------------------------

class CompanionsScreen extends StatefulWidget {
  const CompanionsScreen({super.key, required this.store, required this.ownerId, required this.accounts});
  final LocalAccounts accounts;
  final TravelersStore store;
  final String ownerId;
  @override
  State<CompanionsScreen> createState() => _CompanionsScreenState();
}

class _CompanionsScreenState extends State<CompanionsScreen> {
  String query = '';
  late Future<List<Companion>> _data = widget.store.companions(widget.ownerId);

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = widget.store.companions(widget.ownerId, query: query);
      });
    }
  }

  Future<void> _edit([Companion? old]) async {
    final c = await showModalBottomSheet<Companion>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CompanionForm(store: widget.store, ownerId: widget.ownerId, initial: old),
    );
    if (c == null) return;
    try {
      await widget.store.saveCompanion(c);
    } catch (e) {
      // A new photo kept for a companion that wasn't saved is removed.
      if (c.photoFile != null && c.photoFile != old?.photoFile) {
        await widget.store.discardPhoto(widget.ownerId, c.photoFile!);
      }
      if (mounted) _say(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Companion>>(
    future: _data,
    builder: (context, snap) {
      final rows = snap.data;
      final c = context.nomadColors;
      return _page(
        context,
        kicker: 'Profile',
        title: 'Companions',
        fab: FloatingActionButton.extended(
          onPressed: () => _edit(),
          icon: const Icon(Icons.person_add_alt),
          label: const Text('Add companion'),
        ),
        children: [
          NomadText(
            'Friends, colleagues or relatives who travel with you: contact, language and accessibility, and their '
            'documents if you want. For the people whose trips you organise yourself (you, your children), use Travelers.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
          const SizedBox(height: 12),
          NomadTextField(
            label: 'Search',
            hint: 'Name, phone or relationship',
            onChanged: (v) {
              query = v;
              _reload();
            },
          ),
          const SizedBox(height: 12),
          if (snap.hasError)
            NomadErrorCard(message: 'Companions could not be loaded.', actionLabel: 'Retry', onAction: _reload),
          if (rows == null && !snap.hasError) const NomadSkeleton(lines: 3),
          if (rows != null && rows.isEmpty)
            NomadEmptyState(
              title: query.isEmpty ? 'No companions yet' : 'No match',
              message: query.isEmpty ? 'Add the people you travel with.' : 'No companion matches this search.',
            ),
          if (rows != null)
            for (final p in rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  child: Text(p.fullName.trim().isEmpty ? '?' : p.fullName.trim().characters.first.toUpperCase()),
                ),
                title: Text(p.fullName),
                subtitle: Text(
                  [
                    p.relationship.label,
                    if (p.medicalProfessional) 'Medical professional',
                    if (p.phone.isNotEmpty) PhoneNumbers.display(p.phone),
                  ].join(' · '),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CompanionScreen(
                      store: widget.store,
                      ownerId: widget.ownerId,
                      companionId: p.id,
                      onEdit: _edit,
                      accounts: widget.accounts,
                    ),
                  ),
                ),
              ),
          const SizedBox(height: 8),
          NomadText(
            'Stored encrypted on this phone. Available offline.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkTertiary,
          ),
        ],
      );
    },
  );
}

class CompanionScreen extends StatefulWidget {
  const CompanionScreen({
    super.key,
    required this.store,
    required this.ownerId,
    required this.companionId,
    required this.onEdit,
    required this.accounts,
  });
  final LocalAccounts accounts;
  final TravelersStore store;
  final String ownerId;
  final String companionId;
  final Future<void> Function(Companion) onEdit;
  @override
  State<CompanionScreen> createState() => _CompanionScreenState();
}

class _CompanionScreenState extends State<CompanionScreen> {
  late Future<(Companion?, List<TripAssignment>, List<OwnedTrip>, Uint8List?, List<TravelDocument>)> _data = _fetch();

  Future<(Companion?, List<TripAssignment>, List<OwnedTrip>, Uint8List?, List<TravelDocument>)> _fetch() async {
    final c = await widget.store.companion(widget.ownerId, widget.companionId);
    Uint8List? photo;
    if (c?.photoFile != null) {
      try {
        photo = await widget.store.readPhoto(widget.ownerId, c!.photoFile!);
      } catch (_) {}
    }
    return (
      c,
      await widget.store.assignments(widget.ownerId, companionId: widget.companionId),
      await widget.store.ownedTrips(widget.ownerId),
      photo,
      await widget.store.documents(widget.ownerId, travelerId: widget.companionId, holder: DocumentHolder.companion),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = _fetch();
      });
    }
  }

  Future<void> _assign(List<OwnedTrip> trips) async {
    if (trips.isEmpty) return;
    var trip = trips.first.id;
    var role = AssignmentRole.companion;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Add to a trip'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<String>(
                value: trip,
                isExpanded: true,
                items: [for (final t in trips) DropdownMenuItem(value: t.id, child: Text(t.title))],
                onChanged: (v) => set(() => trip = v ?? trip),
              ),
              DropdownButton<AssignmentRole>(
                value: role,
                isExpanded: true,
                items: [for (final r in AssignmentRole.values) DropdownMenuItem(value: r, child: Text(r.label))],
                onChanged: (v) => set(() => role = v ?? role),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await widget.store.saveAssignment(
        TripAssignment(
          id: TravelersStore.newId('asg'),
          ownerId: widget.ownerId,
          tripId: trip,
          companionId: widget.companionId,
          role: role,
          createdAt: DateTime.now(),
        ),
      );
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<(Companion?, List<TripAssignment>, List<OwnedTrip>, Uint8List?, List<TravelDocument>)>(
    future: _data,
    builder: (context, snap) {
      final c = context.nomadColors;
      final data = snap.data;
      if (snap.hasError) {
        return _page(
          context,
          kicker: 'Companion',
          title: 'Companion',
          children: [
            NomadErrorCard(message: 'This companion could not be loaded.', actionLabel: 'Retry', onAction: _reload),
          ],
        );
      }
      if (data == null) {
        return _page(context, kicker: 'Companion', title: '…', children: const [NomadSkeleton(lines: 3)]);
      }
      final p = data.$1;
      if (p == null) {
        return _page(
          context,
          kicker: 'Companion',
          title: 'Not found',
          children: const [NomadNotice('This companion was deleted.')],
        );
      }
      final titles = {for (final t in data.$3) t.id: t.title};
      String or(String v) => v.trim().isEmpty ? 'Not added' : v.trim();
      return _page(
        context,
        kicker: p.relationship.label,
        title: p.fullName,
        actions: [NomadAppBarAction(icon: NomadGlyphs.tag, label: 'Edit companion', onPressed: () => widget.onEdit(p))],
        children: [
          if (data.$4 != null)
            Center(
              child: ClipOval(
                child: Image.memory(
                  data.$4!,
                  width: 96,
                  height: 96,
                  fit: BoxFit.cover,
                  semanticLabel: 'Photo of ${p.fullName}',
                ),
              ),
            ),
          NomadSection(
            title: 'Details',
            children: [
              NomadLinkRow(title: 'Phone', value: or(PhoneNumbers.display(p.phone)), missing: p.phone.isEmpty),
              NomadLinkRow(title: 'Relationship', value: p.relationship.label),
              NomadLinkRow(title: 'Medical professional', value: p.medicalProfessional ? 'Yes (as you said)' : 'No'),
              NomadLinkRow(title: 'Preferred language', value: or(p.preferredLanguage)),
              NomadLinkRow(title: 'Travel preferences', value: or(p.travelPreferences)),
              NomadLinkRow(title: 'Accessibility', value: or(p.accessibility)),
            ],
          ),
          NomadSection(
            title: 'Documents',
            children: [
              if (data.$5.isEmpty) NomadText('No documents yet.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
              if (data.$5.where((d) => d.archived).length case final n when n > 0)
                NomadText(
                  '$n archived ${n == 1 ? 'document is' : 'documents are'} in the document wallet, under “Archived”.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
              for (final d in data.$5.where((d) => !d.archived))
                _DocumentTile(
                  document: d,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DocumentScreen(
                        store: widget.store,
                        accounts: widget.accounts,
                        ownerId: widget.ownerId,
                        documentId: d.id,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              NomadButton.secondary(
                label: 'Add document',
                compact: true,
                onPressed: () async {
                  final doc = await showModalBottomSheet<TravelDocument>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => DocumentForm(
                      ownerId: widget.ownerId,
                      travelers: const [],
                      companions: [p],
                      companionId: p.id,
                      mrzScanner: documentMrzScanner,
                    ),
                  );
                  if (doc == null || !context.mounted) return;
                  await _saveDocumentFromForm(context, widget.store, doc);
                },
              ),
              NomadText(
                'Their own papers, kept apart from the main traveler’s. Stored encrypted on this phone.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkTertiary,
              ),
            ],
          ),
          NomadSection(
            title: 'Trips',
            children: [
              if (!widget.store.canAssignTrips)
                NomadText(
                  'Adding companions to trips needs trips that belong to your account. Bookings stores trips for the whole phone today, so NOMAD won’t attach a trip to you. This turns on once Bookings records who owns each trip.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                )
              else ...[
                if (data.$2.isEmpty)
                  NomadText('Not on any trip yet.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
                for (final a in data.$2)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(titles[a.tripId] ?? 'A trip no longer listed'),
                    subtitle: Text(a.role.label),
                    trailing: IconButton(
                      tooltip: 'Remove from trip',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => widget.store.removeAssignment(widget.ownerId, a.id),
                    ),
                  ),
                if (data.$3.isNotEmpty)
                  NomadButton.secondary(label: 'Add to a trip', compact: true, onPressed: () => _assign(data.$3)),
              ],
            ],
          ),
          const SizedBox(height: 16),
          NomadButton(
            label: 'Delete companion',
            variant: NomadButtonVariant.destructive,
            compact: true,
            onPressed: () async {
              if (!await _confirm(
                context,
                'Delete ${p.fullName}?',
                'They are removed from your directory and from any trip.',
                'Delete',
              )) {
                return;
              }
              await widget.store.deleteCompanion(widget.ownerId, p.id);
              if (context.mounted) Navigator.of(context).maybePop();
            },
          ),
        ],
      );
    },
  );
}

class CompanionForm extends StatefulWidget {
  const CompanionForm({super.key, required this.store, required this.ownerId, this.initial});
  final TravelersStore store;
  final String ownerId;
  final Companion? initial;
  @override
  State<CompanionForm> createState() => _CompanionFormState();
}

class _CompanionFormState extends State<CompanionForm> {
  late final p = widget.initial;
  late final name = TextEditingController(text: p?.fullName ?? '');
  late String phone = p?.phone ?? '';
  late final language = TextEditingController(text: p?.preferredLanguage ?? '');
  late final prefs = TextEditingController(text: p?.travelPreferences ?? '');
  late final access = TextEditingController(text: p?.accessibility ?? '');
  late CompanionRelationship relationship = p?.relationship ?? CompanionRelationship.friend;
  late bool medical = p?.medicalProfessional ?? false;
  late String? photo = p?.photoFile;
  String? problem;

  @override
  void dispose() {
    for (final c in [name, language, prefs, access]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _photo() async {
    final bytes = await _Photos.get(context, camera: false);
    if (bytes == null || bytes.isEmpty) return;
    try {
      final file = await widget.store.keepPhoto(widget.ownerId, bytes);
      if (mounted) setState(() => photo = file);
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => _Sheet(
    title: p == null ? 'Add companion' : 'Edit companion',
    children: [
      NomadTextField(label: 'Full name', controller: name),
      const SizedBox(height: 10),
      PhoneNumberField(label: 'Phone number (optional)', initialValue: phone, onChanged: (v) => phone = v),
      const SizedBox(height: 10),
      DropdownButton<CompanionRelationship>(
        value: relationship,
        isExpanded: true,
        items: [for (final r in CompanionRelationship.values) DropdownMenuItem(value: r, child: Text(r.label))],
        onChanged: (v) => setState(() => relationship = v ?? relationship),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: medical,
        onChanged: (v) => setState(() => medical = v),
        title: const Text('Medical professional'),
        subtitle: const Text('Only if they are. NOMAD never decides this for you.'),
      ),
      NomadTextField(label: 'Preferred language (optional)', controller: language),
      const SizedBox(height: 10),
      NomadTextField(label: 'Travel preferences (optional)', controller: prefs, minLines: 1, maxLines: 3),
      const SizedBox(height: 10),
      NomadTextField(label: 'Accessibility requirements (optional)', controller: access, minLines: 1, maxLines: 3),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(child: Text(photo == null ? 'No photo' : 'Photo added (encrypted)')),
          TextButton(onPressed: _photo, child: Text(photo == null ? 'Add photo' : 'Change photo')),
          if (photo != null) TextButton(onPressed: () => setState(() => photo = null), child: const Text('Remove')),
        ],
      ),
      if (problem != null) ...[NomadNotice(problem!, problem: true), const SizedBox(height: 8)],
      const SizedBox(height: 8),
      NomadButton(
        label: 'Save companion',
        expand: true,
        onPressed: () {
          if (name.text.trim().isEmpty) return setState(() => problem = 'Enter the full name.');
          final ph = phone;
          if (ph.isNotEmpty && !PhoneNumbers.isValid(ph)) {
            return setState(() => problem = 'Check the phone number: it isn’t valid for the chosen country.');
          }
          final now = DateTime.now();
          Navigator.pop(
            context,
            Companion(
              id: p?.id ?? TravelersStore.newId('cmp'),
              ownerId: widget.ownerId,
              fullName: name.text,
              phone: ph,
              relationship: relationship,
              medicalProfessional: medical,
              preferredLanguage: language.text,
              travelPreferences: prefs.text,
              accessibility: access.text,
              photoFile: photo,
              createdAt: p?.createdAt ?? now,
              updatedAt: now,
            ),
          );
        },
      ),
    ],
  );
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          NomadText(title, spec: NomadTypeTokens.displayS),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    ),
  );
}

/// Reads MRZ text from a photo with on-device OCR, when this build has it
/// (set by the app). Null: the "Scan MRZ" button is hidden and the MRZ can be
/// typed instead.
Future<String?> Function(BuildContext context)? documentMrzScanner;

/// Scans up to [maxPages] document pages as JPEG bytes (edge detection, crop,
/// clean-up), when this build has a scanner (set by the app). Null when
/// cancelled. Null hook: the "Scan pages" button is hidden.
Future<List<Uint8List>?> Function(BuildContext context, {required int maxPages})? documentPageScanner;

/// Text fields for a dialog. The controllers live exactly as long as the
/// dialog's widgets (disposing them right after `showDialog` returns crashes:
/// the dialog is still animating out). What was typed is copied into [values].
class _DialogFields extends StatefulWidget {
  const _DialogFields({required this.values, required this.builder});
  final List<String> values;
  final Widget Function(BuildContext context, List<TextEditingController> fields) builder;
  @override
  State<_DialogFields> createState() => _DialogFieldsState();
}

class _DialogFieldsState extends State<_DialogFields> {
  late final List<TextEditingController> fields = [
    for (var i = 0; i < widget.values.length; i++)
      TextEditingController(text: widget.values[i])..addListener(() => widget.values[i] = fields[i].text),
  ];

  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, fields);
}

/// The file picker copies the chosen file into the app cache in the clear.
/// Once its bytes are read (and sealed), that copy has to go.
Future<void> _clearPickerCopies() async {
  try {
    await FilePicker.clearTemporaryFiles();
  } catch (_) {}
}
