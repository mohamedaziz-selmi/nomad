import 'package:flutter/foundation.dart';

import '../contracts/emergency.dart';
import '../contracts/nomad_module.dart';

/// Every registered module, validated. Built once in nomad_app.
class ModuleRegistry {
  ModuleRegistry(List<NomadModule> modules) : modules = List.unmodifiable(modules) {
    final ids = <String>{};
    for (final m in modules) {
      if (!ids.add(m.id)) throw ArgumentError('Module "${m.id}" registered twice');
    }
    final unknownTabs = modules.where((m) => m.navigation != null && !tabOrder.contains(m.id));
    if (unknownTabs.isNotEmpty) {
      throw ArgumentError('Only ${tabOrder.join(', ')} may have a tab; got ${unknownTabs.map((m) => m.id).join(', ')}');
    }
  }

  /// The shell's fixed order after Journey. Missing modules are skipped.
  static const List<String> tabOrder = ['bookings', 'events', 'groups', 'care', 'feedback'];

  final List<NomadModule> modules;

  NomadModule? byId(String id) {
    for (final m in modules) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// Tab modules in the enforced order. Missing ones are skipped.
  List<NomadModule> get tabModules => [
    for (final id in tabOrder)
      if (byId(id) case final m? when m.navigation != null) m,
  ];

  /// Registered module roots opened over the shell rather than in the tab bar.
  List<NomadModule> get pushedModules => [
    for (final module in modules)
      if (module.navigation == null && module.id != 'profile' && module.root != null) module,
  ];

  EmergencyInfoRegistry get emergencyInfo => EmergencyInfoRegistry([for (final m in modules) ?m.emergencyProvider]);
}

/// Reads every [EmergencyInfoProvider] defensively: a throwing or slow module
/// must never take the emergency screen down with it.
class EmergencyInfoRegistry {
  const EmergencyInfoRegistry(this.providers);

  final List<EmergencyInfoProvider> providers;

  T? _first<T>(T? Function(EmergencyInfoProvider p) read, String what) {
    for (final p in providers) {
      final sw = Stopwatch()..start();
      try {
        final v = read(p);
        if (v != null) return v;
      } catch (e, s) {
        debugPrint('EmergencyInfoProvider ${p.runtimeType}.$what threw: $e\n$s');
      } finally {
        if (sw.elapsedMilliseconds > 50) {
          debugPrint('EmergencyInfoProvider ${p.runtimeType}.$what took ${sw.elapsedMilliseconds} ms (budget 50 ms)');
        }
      }
    }
    return null;
  }

  EmergencyContact? emergencyContact() => _first((p) => p.emergencyContact(), 'emergencyContact');
  MedicalCard? medicalCard() => _first((p) => p.medicalCard(), 'medicalCard');
  EmergencyPlan? emergencyPlan() => _first((p) => p.emergencyPlan(), 'emergencyPlan');
  StayAddress? stayAddressFor(DateTime date) => _first((p) => p.stayAddressFor(date), 'stayAddressFor');
}
