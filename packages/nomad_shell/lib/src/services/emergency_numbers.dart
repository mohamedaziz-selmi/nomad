import 'package:flutter/foundation.dart';

import 'device_bridge.dart';

/// Bundled emergency-number table (handoff §1, §3.3). Resolved offline from the
/// phone's network or SIM country. Unknown → "Open phone dialer". Never guesses,
/// never falls back to a universal number.
///
/// REVIEW STATUS: draft v0 — must be reviewed by the team against an official
/// source (e.g. each country's regulator / the EU 112 list) before release.
/// Deliberately conservative: only countries with one general number that
/// reaches police, fire and ambulance are listed. Countries with split numbers
/// (e.g. TN 190/197/198, JP 110/119, BR 190/192/193) resolve to "unknown"
/// until the table supports per-service numbers.
const String emergencyTableVersion = '0-draft-unreviewed';

@immutable
class EmergencyNumberEntry {
  const EmergencyNumberEntry(this.number, this.country);

  final String number;

  /// English country name for display.
  final String country;
}

const Map<String, EmergencyNumberEntry> emergencyNumberTable = {
  // EU member states: 112 (Universal Service Directive / EECC).
  'AT': EmergencyNumberEntry('112', 'Austria'),
  'BE': EmergencyNumberEntry('112', 'Belgium'),
  'BG': EmergencyNumberEntry('112', 'Bulgaria'),
  'HR': EmergencyNumberEntry('112', 'Croatia'),
  'CY': EmergencyNumberEntry('112', 'Cyprus'),
  'CZ': EmergencyNumberEntry('112', 'Czechia'),
  'DK': EmergencyNumberEntry('112', 'Denmark'),
  'EE': EmergencyNumberEntry('112', 'Estonia'),
  'FI': EmergencyNumberEntry('112', 'Finland'),
  'FR': EmergencyNumberEntry('112', 'France'),
  'DE': EmergencyNumberEntry('112', 'Germany'),
  'GR': EmergencyNumberEntry('112', 'Greece'),
  'HU': EmergencyNumberEntry('112', 'Hungary'),
  'IE': EmergencyNumberEntry('112', 'Ireland'),
  'IT': EmergencyNumberEntry('112', 'Italy'),
  'LV': EmergencyNumberEntry('112', 'Latvia'),
  'LT': EmergencyNumberEntry('112', 'Lithuania'),
  'LU': EmergencyNumberEntry('112', 'Luxembourg'),
  'MT': EmergencyNumberEntry('112', 'Malta'),
  'NL': EmergencyNumberEntry('112', 'Netherlands'),
  'PL': EmergencyNumberEntry('112', 'Poland'),
  'PT': EmergencyNumberEntry('112', 'Portugal'),
  'RO': EmergencyNumberEntry('112', 'Romania'),
  'SK': EmergencyNumberEntry('112', 'Slovakia'),
  'SI': EmergencyNumberEntry('112', 'Slovenia'),
  'ES': EmergencyNumberEntry('112', 'Spain'),
  'SE': EmergencyNumberEntry('112', 'Sweden'),
  // EEA / EFTA.
  'IS': EmergencyNumberEntry('112', 'Iceland'),
  'LI': EmergencyNumberEntry('112', 'Liechtenstein'),
  'NO': EmergencyNumberEntry('112', 'Norway'),
  'CH': EmergencyNumberEntry('112', 'Switzerland'),
  // Others with a single general number.
  'GB': EmergencyNumberEntry('999', 'United Kingdom'),
  'US': EmergencyNumberEntry('911', 'United States'),
  'CA': EmergencyNumberEntry('911', 'Canada'),
  'AU': EmergencyNumberEntry('000', 'Australia'),
  'NZ': EmergencyNumberEntry('111', 'New Zealand'),
};

/// Countries where the ambulance, the police and the fire service each have
/// their own number (no single general one). Same review status as the table
/// above: draft, to be checked against each country's official list.
@immutable
class ServiceNumbers {
  const ServiceNumbers(this.country, {required this.ambulance, required this.police, required this.fire});

  final String country;
  final String ambulance, police, fire;
}

const Map<String, ServiceNumbers> serviceNumberTable = {
  'TN': ServiceNumbers('Tunisia', ambulance: '190', police: '197', fire: '198'),
  'MA': ServiceNumbers('Morocco', ambulance: '15', police: '19', fire: '15'),
  'DZ': ServiceNumbers('Algeria', ambulance: '14', police: '17', fire: '14'),
  'EG': ServiceNumbers('Egypt', ambulance: '123', police: '122', fire: '180'),
  'JP': ServiceNumbers('Japan', ambulance: '119', police: '110', fire: '119'),
  'CN': ServiceNumbers('China', ambulance: '120', police: '110', fire: '119'),
  'BR': ServiceNumbers('Brazil', ambulance: '192', police: '190', fire: '193'),
};

enum NumberSource {
  /// From the mobile network: where the phone is now.
  network,

  /// From the SIM card: where the SIM is from. May be wrong abroad.
  sim,
}

sealed class EmergencyNumber {
  const EmergencyNumber();

  static EmergencyNumber resolve(
    PhoneCountry country, {
    Map<String, EmergencyNumberEntry> table = emergencyNumberTable,
    Map<String, ServiceNumbers> services = serviceNumberTable,
  }) {
    EmergencyNumber? find(String iso, NumberSource source) => switch ((table[iso], services[iso])) {
      (final e?, _) => KnownNumber(e, source),
      (_, final s?) => SplitNumbers(s, source),
      _ => null,
    };
    // Network first: it says where the phone is. SIM is a fallback and is labelled as such.
    if (country.network case final iso?) {
      // A known network country with no entry stays unknown; the SIM can't do better.
      return find(iso, NumberSource.network) ?? const UnknownNumber();
    }
    if (country.sim case final iso?) {
      if (find(iso, NumberSource.sim) case final n?) return n;
    }
    return const UnknownNumber();
  }

  /// A country by ISO code or English name ("PT", "portugal"): for the
  /// assistant, when asked about a country the phone isn't in.
  static EmergencyNumber lookup(String country) {
    final q = country.trim().toLowerCase();
    final iso = q.length == 2
        ? q.toUpperCase()
        : [
            for (final e in emergencyNumberTable.entries)
              if (e.value.country.toLowerCase() == q) e.key,
            for (final e in serviceNumberTable.entries)
              if (e.value.country.toLowerCase() == q) e.key,
          ].firstOrNull;
    if (iso == null) return const UnknownNumber();
    return resolve(PhoneCountry(network: iso));
  }
}

/// Separate numbers for the ambulance, the police and the fire service.
class SplitNumbers extends EmergencyNumber {
  const SplitNumbers(this.services, this.source);

  final ServiceNumbers services;
  final NumberSource source;
}

class KnownNumber extends EmergencyNumber {
  const KnownNumber(this.entry, this.source);

  final EmergencyNumberEntry entry;
  final NumberSource source;
}

class UnknownNumber extends EmergencyNumber {
  const UnknownNumber();
}
