import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// A position fix as the OS reported it.
@immutable
class LocationFix {
  const LocationFix({required this.latitude, required this.longitude, required this.timestamp, this.accuracyMeters});

  final double latitude;
  final double longitude;

  /// When the OS recorded the fix (not when we read it).
  final DateTime timestamp;

  /// Null when the OS didn't report accuracy. Never invented.
  final double? accuracyMeters;
}

enum LocationAccess {
  granted,

  /// Location services are switched off on the phone.
  serviceOff,

  /// NOMAD was refused; it can still ask.
  denied,

  /// Refused permanently; only app settings can change it.
  deniedForever,

  /// Not checked yet / platform can't tell.
  unknown,
}

/// Local location access for the emergency screen. No network, no sharing.
abstract interface class LocationReader {
  Future<LocationAccess> access();

  /// The OS's cached fix, possibly old.
  Future<LocationFix?> lastKnown();

  /// Live fixes while listened to.
  Stream<LocationFix> fixes();

  Future<LocationAccess> requestPermission();
  Future<void> openLocationSettings();
  Future<void> openAppSettings();
}

class GeolocatorLocationReader implements LocationReader {
  const GeolocatorLocationReader();

  static LocationFix _fix(Position p) => LocationFix(
    latitude: p.latitude,
    longitude: p.longitude,
    timestamp: p.timestamp.toLocal(),
    // Android reports 0 when the fix has no accuracy estimate.
    accuracyMeters: p.accuracy > 0 ? p.accuracy : null,
  );

  @override
  Future<LocationAccess> access() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.serviceOff;
      return _map(await Geolocator.checkPermission());
    } catch (_) {
      return LocationAccess.unknown;
    }
  }

  static LocationAccess _map(LocationPermission p) => switch (p) {
    LocationPermission.always || LocationPermission.whileInUse => LocationAccess.granted,
    LocationPermission.denied => LocationAccess.denied,
    LocationPermission.deniedForever => LocationAccess.deniedForever,
    LocationPermission.unableToDetermine => LocationAccess.unknown,
  };

  @override
  Future<LocationFix?> lastKnown() async {
    try {
      final p = await Geolocator.getLastKnownPosition(forceAndroidLocationManager: _android);
      return p == null ? null : _fix(p);
    } catch (_) {
      return null;
    }
  }

  // Android: use the platform LocationManager, not the Play Services fused
  // provider. The fused path can pop Google's "Location Accuracy" system dialog
  // over the emergency screen; LocationManager never prompts and reads GPS
  // without a data connection.
  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  @override
  Stream<LocationFix> fixes() => Geolocator.getPositionStream(
    locationSettings: _android
        ? AndroidSettings(accuracy: LocationAccuracy.best, forceLocationManager: true)
        : const LocationSettings(accuracy: LocationAccuracy.best),
  ).map(_fix).handleError((Object _) {});

  @override
  Future<LocationAccess> requestPermission() async {
    try {
      return _map(await Geolocator.requestPermission());
    } catch (_) {
      return LocationAccess.unknown;
    }
  }

  @override
  Future<void> openLocationSettings() async {
    try {
      await Geolocator.openLocationSettings();
    } catch (_) {}
  }

  @override
  Future<void> openAppSettings() async {
    try {
      await Geolocator.openAppSettings();
    } catch (_) {}
  }
}

/// What the location card shows: exactly one of three states (handoff §3.3).
sealed class EmergencyLocation {
  const EmergencyLocation();

  /// "Current" = a fix newer than 2 min (handoff §3.3).
  static const Duration currentWindow = Duration(minutes: 2);

  static EmergencyLocation derive({required LocationAccess access, required LocationFix? fix, required DateTime now}) {
    if (fix != null) {
      final age = now.difference(fix.timestamp);
      if (age < currentWindow && access == LocationAccess.granted) return CurrentLocation(fix, age);
      return LastKnownLocation(fix, age, access: access);
    }
    return switch (access) {
      LocationAccess.serviceOff => const LocationUnavailable(UnavailableReason.locationOff),
      LocationAccess.denied => const LocationUnavailable(UnavailableReason.permissionNotGiven),
      LocationAccess.deniedForever => const LocationUnavailable(UnavailableReason.permissionBlocked),
      LocationAccess.granted || LocationAccess.unknown => const LocationUnavailable(UnavailableReason.noFixYet),
    };
  }
}

class CurrentLocation extends EmergencyLocation {
  const CurrentLocation(this.fix, this.age);

  final LocationFix fix;
  final Duration age;
}

class LastKnownLocation extends EmergencyLocation {
  const LastKnownLocation(this.fix, this.age, {required this.access});

  final LocationFix fix;
  final Duration age;

  /// Why it isn't live, when that's known (e.g. location switched off since).
  final LocationAccess access;
}

enum UnavailableReason { locationOff, permissionNotGiven, permissionBlocked, noFixYet }

class LocationUnavailable extends EmergencyLocation {
  const LocationUnavailable(this.reason);

  final UnavailableReason reason;
}
