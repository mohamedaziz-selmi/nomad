import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

import 'care_store.dart';

/// A medical appointment: a doctor, a dentist, a vaccination, a check-up.
/// Kept in Care (and nowhere else in NOMAD), encrypted with the medical card.
@immutable
class Appointment {
  const Appointment({
    required this.id,
    required this.userId,
    required this.title,
    required this.at,
    required this.createdAt,
    this.doctor,
    this.place,
    this.notes,
    this.remind = true,
  });

  final String id;
  final String userId;

  /// "Dentist", "Blood test", "Yellow fever vaccine".
  final String title;
  final DateTime at;

  /// Who with: "Dr Ben Salah".
  final String? doctor;

  /// Where: "Clinique El Manar, 2nd floor".
  final String? place;

  /// What to bring or ask: "Fasting. Bring the last results."
  final String? notes;

  /// A notification the day before and an hour before.
  final bool remind;
  final DateTime createdAt;

  bool isPast(DateTime now) => at.isBefore(now);
}

String _two(int n) => n.toString().padLeft(2, '0');
String _hm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Today 14:30", "Tomorrow 09:00", "Thu 12 Nov 09:00" (with the year when it isn't this one).
String appointmentWhen(DateTime at, DateTime now) {
  final days = DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (days == 0) return 'Today ${_hm(at)}';
  if (days == 1) return 'Tomorrow ${_hm(at)}';
  if (days == -1) return 'Yesterday ${_hm(at)}';
  final date = '${_days[at.weekday - 1]} ${at.day} ${_months[at.month - 1]}';
  return '$date${at.year == now.year ? '' : ' ${at.year}'} ${_hm(at)}';
}

/// The notifications for [appointments]: the day before and an hour before,
/// whichever are still to come.
List<DatedReminder> appointmentReminders(List<Appointment> appointments, DateTime now) => [
  for (final a in appointments)
    if (a.remind && a.at.isAfter(now))
      for (final (tag, before, title) in [
        ('day', const Duration(days: 1), '${a.title} tomorrow at ${_hm(a.at)}'),
        ('hour', const Duration(hours: 1), '${a.title} in 1 hour'),
      ])
        if (a.at.subtract(before).isAfter(now))
          DatedReminder(
            id: '${a.id}@$tag',
            title: title,
            body: ['Medical appointment · ${_hm(a.at)}', ?a.doctor, ?a.place].join(' · '),
            at: a.at.subtract(before),
          ),
];

/// Keeps the phone's notifications in step with the signed-in person's
/// appointments: planned again after every change, cleared on sign-out.
class AppointmentKeeper {
  AppointmentKeeper({required this.store, required this.session, required this.reminders, this.clock = DateTime.now}) {
    store.addListener(_changed);
    session.addListener(_changed);
    _changed();
  }

  final CareStore store;
  final ValueListenable<NomadSession?> session;
  final DatedReminders reminders;
  final DateTime Function() clock;

  static String group(String userId) => 'care.appointments.$userId';

  String? _user;
  String? _planned;

  void _changed() => unawaited(_plan());

  Future<void> _plan() async {
    final userId = session.value?.userId;
    try {
      if (_user != null && _user != userId) {
        await reminders.plan(group(_user!), const []);
        _planned = null;
      }
      _user = userId;
      if (userId == null) return;
      final planned = appointmentReminders(store.appointmentsFor(userId), clock());
      final signature = [for (final r in planned) '${r.id}/${r.at.millisecondsSinceEpoch}/${r.title}/${r.body}']
          .join('|');
      if (signature == _planned) return;
      _planned = signature;
      await reminders.plan(group(userId), planned);
      if (planned.isNotEmpty && !await reminders.allowed()) await reminders.ask();
    } catch (e) {
      debugPrint('NOMAD care: appointment reminders not planned ($e)');
    }
  }
}
