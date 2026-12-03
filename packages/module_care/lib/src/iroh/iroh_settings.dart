import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:nomad_core/nomad_core.dart';

import '../data/card_translation.dart';
import 'iroh_brain.dart';
import 'prescription_reader.dart';

/// Iroh's settings, on this phone: which free provider, voice, "Hey Iroh",
/// his thoughts and music, and each person's consent to the online brain.
///
/// API keys never live in the code and are never typed into the app: they're
/// built in (`--dart-define-from-file=iroh_keys.json`, see README).
class IrohSettings extends ChangeNotifier {
  IrohSettings(this._kv, {this.client, Map<IrohProvider, String>? keys}) : _keys = keys ?? _buildKeys {
    // Keys and models once typed into older builds: gone from the database.
    for (final p in IrohProvider.values) {
      for (final k in ['iroh.key.${p.name}', 'iroh.model.${p.name}']) {
        if (_kv.read(k) != null) persist(_kv.write(k, null));
      }
    }
  }

  final KeyValueStore _kv;

  /// For tests (a fake server).
  final http.Client? client;

  static const _buildKeys = {
    IrohProvider.gemini: String.fromEnvironment('IROH_GEMINI_KEY'),
    IrohProvider.groq: String.fromEnvironment('IROH_GROQ_KEY'),
  };

  /// Tests pass their own.
  final Map<IrohProvider, String> _keys;

  /// The providers this app was built with a key for.
  List<IrohProvider> get providers => [
    for (final p in IrohProvider.values)
      if ((_keys[p] ?? '').isNotEmpty) p,
  ];

  /// The one chosen, if the app has its key; else the one it has.
  IrohProvider get provider {
    final chosen = IrohProvider.parse(_kv.read('iroh.provider'));
    final have = providers;
    return have.contains(chosen) || have.isEmpty ? chosen : have.first;
  }

  set provider(IrohProvider p) => _set('iroh.provider', p.name);

  bool get hasKey => providers.isNotEmpty;

  /// Iroh reads his replies aloud.
  bool get voice => _kv.read('iroh.voice') != 'off';
  set voice(bool on) => _set('iroh.voice', on ? null : 'off');

  /// He opens with a thought fitted to what the person is doing.
  bool get thoughts => _kv.read('iroh.thoughts') != 'off';
  set thoughts(bool on) => _set('iroh.thoughts', on ? null : 'off');

  /// The last sayings he gave (indexes into [IrohWisdom.sayings]), so he
  /// doesn't repeat himself from one opening to the next.
  List<int> get recentSayings => [for (final s in (_kv.read('iroh.wisdom.recent') ?? '').split(',')) ?int.tryParse(s)];
  set recentSayings(List<int> recent) => persist(_kv.write('iroh.wisdom.recent', recent.join(',')));

  /// Quiet music in his tea room (when the app has it).
  /// The fingerprint (or the phone's PIN) before medical details show, in
  /// Care and to Iroh. On by default; never on the SOS screen.
  bool get medicalLock => _kv.read('care.medicalLock') != 'off';
  set medicalLock(bool on) => _set('care.medicalLock', on ? null : 'off');

  /// Keep conversations on this phone, so he remembers them (on by default).
  bool get remember => _kv.read('iroh.remember') != 'off';
  set remember(bool on) => _set('iroh.remember', on ? null : 'off');

  bool get music => _kv.read('iroh.music') != 'off';
  set music(bool on) => _set('iroh.music', on ? null : 'off');

  /// "Hey Iroh" while the app is open. Off until the person turns it on.
  late final ValueNotifier<bool> wake = ValueNotifier(_kv.read('iroh.wake') == 'on')
    ..addListener(() => _set('iroh.wake', wake.value ? 'on' : null));

  /// Whether this person agreed to send their messages (and what Iroh looks
  /// up for them) to the online provider. Null: not asked yet.
  bool? consent(String userId) => switch (_kv.read('iroh.consent.$userId')) {
    'yes' => true,
    'no' => false,
    _ => null,
  };
  void setConsent(String userId, bool yes) => _set('iroh.consent.$userId', yes ? 'yes' : 'no');

  /// Asks again: the "Use Iroh online?" card comes back.
  void clearConsent(String userId) => _set('iroh.consent.$userId', null);

  /// The person's own switch (the mode button in his header): his offline
  /// mind answers even with internet, a key and consent. Nothing leaves the phone.
  bool get offlineOnly => _kv.read('iroh.offlineOnly') == 'on';
  set offlineOnly(bool on) => _set('iroh.offlineOnly', on ? 'on' : null);

  /// What's on this person's lock screen ([lockScreenSignature]); null: nothing.
  String? lockScreenFor(String userId) => _kv.read('care.lockscreen@$userId');

  /// The time zone medicine reminders were first set in: "home", for keeping
  /// them on home time abroad.
  String? get homeZone => _kv.read('care.reminders.homeZone');
  set homeZone(String? zone) => _set('care.reminders.homeZone', zone);
  void setLockScreen(String userId, String? signature) => _set('care.lockscreen@$userId', signature);

  /// Moments Iroh already brought up (a trip, a country, coming home).
  bool seen(String moment) => _kv.read('iroh.moment.$moment') != null;
  void markSeen(String moment) => _set('iroh.moment.$moment', '1');

  /// The online brain, when there's a key and this person agreed.
  IrohBrain? onlineFor(String userId) {
    if (offlineOnly || !hasKey || consent(userId) != true) return null;
    final p = provider;
    return OnlineBrain(provider: p, apiKey: _keys[p]!, client: client);
  }

  /// The prescription reader, on the same terms as [onlineFor].
  PrescriptionReader? readerFor(String userId) {
    if (!hasKey || consent(userId) != true) return null;
    final p = provider;
    return PrescriptionReader(provider: p, apiKey: _keys[p]!, client: client);
  }

  /// Translates the medical card, on the same terms as [onlineFor].
  CardTranslator? translatorFor(String userId) {
    if (!hasKey || consent(userId) != true) return null;
    final p = provider;
    return CardTranslator(provider: p, apiKey: _keys[p]!, client: client);
  }

  void _set(String key, String? value) {
    persist(_kv.write(key, value));
    notifyListeners();
  }

  @override
  void dispose() {
    wake.dispose();
    super.dispose();
  }
}
