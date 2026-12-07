import '../features/safety_device/domain/models.dart' as device;
import '../services/sms_service.dart';

class Account {
  final String name, phone, email, password; // password: mock only, backend must hash
  Account(this.name, this.phone, this.email, this.password);
}

class Contact {
  final String id;
  String name, phone, relationship;
  Contact({required this.id, required this.name, required this.phone, required this.relationship});

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'relation': relationship,
      };

  static Contact? fromJson(Map<String, dynamic> j) {
    final id = j['id']?.toString();
    final name = j['name'];
    final phone = j['phone'];
    if (id == null || name is! String || phone is! String) return null;
    return Contact(
      id: id,
      name: name,
      phone: phone,
      relationship: (j['relation'] ?? '') as String,
    );
  }
}

/// status: active | resolved | cancelled
/// syncStatus: pending | received   (backend received it)
/// contactsStatus: not_notified | handed_off | confirmed
/// Saving locally, reaching the server and alerting contacts are separate outcomes.
class EmergencyEvent {
  final String id;
  final DateTime time;
  final String trigger; // button | shake (must match backend)
  String status;
  String syncStatus;
  String contactsStatus;
  String alertDetail; // e.g. "2 of 2 contacts alerted"
  /// null = still saving, true = written to encrypted storage, false = saving failed.
  bool? savedOnDevice;
  device.LocationSnapshot? location;
  device.LocationFailure? locationFailure;
  List<SmsDelivery>? smsResults;
  EmergencyEvent({
    required this.id,
    required this.time,
    required this.trigger,
    this.status = 'active',
    this.syncStatus = 'pending',
    this.contactsStatus = 'not_notified',
    this.alertDetail = '',
    this.savedOnDevice,
    this.location,
    this.locationFailure,
    this.smsResults,
  });

  /// Only what is needed to resend an unsent SOS after a restart.
  Map<String, dynamic> toJson() => {
    'id': id,
    'time': time.toUtc().toIso8601String(),
    'trigger': trigger,
    'location': location?.toJson(),
    'locationFailure': locationFailure?.name,
    if (smsResults != null)
      'smsResults': smsResults!.map((r) => r.toJson()).toList(),
  };

  /// Returns null if the saved data is damaged (then it is simply dropped).
  static EmergencyEvent? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    final trigger = j['trigger'];
    final t = DateTime.tryParse('${j['time']}');
    if (id is! String || trigger is! String || t == null) return null;
    device.LocationSnapshot? location;
    device.LocationFailure? failure;
    List<SmsDelivery>? smsResults;
    String contactsStatus = 'not_notified';
    String alertDetail = '';
    try {
      if (j['location'] is Map<String, dynamic>) {
        location = device.LocationSnapshot.fromJson(
          j['location'] as Map<String, dynamic>,
        );
      }
      if (j['locationFailure'] is String) {
        failure = device.LocationFailure.values.byName(
          j['locationFailure'] as String,
        );
      }
    } catch (_) {
      // Retain the emergency identity even if optional location metadata is damaged.
      location = null;
      failure = device.LocationFailure.unavailable;
    }
    try {
      if (j['smsResults'] is List) {
        smsResults = (j['smsResults'] as List)
            .whereType<Map<String, dynamic>>()
            .map(SmsDelivery.fromJson)
            .whereType<SmsDelivery>()
            .toList();
        final sentCount = smsResults.where((r) => r.sent).length;
        if (sentCount > 0) {
          contactsStatus = 'handed_off';
          alertDetail = '$sentCount of ${smsResults.length} contact(s) alerted via phone SMS';
        }
      }
    } catch (_) {
      smsResults = null;
    }
    return EmergencyEvent(
      id: id,
      time: t.toLocal(),
      trigger: trigger,
      savedOnDevice: true,
      location: location,
      locationFailure: failure,
      smsResults: smsResults,
      contactsStatus: contactsStatus,
      alertDetail: alertDetail,
    );
  }
}

/// Deliberately has NO user fields: reports stay anonymous.
class AnonymousReport {
  final String category, locationText, description;
  final double? lat, lng;
  final DateTime incidentTime, createdAt;
  AnonymousReport({
    required this.category,
    required this.locationText,
    required this.description,
    required this.incidentTime,
    required this.createdAt,
    this.lat,
    this.lng,
  });
}
