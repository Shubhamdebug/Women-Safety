import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/models.dart';

class SmsDelivery {
  final String? guardianId;
  final String guardianName;
  final String phone;
  final String status; // sent | failed | skipped
  final String detail;

  const SmsDelivery({
    this.guardianId,
    required this.guardianName,
    required this.phone,
    required this.status,
    required this.detail,
  });

  bool get sent => status == 'sent';

  Map<String, dynamic> toJson() => {
        if (guardianId != null) 'guardian_id': int.tryParse(guardianId!) ?? guardianId,
        'guardian_name': guardianName,
        'phone': phone,
        'status': status,
        'detail': detail,
      };

  static SmsDelivery? fromJson(Map<String, dynamic> json) {
    final phone = json['phone'];
    final status = json['status'];
    if (phone is! String || status is! String) return null;
    return SmsDelivery(
      guardianId: json['guardian_id']?.toString(),
      guardianName: (json['guardian_name'] ?? '') as String,
      phone: phone,
      status: status,
      detail: (json['detail'] ?? '') as String,
    );
  }
}

abstract interface class SmsSender {
  Future<bool> hasPermission();
  Future<bool> requestPermission();
  Future<SmsDelivery> send({
    String? guardianId,
    required String guardianName,
    required String phone,
    required String message,
  });
}

/// Sends SMS directly from the host Android phone via `MainActivity.kt` (`SmsManager`).
class AndroidSmsSender implements SmsSender {
  static const _channel = MethodChannel('wsa/sms');

  @override
  Future<bool> hasPermission() async {
    try {
      return await Permission.sms.isGranted;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      final status = await Permission.sms.request();
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<SmsDelivery> send({
    String? guardianId,
    required String guardianName,
    required String phone,
    required String message,
  }) async {
    try {
      final res = await _channel.invokeMethod<dynamic>('sendSms', {
        'phone': phone,
        'message': message,
      });
      if (res is Map) {
        final ok = res['ok'] == true;
        final status = (res['status'] ?? (ok ? 'sent' : 'failed')).toString();
        final detail = (res['detail'] ?? '').toString();
        return SmsDelivery(
          guardianId: guardianId,
          guardianName: guardianName,
          phone: phone,
          status: status,
          detail: detail,
        );
      }
      return SmsDelivery(
        guardianId: guardianId,
        guardianName: guardianName,
        phone: phone,
        status: 'failed',
        detail: 'Unexpected SMS response from device',
      );
    } on MissingPluginException {
      return SmsDelivery(
        guardianId: guardianId,
        guardianName: guardianName,
        phone: phone,
        status: 'failed',
        detail: 'Phone SMS is only supported on Android devices',
      );
    } catch (e) {
      return SmsDelivery(
        guardianId: guardianId,
        guardianName: guardianName,
        phone: phone,
        status: 'failed',
        detail: e.toString(),
      );
    }
  }
}

/// Helper for building emergency messages and sending via the host phone.
class PhoneSmsDispatcher {
  static String buildSosMessage({
    required String userName,
    double? latitude,
    double? longitude,
    int? batteryLevel,
  }) {
    final link = (latitude != null && longitude != null)
        ? 'https://maps.google.com/?q=$latitude,$longitude'
        : 'not available (the phone could not get a GPS fix)';
    final battery = batteryLevel != null ? ' Battery: $batteryLevel%.' : '';
    return 'SafeHer ALERT: $userName may need help. Location: $link.$battery';
  }

  static String buildBatteryMessage({
    required String userName,
    required int batteryLevel,
    double? latitude,
    double? longitude,
  }) {
    final link = (latitude != null && longitude != null)
        ? 'https://maps.google.com/?q=$latitude,$longitude'
        : 'not available';
    return "SafeHer NOTICE: $userName's phone battery is low ($batteryLevel%). "
        'Last known location: $link. This is not an emergency alert.';
  }

  static Future<List<SmsDelivery>> sendToGuardians({
    required SmsSender sender,
    required List<Contact> contacts,
    required String message,
    bool allowPrompt = true,
  }) async {
    if (contacts.isEmpty) return const [];

    var permitted = await sender.hasPermission();
    if (!permitted && allowPrompt) {
      permitted = await sender.requestPermission();
    }
    if (!permitted) {
      return [
        for (final c in contacts)
          SmsDelivery(
            guardianId: c.id,
            guardianName: c.name,
            phone: c.phone,
            status: 'failed',
            detail: 'SMS permission not granted on phone',
          ),
      ];
    }

    final results = <SmsDelivery>[];
    for (final c in contacts) {
      results.add(
        await sender.send(
          guardianId: c.id,
          guardianName: c.name,
          phone: c.phone,
          message: message,
        ),
      );
    }
    return results;
  }
}
