import 'dart:async';

import 'package:flutter/services.dart';

/// The app's vibration language: each kind of moment has its own feel, so
/// the hand learns what happened without looking (`nomad/haptics`,
/// `Haptics.kt`). Gentle by default, and it follows the phone's own "touch
/// feedback" setting. Off the phone (tests, desktop) it falls back to
/// Flutter's haptics.
///
/// | Moment                         | Feel                         |
/// |--------------------------------|------------------------------|
/// | [done]: a dose logged, saved   | soft double tap              |
/// | [carry]: into the Kit          | one low thud                 |
/// | [ticked]: a checklist line     | one crisp tick               |
/// | [allDone]: the whole checklist | three rising ticks           |
/// | [added]: from a prescription   | two rising taps              |
/// | [turn]: the card turned over   | a light click                |
/// | [sos]: the SOS screen opens    | two strong pulses            |
/// | [breathe]: breathing with Iroh | swells in, still, fades out  |
abstract final class NomadHaptics {
  static const _channel = MethodChannel('nomad/haptics');

  static Future<void> _play(String name, Future<void> Function() fallback) async {
    try {
      await _channel.invokeMethod<void>('play', {'name': name});
    } on MissingPluginException {
      await fallback();
    } on PlatformException {
      await fallback();
    }
  }

  static void done() => unawaited(_play('done', HapticFeedback.lightImpact));
  static void carry() => unawaited(_play('carry', HapticFeedback.mediumImpact));
  static void ticked() => unawaited(_play('ticked', HapticFeedback.selectionClick));
  static void allDone() => unawaited(_play('allDone', HapticFeedback.mediumImpact));
  static void added() => unawaited(_play('added', HapticFeedback.lightImpact));
  static void turn() => unawaited(_play('turn', HapticFeedback.selectionClick));
  static void sos() => unawaited(_play('sos', HapticFeedback.heavyImpact));

  /// A breath you can feel with your eyes closed: a vibration that swells for
  /// [inhale] (`in: true`) or fades for an exhale, over [length].
  static void breathe({required bool inhale, required Duration length}) => unawaited(() async {
    try {
      await _channel.invokeMethod<void>('breathe', {'in': inhale, 'ms': length.inMilliseconds});
    } on MissingPluginException {
      // No swell without the phone's vibrator; a tick marks the turn instead.
      await HapticFeedback.selectionClick();
    } on PlatformException {
      await HapticFeedback.selectionClick();
    }
  }());

  /// Stops a breath mid-way (leaving the page).
  static void stop() => unawaited(() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Nothing playing.
    } on PlatformException {
      // Nothing playing.
    }
  }());
}
