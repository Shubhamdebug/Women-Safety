import 'package:flutter/material.dart';
import '../services/app_state.dart';
import '../services/fake_call_service.dart';
import '../screens/s01_login.dart';
import '../screens/s02_register.dart';
import '../screens/s03_home.dart';
import '../screens/s04_sos_countdown.dart';
import '../screens/s05_sos_status.dart';
import '../screens/s06_live_sharing.dart';
import '../screens/s07_contacts.dart';
import '../screens/s08_contact_form.dart';
import '../screens/s09_profile.dart';
import '../screens/s10_history.dart';
import '../screens/s11_safety_map.dart';
import '../screens/s12_report.dart';
import '../screens/s13_permissions.dart';
import '../screens/s14_fake_call_setup.dart';
import '../screens/s15_fake_incoming.dart';
import '../screens/s16_fake_in_call.dart';

/// Route names follow the S-numbers in the workflow diagram.
class Routes {
  static const login = '/'; // S01
  static const register = '/register'; // S02
  static const home = '/home'; // S03
  static const sosCountdown = '/sos-countdown'; // S04
  static const sosStatus = '/sos-status'; // S05
  static const liveSharing = '/live-sharing'; // S06
  static const contacts = '/contacts'; // S07
  static const contactForm = '/contact-form'; // S08
  static const profile = '/profile'; // S09
  static const history = '/history'; // S10
  static const map = '/map'; // S11
  static const report = '/report'; // S12
  static const permissions = '/permissions'; // S13
  static const fakeCallSetup = '/fake-call'; // S14
  static const fakeIncoming = '/fake-incoming'; // S15
  static const fakeInCall = '/fake-in-call'; // S16
}

/// Lets code outside a screen (the shake sensor) open screens.
final navigatorKey = GlobalKey<NavigatorState>();

/// Opens the SOS countdown (S04) after a shake, if a shake is allowed right now
/// (logged in, shake protection ON, no SOS running, countdown not already open).
void openShakeCountdown() {
  final nav = navigatorKey.currentState;
  if (nav == null || !AppState.I.shakeArmed) return;
  AppState.I.countdownOpen = true; // set now so a second shake cannot open another one
  nav.pushNamed(Routes.sosCountdown);
}

/// Opens the fake incoming call (S15) when its scheduled time arrives.
/// Returns false, so the service drops the call, when this is a bad moment:
/// not logged in, or a real SOS countdown is open (it must never be covered).
bool openFakeCall(FakeCallConfig cfg) {
  final nav = navigatorKey.currentState;
  if (nav == null || AppState.I.user == null || AppState.I.countdownOpen) {
    return false;
  }
  nav.pushNamed(Routes.fakeIncoming);
  return true;
}

final Map<String, WidgetBuilder> appRoutes = {
  Routes.login: (_) => const S01Login(),
  Routes.register: (_) => const S02Register(),
  Routes.home: (_) => const S03Home(),
  Routes.sosCountdown: (_) => const S04SosCountdown(),
  Routes.sosStatus: (_) => const S05SosStatus(),
  Routes.liveSharing: (_) => const S06LiveSharing(),
  Routes.contacts: (_) => const S07Contacts(),
  Routes.contactForm: (_) => const S08ContactForm(),
  Routes.profile: (_) => const S09Profile(),
  Routes.history: (_) => const S10History(),
  Routes.map: (_) => const S11SafetyMap(),
  Routes.report: (_) => const S12Report(),
  Routes.permissions: (_) => const S13Permissions(),
  Routes.fakeCallSetup: (_) => const S14FakeCallSetup(),
  Routes.fakeIncoming: (_) => const S15FakeIncoming(),
  Routes.fakeInCall: (_) => const S16FakeInCall(),
};
