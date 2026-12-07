import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'server_discovery.dart';

/// Result of one backend call. The backend always answers JSON; errors look like
/// {"error": "message"}.
class ApiResult {
  final bool ok;
  final int status;
  final Map<String, dynamic> data;
  final String? error;
  const ApiResult(this.ok, this.status, this.data, this.error);
}

/// Thin wrapper around the Flask backend (see backend/README.md for the API reference).
class ApiClient {
  ApiClient._();
  static final ApiClient I = ApiClient._();

  /// JWT from /api/auth/login.
  String? token;

  Uri _uri(String path) => Uri.parse('${ServerDiscovery.I.activeUrl}$path');

  /// [auth] false = do not attach the login token (used for anonymous reports).
  Map<String, String> _headers({bool auth = true}) => {
        'Content-Type': 'application/json',
        if (auth && token != null) 'Authorization': 'Bearer $token',
      };

  Future<ApiResult> post(String path, Map<String, dynamic> body, {bool auth = true}) =>
      _send(() => http.post(_uri(path), headers: _headers(auth: auth), body: jsonEncode(body)));

  Future<ApiResult> put(String path, Map<String, dynamic> body) =>
      _send(() => http.put(_uri(path), headers: _headers(), body: jsonEncode(body)));

  Future<ApiResult> get(String path) => _send(() => http.get(_uri(path), headers: _headers()));

  Future<ApiResult> delete(String path) =>
      _send(() => http.delete(_uri(path), headers: _headers()));

  Future<ApiResult> _send(Future<http.Response> Function() call) async {
    await ServerDiscovery.I.ensureInitialized();
    try {
      return await _execute(call);
    } on TimeoutException {
      if (ServerDiscovery.I.canAutoDiscover) {
        final found = await ServerDiscovery.I.discover();
        if (found != null) {
          try {
            return await _execute(call);
          } catch (_) {}
        }
      }
      return const ApiResult(
        false,
        0,
        {},
        'Server did not respond. Make sure phone and laptop are on the same Wi-Fi or hotspot.',
      );
    } catch (_) {
      if (ServerDiscovery.I.canAutoDiscover) {
        final found = await ServerDiscovery.I.discover();
        if (found != null) {
          try {
            return await _execute(call);
          } catch (_) {}
        }
      }
      return const ApiResult(
        false,
        0,
        {},
        'Cannot reach the server. Is it running on the same Wi-Fi or hotspot?',
      );
    }
  }

  Future<ApiResult> _execute(Future<http.Response> Function() call) async {
    final timeout = ServerDiscovery.I.activeUrl.startsWith('https://')
        ? const Duration(seconds: 55)
        : const Duration(seconds: 8);
    final res = await call().timeout(timeout);
    Map<String, dynamic> data = {};
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) data = decoded;
    } catch (_) {}
    final ok = res.statusCode >= 200 && res.statusCode < 300;
    final err = ok ? null : (data['error']?.toString() ?? 'Server error (${res.statusCode}).');
    return ApiResult(ok, res.statusCode, data, err);
  }
}
