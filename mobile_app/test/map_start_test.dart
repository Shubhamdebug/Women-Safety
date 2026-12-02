import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:wsa_app/services/map_start.dart';

import 'safety_device/location_fakes.dart';

Position at(double lat, double lon, DateTime time) => Position(
  latitude: lat,
  longitude: lon,
  timestamp: time,
  accuracy: 10,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  final now = DateTime.utc(2026, 12, 2, 10);
  late FakeGeolocator geo;
  late MapStart start;

  setUp(() {
    geo = FakeGeolocator();
    start = MapStart(
      platform: geo,
      now: () => now,
      timeout: const Duration(seconds: 1),
    );
  });
  tearDown(() => geo.close());

  test('uses a recent last known position without asking for a new fix', () async {
    geo.cached = at(28.6, 77.2, now.subtract(const Duration(minutes: 5)));
    final p = await start.userLocation();
    expect(p?.latitude, 28.6);
    expect(p?.longitude, 77.2);
    expect(geo.fixRequests, 0);
  });

  test('asks for a fresh fix when the last known one is old', () async {
    geo.cached = at(28.6, 77.2, now.subtract(const Duration(hours: 3)));
    geo.fix = () async => at(12.9, 77.6, now);
    final p = await start.userLocation();
    expect(p?.latitude, 12.9);
    expect(geo.fixRequests, 1);
  });

  test('falls back to an old position if no fresh fix arrives', () async {
    geo.cached = at(28.6, 77.2, now.subtract(const Duration(hours: 3)));
    geo.fix = () async => throw TimeoutException('no fix');
    final p = await start.userLocation();
    expect(p?.latitude, 28.6);
  });

  test('returns null when nothing is available', () async {
    geo.fix = () async => throw TimeoutException('no fix');
    expect(await start.userLocation(), isNull);
  });

  test('without permission it returns null and never asks for it', () async {
    geo.permission = LocationPermission.denied;
    expect(await start.userLocation(), isNull);
    expect(geo.permissionRequests, 0);
    expect(geo.fixRequests, 0);
  });

  test('returns null when location services are off', () async {
    geo.enabled = false;
    expect(await start.userLocation(), isNull);
    expect(geo.fixRequests, 0);
  });
}
