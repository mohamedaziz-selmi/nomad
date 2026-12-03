import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A one-off local notification at a date and time.
@immutable
class DatedReminder {
  const DatedReminder({required this.id, required this.title, required this.body, required this.at});

  /// Unique within its group (e.g. "doc_123@6m").
  final String id;
  final String title;
  final String body;
  final DateTime at;

  Map<String, Object> toJson() => {'id': id, 'title': title, 'body': body, 'at': at.millisecondsSinceEpoch};
}

/// One-off local notifications, kept by the phone (they ring with the app
/// closed and survive a restart). Contract addition.
///
/// Reminders live in named groups; [plan] replaces a whole group, so changed
/// dates cancel the old notifications and nothing is scheduled twice.
abstract interface class DatedReminders {
  Future<bool> allowed();

  /// Asks Android for notification permission (13+); the answer comes back.
  Future<bool> ask();
  Future<void> plan(String group, List<DatedReminder> reminders);

  /// Reminders still to come in [group].
  Future<int> pending(String group);
}

/// Android's alarms and notifications through Care's reminder service
/// (`nomad/reminders`, `MedicineReminders.kt`): one notification system.
class DeviceDatedReminders implements DatedReminders {
  const DeviceDatedReminders();

  static const _channel = MethodChannel('nomad/reminders');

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
  Future<void> plan(String group, List<DatedReminder> reminders) async {
    try {
      await _channel.invokeMethod<void>('planDated', {
        'group': group,
        'plan': jsonEncode([for (final r in reminders) r.toJson()]),
      });
    } on MissingPluginException {
      // Not on Android: nothing rings.
    }
  }

  @override
  Future<int> pending(String group) async {
    try {
      return await _channel.invokeMethod<int>('pendingDated', {'group': group}) ?? 0;
    } on MissingPluginException {
      return 0;
    }
  }
}
