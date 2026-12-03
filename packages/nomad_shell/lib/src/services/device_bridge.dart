import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Country codes the phone reports, without any network request.
@immutable
class PhoneCountry {
  const PhoneCountry({this.network, this.sim});

  /// ISO 3166-1 alpha-2 of the mobile network the phone is registered on
  /// (where you are). Null when there's no network.
  final String? network;

  /// ISO country of the SIM card (where the SIM is from — not where you are).
  final String? sim;

  static const unknown = PhoneCountry();
}

/// The few device actions the shell needs. Everything here works offline and
/// hands control to the system app: the user always completes the call or sends
/// the message themselves.
abstract interface class DeviceBridge {
  Future<PhoneCountry> phoneCountry();

  /// Opens the dialer with [number] pre-filled (`ACTION_DIAL`), or empty when null.
  /// Android's dialer can place emergency calls without a SIM. Never calls directly.
  Future<bool> openDialer(String? number);

  /// Opens the messaging app with a draft. The user sends it.
  Future<bool> openMessageDraft(String number, String body);

  /// Keeps the screen awake (responder card).
  Future<void> keepScreenOn(bool on);

  /// Pins the app to the current screen (Android's app pinning) so a stranger
  /// holding the phone can't leave it; false when the phone refused.
  Future<bool> pinScreen(bool on);

  /// Opens the maps app on a search around the phone (`geo:0,0?q=…`): the
  /// nearest hospital or pharmacy. The maps app reads the location itself.
  Future<bool> openMap(String query);

  /// SOS may call and text the emergency contact by itself (both permissions).
  Future<bool> sosAllowed();

  /// Asks Android for both permissions; true when granted.
  Future<bool> askSos();

  /// Sends a text directly; answers when the network took it, or why not.
  Future<({bool ok, String? reason})> sendText(String number, String body);

  /// Calls directly (never an emergency number: those go through the dialer).
  Future<bool> callNow(String number);
}

/// Android implementation, backed by MainActivity.kt (`nomad/device` channel).
/// On platforms without the channel it degrades to "unknown" / false.
class MethodChannelDeviceBridge implements DeviceBridge {
  const MethodChannelDeviceBridge();

  static const MethodChannel _channel = MethodChannel('nomad/device');

  @override
  Future<PhoneCountry> phoneCountry() async {
    try {
      final r = await _channel.invokeMapMethod<String, String>('countries');
      String? clean(String? v) => (v == null || v.trim().isEmpty) ? null : v.trim().toUpperCase();
      // QA / demo: `--dart-define=NOMAD_COUNTRY=PT` puts the phone's network in
      // Portugal (the SIM stays where it is), to show arriving abroad at home.
      const network = String.fromEnvironment('NOMAD_COUNTRY');
      return PhoneCountry(
        network: network.isEmpty ? clean(r?['network']) : network.toUpperCase(),
        sim: clean(r?['sim']),
      );
    } on MissingPluginException {
      return PhoneCountry.unknown;
    } on PlatformException {
      return PhoneCountry.unknown;
    }
  }

  @override
  Future<bool> openDialer(String? number) => _bool('dial', {'number': number});

  @override
  Future<bool> openMessageDraft(String number, String body) => _bool('sms', {'number': number, 'body': body});

  @override
  Future<void> keepScreenOn(bool on) => _bool('keepScreenOn', {'on': on});

  @override
  Future<bool> pinScreen(bool on) => _bool('pin', {'on': on});

  @override
  Future<bool> openMap(String query) => _bool('maps', {'query': query});

  @override
  Future<bool> sosAllowed() => _bool('sosAllowed', const {});

  @override
  Future<bool> askSos() => _bool('sosAsk', const {});

  @override
  Future<({bool ok, String? reason})> sendText(String number, String body) async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('sosText', {'number': number, 'body': body});
      return (ok: r?['ok'] == true, reason: r?['reason'] as String?);
    } on MissingPluginException {
      return (ok: false, reason: 'not on this device');
    } on PlatformException catch (e) {
      return (ok: false, reason: e.message);
    }
  }

  @override
  Future<bool> callNow(String number) => _bool('sosCall', {'number': number});

  Future<bool> _bool(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
