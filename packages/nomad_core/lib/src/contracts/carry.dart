import 'package:flutter/widgets.dart';

/// Pointer to a module-owned item in the Kit. The shell stores only these;
/// modules own the data.
@immutable
class CarryRef {
  const CarryRef(this.moduleId, this.localId);

  factory CarryRef.parse(String encoded) {
    final i = encoded.indexOf(':');
    if (i <= 0) throw FormatException('Expected moduleId:localId', encoded);
    return CarryRef(encoded.substring(0, i), encoded.substring(i + 1));
  }

  final String moduleId;
  final String localId;

  String get encoded => '$moduleId:$localId';

  @override
  bool operator ==(Object other) => other is CarryRef && other.moduleId == moduleId && other.localId == localId;

  @override
  int get hashCode => Object.hash(moduleId, localId);

  @override
  String toString() => 'CarryRef($encoded)';
}

enum CarryAvailability {
  /// Works offline.
  storedOnDevice,

  /// Opens online only; a reference is saved (hollow token).
  referenceOnly,
}

/// Kit section hint. "Needed next" is computed by the shell from the line.
enum CarrySection { today, tomorrow, always }

/// What the Kit shows for a [CarryRef] (handoff §9.1).
@immutable
class CarryItem {
  const CarryItem({
    required this.ref,
    required this.title,
    required this.tokenLabel,
    required this.referenceCode,
    this.icon,
    this.relevantFrom,
    this.relevantUntil,
    this.availability = CarryAvailability.storedOnDevice,
    this.section = CarrySection.today,
  }) : assert(tokenLabel.length <= 24, 'tokenLabel is at most 24 characters');

  final CarryRef ref;
  String get moduleId => ref.moduleId;
  final String title;

  /// ≤ 24 characters, shown on the token.
  final String tokenLabel;

  /// Shown in mono.
  final String referenceCode;
  final Widget? icon;

  /// Drive "Needed next" and the Kit leaning forward.
  final DateTime? relevantFrom;
  final DateTime? relevantUntil;
  final CarryAvailability availability;
  final CarrySection section;
}

/// Implemented by modules whose items can be carried.
abstract interface class CarryProvider {
  /// Local read.
  Future<CarryItem?> resolve(CarryRef ref);

  /// Opens the module's route for this item.
  void show(BuildContext context, CarryRef ref);

  /// Emits null when the item is deleted (Kit shows "No longer available").
  Stream<CarryItem?> watch(CarryRef ref);
}
