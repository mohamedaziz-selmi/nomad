import 'package:flutter/material.dart';
import 'package:flutter/material.dart' as m;
import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'models.dart';
import 'repository.dart';

// The shared app bar uses NomadGlyph rather than Material IconData.
abstract final class Icons {
  static const NomadGlyph add = NomadGlyphs.tag;
  static const IconData chevron_left = m.Icons.chevron_left;
  static const IconData chevron_right = m.Icons.chevron_right;
  static const IconData delete_outline = m.Icons.delete_outline;
}

class EventsDashboard extends StatefulWidget {
  const EventsDashboard({super.key, required this.repository, required this.session});
  final EventsRepository repository;
  final ValueListenable<NomadSession?> session;
  @override
  State<EventsDashboard> createState() => _EventsDashboardState();
}

class _EventsDashboardState extends State<EventsDashboard> {
  List<NomadEvent> events = const [];
  DateTime day = DateTime.now();
  Object? error;
  String get uid => widget.session.value?.userId ?? 'offline';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await widget.repository.init();
      final e = await widget.repository.list(uid);
      if (mounted) {
        setState(() {
          events = e;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final today = events
        .where((e) => e.startsAt.year == day.year && e.startsAt.month == day.month && e.startsAt.day == day.day)
        .toList();
    return Material(
      color: c.surfaceGround,
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          slivers: [
            NomadSliverAppBar(
              kicker: 'EVENTS & ACTIVITIES',
              title: 'Plan your day',
              actions: [NomadAppBarAction(icon: Icons.add, label: 'Add event', onPressed: _add)],
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                NomadLayout.of(context).screenMargin,
                16,
                NomadLayout.of(context).screenMargin,
                100,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (error != null)
                    NomadErrorCard(message: 'Events could not be loaded.', actionLabel: 'Retry', onAction: _load),
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => setState(() => day = day.subtract(const Duration(days: 1))),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(child: Center(child: Text('${day.day}/${day.month}/${day.year}'))),
                      IconButton(
                        onPressed: () => setState(() => day = day.add(const Duration(days: 1))),
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                  NomadText('Schedule', spec: NomadTypeTokens.titleM),
                  if (today.isEmpty)
                    const NomadEmptyState(title: 'Nothing planned', message: 'Add an activity or personal event.'),
                  for (final e in today)
                    ListTile(
                      title: Text(e.title),
                      subtitle: Text(
                        '${e.startsAt.hour.toString().padLeft(2, '0')}:${e.startsAt.minute.toString().padLeft(2, '0')}–${e.endsAt.hour.toString().padLeft(2, '0')}:${e.endsAt.minute.toString().padLeft(2, '0')} · ${e.type.name}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await widget.repository.delete(e.id, uid);
                          _load();
                        },
                      ),
                    ),
                  const SizedBox(height: 18),
                  NomadText('Explore', spec: NomadTypeTokens.titleM),
                  const SizedBox(height: 6),
                  const Text(
                    'No external activity provider is configured. Create custom events without fabricated listings.',
                  ),
                  const SizedBox(height: 12),
                  NomadButton(label: 'Add custom event', onPressed: _add),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _add() async {
    final title = TextEditingController();
    final start = DateTime(day.year, day.month, day.day, 9);
    final end = start.add(const Duration(hours: 1));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Add event'),
        content: TextField(
          controller: title,
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await widget.repository.save(
          NomadEvent(
            id: 'event-${DateTime.now().microsecondsSinceEpoch}',
            userId: uid,
            title: title.text,
            type: NomadEventType.touristActivity,
            startsAt: start,
            endsAt: end,
          ),
        );
        await _load();
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
    title.dispose();
  }
}
