import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wsa_app/config/app_config.dart';
import 'package:wsa_app/features/safety_device/application/sos_tracking_session.dart';
import 'package:wsa_app/features/safety_device/domain/models.dart' as device;
import 'package:wsa_app/features/safety_device/domain/ports.dart';
import 'package:wsa_app/models/models.dart' as app;
import 'package:wsa_app/services/api_client.dart';
import 'package:wsa_app/services/app_state.dart';
import 'package:wsa_app/services/server_discovery.dart';
import 'package:wsa_app/services/sms_service.dart';

import 'safety_device/location_fakes.dart';

class _FakeLocations implements LocationRepository {
  @override
  Future<device.LocationResult> capture() async =>
      device.LocationResult(snapshot: snapshotAt(DateTime.now()));
}

class _FakeSmsSender implements SmsSender {
  bool permitted = true;
  bool grantOnRequest = false;
  bool failAll = false;
  final List<Map<String, String>> sent = [];

  @override
  Future<bool> hasPermission() async => permitted;

  @override
  Future<bool> requestPermission() async {
    if (grantOnRequest) permitted = true;
    return permitted;
  }

  @override
  Future<SmsDelivery> send({
    String? guardianId,
    required String guardianName,
    required String phone,
    required String message,
  }) async {
    sent.add({'phone': phone, 'message': message});
    if (failAll) {
      return SmsDelivery(
        guardianId: guardianId,
        guardianName: guardianName,
        phone: phone,
        status: 'failed',
        detail: 'No cellular service',
      );
    }
    return SmsDelivery(
      guardianId: guardianId,
      guardianName: guardianName,
      phone: phone,
      status: 'sent',
      detail: 'Sent from host phone SIM',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = <String, String>{};
  const storageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  late FakeTrackingController trackingController;
  late _FakeSmsSender fakeSms;

  setUp(() {
    storage.clear();
    trackingController = FakeTrackingController();
    fakeSms = _FakeSmsSender();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, (call) async {
      final args = call.arguments as Map;
      final key = args['key'] as String;
      if (call.method == 'write') storage[key] = args['value'] as String;
      if (call.method == 'delete') storage.remove(key);
      if (call.method == 'read') return storage[key];
      return null;
    });
  });

  tearDown(() async {
    await trackingController.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, null);
  });

  AppState makeState(SosPost post) {
    final s = AppState.forDeviceTests(
      locations: _FakeLocations(),
      post: post,
      tracking: SosTrackingSession(controller: trackingController, post: post),
      sms: fakeSms,
    );
    s.user = app.Account('Asha', '9876543210', '', '');
    s.contacts.addAll([
      app.Contact(id: '1', name: 'Mom', phone: '9822222222', relationship: 'Mother'),
      app.Contact(id: '2', name: 'Sister', phone: '9833333333', relationship: 'Sister'),
    ]);
    return s;
  }

  test('SOS sends real SMS from host phone and reports client_alerts to server once', () async {
    final postedBodies = <Map<String, dynamic>>[];
    var failServer = true;

    final state = makeState((path, body) async {
      postedBodies.add(body);
      if (failServer) {
        return const ApiResult(false, 0, {}, 'Server offline');
      }
      return ApiResult(true, 201, {
        'incident': {'id': body['id']},
        'duplicate': false,
        'alerts': [],
      }, null);
    });

    final event = state.createEvent('button');

    // First attempt: server is offline, but host phone STILL sends SMS immediately.
    expect(await state.sendEvent(event), isFalse);
    expect(fakeSms.sent.length, 2);
    expect(fakeSms.sent[0]['message'], contains('SafeHer ALERT: Asha may need help.'));
    expect(fakeSms.sent[0]['message'], contains('12.5,77.5'));
    expect(event.contactsStatus, 'handed_off');
    expect(event.alertDetail, '2 of 2 contact(s) alerted via phone SMS');

    // Retry when server comes back online: SMS is NOT sent a second time,
    // and the phone's SMS results are sent to the server.
    failServer = false;
    expect(await state.sendEvent(event), isTrue);
    expect(fakeSms.sent.length, 2);
    expect(postedBodies.last['sms_handled_by_client'], isTrue);
    final clientAlerts = postedBodies.last['client_alerts'] as List;
    expect(clientAlerts.length, 2);
    expect(clientAlerts.every((a) => a['status'] == 'sent'), isTrue);

    state.dispose();
  });

  test('SOS honestly reports denied phone SMS permission without failing upload', () async {
    fakeSms.permitted = false;
    Map<String, dynamic>? sentBody;
    final state = makeState((path, body) async {
      sentBody = body;
      return ApiResult(true, 201, {
        'incident': {'id': body['id']},
        'duplicate': false,
        'alerts': [],
      }, null);
    });

    final event = state.createEvent('shake');
    expect(await state.sendEvent(event), isTrue);
    expect(fakeSms.sent, isEmpty);
    expect(event.contactsStatus, 'not_notified');
    expect(event.alertDetail, contains('SMS permission not granted'));
    expect(sentBody?['sms_handled_by_client'], isTrue);
    final alerts = sentBody?['client_alerts'] as List;
    expect(alerts.every((a) => a['status'] == 'failed'), isTrue);

    state.dispose();
  });

  test('battery pre-alert sends host phone SMS once per episode even across retries', () async {
    var serverOk = false;
    Map<String, dynamic>? lastBody;
    final state = makeState((path, body) async {
      lastBody = body;
      return serverOk
          ? const ApiResult(true, 201, {'incident': {}}, null)
          : const ApiResult(false, 0, {}, 'offline');
    });

    expect(await state.sendBatteryPreAlert('ep-1', 12), isFalse);
    expect(fakeSms.sent.length, 2);
    expect(fakeSms.sent.first['message'], contains('SafeHer NOTICE'));
    expect(fakeSms.sent.first['message'], contains('12%'));

    serverOk = true;
    expect(await state.sendBatteryPreAlert('ep-1', 12), isTrue);
    expect(fakeSms.sent.length, 2); // still only sent once for ep-1
    expect(lastBody?['sms_handled_by_client'], isTrue);

    state.dispose();
  });

  test('ServerDiscovery resolves mDNS / LAN URL and supports custom override', () async {
    final reachable = <String>{'http://kavach.local:5000'};
    final discovery = ServerDiscovery(
      probe: (url) async => reachable.contains(url),
    );

    final resolved = await discovery.discover(forceSubnetScan: false);
    expect(resolved, 'http://kavach.local:5000');
    expect(discovery.activeUrl, 'http://kavach.local:5000');

    // Custom DNS / URL override normalizes scheme & trailing slash.
    reachable.add('https://my-laptop.ts.net');
    final custom = await discovery.setCustomUrl('https://my-laptop.ts.net/');
    expect(custom, 'https://my-laptop.ts.net');
    expect(discovery.activeUrl, 'https://my-laptop.ts.net');
    expect(discovery.canAutoDiscover, isFalse);

    // Clearing custom URL restores automatic DNS/LAN discovery.
    final auto = await discovery.setCustomUrl('');
    expect(auto, 'http://kavach.local:5000');
    expect(discovery.canAutoDiscover, isTrue);

    expect(
      AppConfig.defaultProductionUrl,
      'https://kavach-backend-p284.onrender.com',
    );
    expect(
      ServerDiscovery().activeUrl,
      'https://kavach-backend-p284.onrender.com',
    );
  });
}
