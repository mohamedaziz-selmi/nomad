import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../contracts/carry.dart';
import 'nomad_database.dart';

/// The Kit's contents: only [CarryRef]s and when they were added (handoff
/// §9.1 — modules own the data). Shared table owned by nomad_core.
///
/// Each person on the phone has their own Kit: [switchOwner] follows the
/// session. Without accounts (no owner) there's one Kit for the device.
class CarryStore extends ChangeNotifier {
  CarryStore(this._kv) {
    _load();
  }

  static const _key = 'core.kit.refs';
  final KeyValueStore _kv;
  final Map<CarryRef, DateTime> _added = {};
  String? _owner;
  bool _signedOut = false;

  /// Storage key for [userId]'s Kit.
  static String keyFor(String userId) => '$_key@$userId';

  String get _ownKey => _owner == null ? _key : keyFor(_owner!);

  /// Shows [userId]'s Kit (null: signed out, an empty Kit nothing is saved to).
  /// The device Kit from before accounts goes to the first person who signs in.
  void switchOwner(String? userId) {
    if (userId == _owner && _signedOut == (userId == null)) return;
    _owner = userId;
    _signedOut = userId == null;
    final legacy = _kv.read(_key);
    if (userId != null && legacy != null && _kv.read(keyFor(userId)) == null) {
      persist(_kv.write(keyFor(userId), legacy));
      persist(_kv.write(_key, null));
    }
    _load();
    notifyListeners();
  }

  /// The account was deleted.
  static Future<void> erase(KeyValueStore kv, String userId) => kv.write(keyFor(userId), null);

  void _load() {
    _added.clear();
    final raw = _signedOut ? null : _kv.read(_ownKey);
    if (raw == null) return;
    try {
      for (final item in (jsonDecode(raw) as List<dynamic>).cast<Map<String, dynamic>>()) {
        _added[CarryRef.parse(item['ref'] as String)] = DateTime.fromMillisecondsSinceEpoch(item['at'] as int);
      }
    } catch (e) {
      debugPrint('CarryStore: unreadable data ignored ($e)');
    }
  }

  /// Oldest first.
  List<CarryRef> get refs => _added.keys.toList(growable: false);
  int get length => _added.length;
  bool contains(CarryRef ref) => _added.containsKey(ref);
  DateTime? addedAt(CarryRef ref) => _added[ref];

  /// No-op if already carried. Returns whether it was added.
  bool add(CarryRef ref, {DateTime? at}) {
    if (_added.containsKey(ref)) return false;
    _added[ref] = at ?? DateTime.now();
    _save();
    return true;
  }

  bool remove(CarryRef ref) {
    if (_added.remove(ref) == null) return false;
    _save();
    return true;
  }

  void _save() {
    if (_signedOut) return notifyListeners();
    persist(
      _kv.write(
        _ownKey,
        jsonEncode([
          for (final MapEntry(:key, :value) in _added.entries) {'ref': key.encoded, 'at': value.millisecondsSinceEpoch},
        ]),
      ),
    );
    notifyListeners();
  }
}
