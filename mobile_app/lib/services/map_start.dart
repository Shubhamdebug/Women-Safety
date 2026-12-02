import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

/// Where a map should open: the phone's own position.
///
/// It never asks for permission (the Permissions screen does that), so opening
/// a map can never pop up a system dialog. null = keep the fallback view.
class MapStart {
  MapStart({
    GeolocatorPlatform? platform,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 5),
    this.maxCachedAge = const Duration(minutes: 30),
  }) : _platform = platform ?? GeolocatorPlatform.instance,
       _now = now ?? DateTime.now;

  static final MapStart I = MapStart();

  final GeolocatorPlatform _platform;
  final DateTime Function() _now;
  final Duration timeout;
  final Duration maxCachedAge;

  Future<LatLng?> userLocation() async {
    try {
      final permission = await _platform.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      if (!await _platform.isLocationServiceEnabled()) return null;

      final cached = await _platform.getLastKnownPosition();
      if (cached != null &&
          _now().difference(cached.timestamp).abs() <= maxCachedAge) {
        return LatLng(cached.latitude, cached.longitude);
      }
      try {
        final fix = await _platform
            .getCurrentPosition(
              locationSettings: LocationSettings(
                accuracy: LocationAccuracy.medium,
                timeLimit: timeout,
              ),
            )
            .timeout(timeout);
        return LatLng(fix.latitude, fix.longitude);
      } catch (_) {
        // No fresh fix: an old position is still better than the whole country.
        if (cached != null) return LatLng(cached.latitude, cached.longitude);
        return null;
      }
    } catch (_) {
      return null;
    }
  }
}
