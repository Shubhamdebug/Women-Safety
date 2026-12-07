import 'package:latlong2/latlong.dart';

/// Central place for values the team may want to change.
class AppConfig {
  /// Design shows "[APP NAME]". Replace once the team picks a name.
  static const appName = 'KAVACH';

  /// Team decision: the countdown before an SOS is sent is 1 minute.
  static const sosCountdownSeconds = 60;

  /// Shake detection (tune these on a real phone).
  /// A "peak" = the acceleration differs from resting gravity by more than this (m/s^2).
  static const shakeThreshold = 12.0;

  /// This many peaks inside [shakeWindow] count as one deliberate shake.
  /// One bump or a dropped phone makes a single peak, so it does not trigger.
  static const shakePeaksNeeded = 3;
  static const shakeWindow = Duration(milliseconds: 1500);

  /// After a countdown closes (cancelled or sent), shaking is ignored for this
  /// long, so the same movement cannot immediately reopen it.
  static const shakeCooldown = Duration(seconds: 5);

  /// Two peaks closer than this count as one (a single jolt rings for a few samples).
  static const shakePeakGap = Duration(milliseconds: 120);

  /// Fake call. The caller name is pre-filled until the user saves their own.
  static const fakeCallDefaultName = 'Mom';

  /// The "Ring in" choices on the setup screen (the second one is the default).
  static const fakeCallDelays = [
    Duration(seconds: 5),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 5),
  ];

  /// An unanswered fake call stops ringing after this long, like a missed call.
  static const fakeCallRingTimeout = Duration(seconds: 30);

  /// Fallback start view for the maps: an overview of India. It is NOT tied to a
  /// campus, and the maps can be panned and zoomed anywhere. When the phone's
  /// location is known, the Safety Map and the Report map open there instead.
  static const defaultCenter = LatLng(20.5937, 78.9629);
  static const defaultZoom = 4.5;

  /// Street-level zoom for a map that opens on the user's location or a report.
  static const nearbyZoom = 15.0;

  /// Optional compile-time override. Leave unset to use [defaultProductionUrl]
  /// (when set) or local mDNS (`kavach.local`) / LAN auto-discovery.
  static const configuredApiBaseUrl =
      String.fromEnvironment('API_BASE_URL', defaultValue: '');

  /// Deployed cloud backend URL (Render). When non-empty and no override is set,
  /// the app connects here from any network (mobile data, Wi-Fi, hotspot).
  static const defaultProductionUrl = 'https://kavach-backend-p284.onrender.com';

  static const defaultMdnsHost = 'kavach.local';
  static const defaultServerPort = 5000;
  static const defaultDiscoveryPort = 5001;
  static const fallbackBaseUrl = defaultProductionUrl != ''
      ? defaultProductionUrl
      : 'http://$defaultMdnsHost:$defaultServerPort';

  static const tileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const userAgent = 'com.example.wsa_app';
}
