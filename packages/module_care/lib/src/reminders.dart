import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:nomad_core/nomad_core.dart';

import 'data/care_models.dart';
import 'data/care_store.dart';
import 'iroh/iroh_settings.dart';

/// The phone's notifications at a medicine's times (`nomad/reminders`,
/// `MedicineReminders.kt`). Android keeps the plan, so reminders ring with the
/// app closed and after a restart.
abstract interface class Reminders {
  /// May the app show notifications.
  Future<bool> allowed();

  /// Asks Android (once; the answer comes back).
  Future<bool> ask();

  /// Replaces every reminder with these medicines' times.
  Future<void> plan(List<Medication> medicines);

  /// "Taken" tapped on a notification since the last call.
  Future<List<({String id, DateTime at})>> taken();

  /// The phone's time zone now ("Europe/Lisbon").
  Future<String?> zone();
}

class DeviceReminders implements Reminders {
  const DeviceReminders();

  static const _channel = MethodChannel('nomad/reminders');

  static int? _day(DateTime? d) => d == null ? null : d.year * 10000 + d.month * 100 + d.day;

  @override
  Future<bool> allowed() async {
    try {
      return await _channel.invokeMethod<bool>('allowed') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> ask() async {
    try {
      return await _channel.invokeMethod<bool>('ask') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> plan(List<Medication> medicines) async {
    final plan = [
      for (final m in medicines)
        {
          'id': m.id,
          'name': m.name,
          'dose': m.dose,
          'times': m.times,
          'start': _day(m.startDate),
          'end': _day(m.endDate),
          'zone': m.homeZone,
        },
    ];
    try {
      await _channel.invokeMethod<void>('plan', {'plan': jsonEncode(plan)});
    } on MissingPluginException {
      // Not on Android (tests, desktop): nothing rings.
    }
  }

  @override
  Future<List<({String id, DateTime at})>> taken() async {
    try {
      final list = await _channel.invokeListMethod<Map<Object?, Object?>>('taken') ?? const [];
      return [
        for (final t in list) (id: '${t['id']}', at: DateTime.fromMillisecondsSinceEpoch((t['at']! as num).toInt())),
      ];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<String?> zone() async {
    try {
      return await _channel.invokeMethod<String>('zone');
    } on MissingPluginException {
      return null;
    }
  }
}

/// Medicines that ring: asked for, with times, and not only when needed.
bool reminds(Medication m) => m.remind && !m.asNeeded && m.times.isNotEmpty;

/// Keeps Android's reminders the same as the signed-in person's card, and
/// writes down the doses they marked "Taken" from a notification (in the same
/// log as telling Iroh "I've taken it"). Signed out: nothing rings.
class ReminderKeeper {
  ReminderKeeper({required this.store, required this.session, required this.settings, required this.reminders}) {
    store.addListener(_changed);
    session.addListener(_changed);
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_collect()));
    _changed();
    unawaited(_collect());
  }

  final CareStore store;
  final ValueListenable<NomadSession?> session;
  final IrohSettings settings;
  final Reminders reminders;
  late final AppLifecycleListener _lifecycle;
  String? _planned;

  List<Medication> get _ringing {
    final s = session.value;
    if (s == null) return const [];
    return [
      for (final m in store.recordFor(s.userId).medications)
        if (reminds(m)) m,
    ];
  }

  void _changed() {
    final meds = _ringing;
    final signature = [
      for (final m in meds) '${m.id}/${m.name}/${m.dose}/${m.times}/${m.startDate}/${m.endDate}/${m.homeZone}',
    ].join('|');
    if (signature == _planned) return;
    _planned = signature;
    unawaited(reminders.plan(meds));
    if (meds.isNotEmpty && settings.homeZone == null) {
      unawaited(reminders.zone().then((z) => settings.homeZone ??= z));
    }
  }

  Future<void> _collect() async {
    for (final t in await reminders.taken()) {
      if (store.medicationById(t.id) case final m?) await store.logDose(m, at: t.at);
    }
  }

  void dispose() {
    store.removeListener(_changed);
    session.removeListener(_changed);
    _lifecycle.dispose();
  }
}
