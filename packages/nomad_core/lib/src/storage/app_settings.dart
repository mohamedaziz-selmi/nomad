import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/widgets.dart';

import 'nomad_database.dart';

/// App-wide preferences, stored on the phone. Read synchronously.
class AppSettings extends ChangeNotifier {
  AppSettings(this._kv);

  final KeyValueStore _kv;

  static const _theme = 'core.settings.theme';
  static const _motion = 'core.settings.reduceMotion';
  static const _locale = 'core.settings.locale';
  static const _onboarded = 'core.settings.onboarded';
  static const _sosAutomatic = 'core.settings.sosAutomatic';
  static const _sosMessage = 'core.settings.sosMessage';

  /// SOS calls and texts the emergency contact by itself, after a 5-second
  /// countdown that can be cancelled. Emergency numbers always wait for a tap.
  bool get sosAutomatic => _kv.read(_sosAutomatic) == 'true';
  set sosAutomatic(bool v) => _set(_sosAutomatic, v ? 'true' : null);

  /// The SOS text; {name}, {location} and {time} are filled in when it's sent.
  static const defaultSosMessage = 'I need help. This is {name}. {location} Sent at {time} from NOMAD.';
  String get sosMessage => _kv.read(_sosMessage) ?? defaultSosMessage;
  set sosMessage(String v) => _set(_sosMessage, v.trim().isEmpty || v.trim() == defaultSosMessage ? null : v.trim());

  /// Follows the system unless the user picked one. Switching is instant.
  ThemeMode get themeMode => ThemeMode.values.where((m) => m.name == _kv.read(_theme)).firstOrNull ?? ThemeMode.system;
  set themeMode(ThemeMode v) => _set(_theme, v == ThemeMode.system ? null : v.name);

  /// In-app reduced motion, OR-ed with the OS setting (handoff §4).
  bool get reduceMotion => _kv.read(_motion) == 'true';
  set reduceMotion(bool v) => _set(_motion, v ? 'true' : null);

  /// Null follows the system language.
  Locale? get locale => switch (_kv.read(_locale)) {
    null => null,
    final code => Locale(code),
  };
  set locale(Locale? v) => _set(_locale, v?.languageCode);

  /// The welcome pages have been seen; next time go straight to sign-in.
  bool get onboarded => _kv.read(_onboarded) == 'true';
  set onboarded(bool v) => _set(_onboarded, v ? 'true' : null);

  void _set(String key, String? value) {
    if (_kv.read(key) == value) return;
    persist(_kv.write(key, value));
    notifyListeners();
  }
}
