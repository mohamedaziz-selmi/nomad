part of 'travelers_screens.dart';

/// Encrypted backup of this account's travelers, companions and documents,
/// and restoring one (on this phone or a new one).
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, required this.store, required this.ownerId});
  final TravelersStore store;
  final String ownerId;
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool busy = false;
  String? status;

  ProfileBackup get _backup => ProfileBackup(widget.store, widget.store.rawDatabase);

  Future<String?> _password({required bool confirm}) async {
    String? problem;
    final result = await showDialog<String>(
      context: context,
      builder: (d) => _DialogFields(
        values: ['', ''],
        builder: (_, fields) {
          final first = fields[0], second = fields[1];
          return StatefulBuilder(
            builder: (d, set) => AlertDialog(
              title: Text(confirm ? 'Choose a backup password' : 'Backup password'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: first,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Password'),
                  ),
                  if (confirm)
                    TextField(
                      controller: second,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Repeat it'),
                    ),
                  if (confirm)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'At least ${ProfileBackup.minPasswordLength} characters. NOMAD can’t recover it: without it the backup can’t be opened.',
                      ),
                    ),
                  if (problem != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(problem!, style: TextStyle(color: context.nomadColors.signalSos)),
                    ),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
                FilledButton(
                  onPressed: () {
                    if (confirm && first.text.length < ProfileBackup.minPasswordLength) {
                      return set(() => problem = 'Use at least ${ProfileBackup.minPasswordLength} characters.');
                    }
                    if (confirm && first.text != second.text) return set(() => problem = 'The two passwords differ.');
                    Navigator.pop(d, first.text);
                  },
                  child: const Text('Continue'),
                ),
              ],
            ),
          );
        },
      ),
    );
    return result;
  }

  Future<void> _export() async {
    final password = await _password(confirm: true);
    if (password == null || !mounted) return;
    setState(() {
      busy = true;
      status = 'Encrypting…';
    });
    try {
      final file = await _backup.export(widget.ownerId, password);
      final now = DateTime.now();
      final name =
          'nomad-backup-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}.nomadbackup';
      final where = await const MethodChannel('nomad/files').invokeMethod<String>('saveToDownloads', {
        'name': name,
        'mime': 'application/octet-stream',
        'bytes': file,
        'open': false,
      });
      setState(
        () => status = where == null
            ? 'The backup couldn’t be saved.'
            : 'Saved to $where (${(file.length / 1024).ceil()} KB). Keep it somewhere safe.',
      );
    } on BackupException catch (e) {
      setState(() => status = e.message);
    } on MissingPluginException {
      setState(() => status = 'Saving files isn’t available on this device.');
    } catch (_) {
      setState(() => status = 'The backup couldn’t be made.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _restore() async {
    setState(() => status = null);
    final PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(type: FileType.any);
    } on MissingPluginException {
      setState(() => status = 'Choosing files isn’t available on this device.');
      return;
    }
    if (picked == null || !mounted) return;
    final Uint8List bytes;
    try {
      bytes = await picked.xFile.readAsBytes();
    } finally {
      await _clearPickerCopies();
    }
    if (!mounted) return;
    final password = await _password(confirm: false);
    if (password == null || !mounted) return;
    setState(() {
      busy = true;
      status = 'Checking the backup…';
    });
    try {
      final payload = await ProfileBackup.open(bytes, password);
      final s = ProfileBackup.summarize(payload);
      if (!mounted) return;
      setState(() => busy = false);
      final ok = await _confirm(
        context,
        'Restore this backup?',
        'Made on ${_moment(s.createdAt)}: ${s.travelers} travelers, ${s.companions} companions, ${s.documents} documents (${s.pages} pages), '
            '${s.checklistItems} checklist items, ${s.requirements} requirements. Records already on this phone are kept as they are; nothing is overwritten.',
        'Restore',
      );
      if (!ok || !mounted) return setState(() => status = null);
      setState(() {
        busy = true;
        status = 'Restoring…';
      });
      final r = await _backup.restore(widget.ownerId, payload);
      setState(
        () => status =
            'Restored ${r.travelers} travelers, ${r.companions} companions, ${r.documents} documents and ${r.pages} pages.'
            '${r.skippedDuplicates > 0 ? ' ${r.skippedDuplicates} were already here and were left as they are.' : ''}',
      );
    } on BackupException catch (e) {
      setState(() => status = e.message);
    } catch (_) {
      setState(() => status = 'The backup couldn’t be restored.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _page(
    context,
    kicker: 'Profile',
    title: 'Backup & restore',
    children: [
      const NomadNotice(
        'NOMAD keeps no cloud copy. A backup is one encrypted file with your travelers, companions, documents and their pages, trip links, checklists and requirements. Only its password opens it.',
      ),
      const SizedBox(height: 16),
      if (busy) const LinearProgressIndicator(),
      if (status != null) ...[const SizedBox(height: 8), NomadText(status!, spec: NomadTypeTokens.bodyM)],
      const SizedBox(height: 16),
      NomadButton(label: 'Make a backup', onPressed: busy ? null : _export),
      const SizedBox(height: 10),
      NomadButton.secondary(label: 'Restore from a backup', onPressed: busy ? null : _restore),
    ],
  );
}
