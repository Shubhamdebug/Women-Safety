import '../../../models/models.dart' as app;
import '../domain/models.dart' as device;

/// Explicit wire mapping for backend/routes/sos.py. Local toJson is storage-only.
class SosPayloadAdapter {
  static const acceptedTriggers = {
    'button',
    'shake',
    'low_battery',
    'timer',
    'voice',
    'other',
  };

  static Map<String, dynamic> create(app.EmergencyEvent event) {
    final trigger = event.trigger == 'manual' ? 'button' : event.trigger;
    final location = event.location;
    return {
      'id': event.id,
      'trigger': acceptedTriggers.contains(trigger) ? trigger : 'other',
      'timestamp': event.time.toUtc().toIso8601String(),
      if (location != null) ...{
        'latitude': location.latitude,
        'longitude': location.longitude,
      },
    };
  }

  /// POST /api/prealert/battery. A notice for guardians, never an SOS.
  static Map<String, dynamic> batteryPreAlert({
    required String id,
    required int batteryPercent,
    required DateTime at,
    double? latitude,
    double? longitude,
  }) => {
    'id': id,
    'battery_level': batteryPercent,
    'timestamp': at.toUtc().toIso8601String(),
    if (latitude != null && longitude != null) ...{
      'latitude': latitude,
      'longitude': longitude,
    },
  };

  static Map<String, dynamic> ping(device.LocationSnapshot location) => {
    'latitude': location.latitude,
    'longitude': location.longitude,
    'timestamp': location.capturedAtUtc.toIso8601String(),
  };
}
