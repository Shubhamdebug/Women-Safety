import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// What we keep on the device so the user stays logged in after the app restarts.
class SavedSession {
  final String token, name, phone;
  const SavedSession(this.token, this.name, this.phone);
}

/// Encrypted on-device storage for the login token. Every call is wrapped in
/// try/catch: a storage problem must never stop the app from opening.
class SessionStore {
  static const _s = FlutterSecureStorage();

  static Future<void> save(String token, String name, String phone) async {
    try {
      await _s.write(key: 'token', value: token);
      await _s.write(key: 'name', value: name);
      await _s.write(key: 'phone', value: phone);
    } catch (_) {}
  }

  static Future<SavedSession?> load() async {
    try {
      final token = await _s.read(key: 'token');
      final name = await _s.read(key: 'name');
      final phone = await _s.read(key: 'phone');
      if (token == null || name == null || phone == null) return null;
      return SavedSession(token, name, phone);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      await _s.delete(key: 'token');
      await _s.delete(key: 'name');
      await _s.delete(key: 'phone');
    } catch (_) {}
  }

  // ---------- unsent SOS (survives an app restart) ----------
  static const _pendingKey = 'pending_sos';

  /// Returns true only if the SOS really was written to encrypted storage.
  static Future<bool> savePendingSos(Map<String, dynamic> sos, String phone) async {
    try {
      await _s.write(key: _pendingKey, value: jsonEncode({...sos, 'phone': phone}));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>?> loadPendingSos() async {
    try {
      final raw = await _s.read(key: _pendingKey);
      if (raw == null) return null;
      final j = jsonDecode(raw);
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  /// With [onlyId], deletes the saved SOS only if it is that one.
  static Future<void> clearPendingSos([String? onlyId]) async {
    try {
      if (onlyId != null) {
        final cur = await loadPendingSos();
        if (cur != null && cur['id'] != onlyId) return;
      }
      await _s.delete(key: _pendingKey);
    } catch (_) {}
  }

  // ---------- fake call: the caller the user used last ----------
  static Future<void> saveFakeCaller(String name, String number) async {
    try {
      await _s.write(key: 'fake_caller_name', value: name);
      await _s.write(key: 'fake_caller_number', value: number);
    } catch (_) {}
  }

  /// (name, number), or null if nothing was saved yet.
  static Future<(String, String)?> loadFakeCaller() async {
    try {
      final name = await _s.read(key: 'fake_caller_name');
      if (name == null || name.isEmpty) return null;
      return (name, await _s.read(key: 'fake_caller_number') ?? '');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> loadSetupDone() async {
    try {
      return await _s.read(key: 'setup_done') == '1';
    } catch (_) {
      return false;
    }
  }

  static Future<void> saveSetupDone(bool v) async {
    try {
      await _s.write(key: 'setup_done', value: v ? '1' : '0');
    } catch (_) {}
  }

  // ---------- server URL / discovery cache ----------
  static Future<String?> loadCustomServerUrl() async {
    try {
      final v = await _s.read(key: 'custom_server_url');
      return (v == null || v.trim().isEmpty) ? null : v.trim();
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveCustomServerUrl(String? url) async {
    try {
      if (url == null || url.trim().isEmpty) {
        await _s.delete(key: 'custom_server_url');
      } else {
        await _s.write(key: 'custom_server_url', value: url.trim());
      }
    } catch (_) {}
  }

  static Future<String?> loadDiscoveredServerUrl() async {
    try {
      final v = await _s.read(key: 'discovered_server_url');
      return (v == null || v.trim().isEmpty) ? null : v.trim();
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveDiscoveredServerUrl(String url) async {
    try {
      await _s.write(key: 'discovered_server_url', value: url.trim());
    } catch (_) {}
  }

  // ---------- cached emergency contacts (so host-phone SMS works offline) ----------
  static const _contactsKey = 'cached_contacts';

  static Future<void> saveContacts(
      List<Map<String, dynamic>> contacts, String phone) async {
    try {
      await _s.write(
        key: _contactsKey,
        value: jsonEncode({'phone': phone, 'contacts': contacts}),
      );
    } catch (_) {}
  }

  static Future<List<Map<String, dynamic>>> loadContacts(String phone) async {
    try {
      final raw = await _s.read(key: _contactsKey);
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['phone'] != phone) {
        return const [];
      }
      final list = decoded['contacts'];
      if (list is! List) return const [];
      return list.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> clearContacts() async {
    try {
      await _s.delete(key: _contactsKey);
    } catch (_) {}
  }
}
