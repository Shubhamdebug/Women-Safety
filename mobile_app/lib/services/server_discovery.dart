import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'session_store.dart';

typedef BackendProbe = Future<bool> Function(String baseUrl);

/// Resolves and tracks the active KAVACH backend URL without recompiling with
/// hardcoded IPs. Supports:
///   1. Compile-time `--dart-define=API_BASE_URL=...` (optional override)
///   2. In-app custom DNS/URL override (optional)
///   3. Automatic discovery across Wi-Fi routers, APs, and mobile hotspots via:
///      - mDNS (`kavach.local`) & Android NsdManager (`_kavach._tcp.`)
///      - UDP broadcast (`KAVACH_DISCOVER` on port 5001)
///      - Emulator/ADB loopback (`10.0.2.2`, `127.0.0.1`)
///      - Fast local `/24` subnet port-5000 fallback scan
class ServerDiscovery extends ChangeNotifier {
  ServerDiscovery({BackendProbe? probe})
      : _probe = probe ?? _defaultProbe,
        _activeUrl = AppConfig.configuredApiBaseUrl.isNotEmpty
            ? normalizeBaseUrl(AppConfig.configuredApiBaseUrl)
            : AppConfig.fallbackBaseUrl;

  static final ServerDiscovery I = ServerDiscovery();

  static const _channel = MethodChannel('wsa/network_discovery');

  final BackendProbe _probe;
  String _activeUrl;
  String? _customUrl;
  String _lastMethod = AppConfig.configuredApiBaseUrl.isNotEmpty
      ? 'Compile-time API_BASE_URL'
      : (AppConfig.defaultProductionUrl.isNotEmpty
          ? 'Cloud server (Render)'
          : 'Auto (DNS / LAN)');
  bool _initialized = false;
  bool _discovering = false;
  Future<void>? _initFuture;
  Future<String?>? _discoverFuture;

  String get activeUrl => _activeUrl;
  String? get customUrl => _customUrl;
  String get lastMethod => _lastMethod;
  bool get discovering => _discovering;

  /// True when automatic discovery is allowed to switch URLs on failure.
  bool get canAutoDiscover =>
      (_customUrl == null || _customUrl!.isEmpty) &&
      AppConfig.configuredApiBaseUrl.isEmpty;

  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Future<void> ensureInitialized() => _initFuture ??= _init();

  Future<void> _init() async {
    if (_initialized) return;
    _initialized = true;
    final custom = await SessionStore.loadCustomServerUrl();
    if (custom != null && custom.isNotEmpty) {
      _customUrl = normalizeBaseUrl(custom);
      _activeUrl = _customUrl!;
      _lastMethod = 'Custom URL';
      notifyListeners();
      return;
    }
    if (AppConfig.configuredApiBaseUrl.isNotEmpty) {
      _activeUrl = normalizeBaseUrl(AppConfig.configuredApiBaseUrl);
      _lastMethod = 'Compile-time API_BASE_URL';
      return;
    }
    if (AppConfig.defaultProductionUrl.isNotEmpty) {
      _activeUrl = normalizeBaseUrl(AppConfig.defaultProductionUrl);
      _lastMethod = 'Cloud server (Render)';
      return;
    }
    final cached = await SessionStore.loadDiscoveredServerUrl();
    if (cached != null && cached.isNotEmpty) {
      _activeUrl = normalizeBaseUrl(cached);
      _lastMethod = 'Cached server';
      notifyListeners();
    }
  }

  /// Sets a user-provided DNS/URL (or clears it when [rawUrl] is blank to return
  /// to automatic DNS/LAN discovery).
  Future<String?> setCustomUrl(String? rawUrl) async {
    await ensureInitialized();
    final cleaned = rawUrl == null ? '' : normalizeBaseUrl(rawUrl);
    if (cleaned.isEmpty) {
      _customUrl = null;
      await SessionStore.saveCustomServerUrl(null);
      _activeUrl = await SessionStore.loadDiscoveredServerUrl() ??
          AppConfig.fallbackBaseUrl;
      _lastMethod = 'Auto (DNS / LAN)';
      notifyListeners();
      return discover();
    }
    _customUrl = cleaned;
    _activeUrl = cleaned;
    _lastMethod = 'Custom URL';
    await SessionStore.saveCustomServerUrl(cleaned);
    notifyListeners();
    return (await _probe(cleaned)) ? cleaned : null;
  }

  /// Discovers a reachable KAVACH backend on the current network and updates
  /// [activeUrl]. Returns the verified URL, or null if none responded.
  Future<String?> discover({bool forceSubnetScan = true}) {
    final existing = _discoverFuture;
    if (existing != null) return existing;
    final fut = _runDiscovery(forceSubnetScan: forceSubnetScan).whenComplete(() {
      _discoverFuture = null;
    });
    _discoverFuture = fut;
    return fut;
  }

  Future<String?> _runDiscovery({required bool forceSubnetScan}) async {
    await ensureInitialized();
    _discovering = true;
    notifyListeners();

    try {
      if (_customUrl != null && _customUrl!.isNotEmpty) {
        final ok = await _probe(_customUrl!);
        return ok ? _customUrl : null;
      }
      if (AppConfig.configuredApiBaseUrl.isNotEmpty) {
        final fixed = normalizeBaseUrl(AppConfig.configuredApiBaseUrl);
        final ok = await _probe(fixed);
        return ok ? fixed : null;
      }

      // 1. Fast check of current active URL & standard DNS / emulator addresses.
      final fastCandidates = <String, String>{
        if (AppConfig.defaultProductionUrl.isNotEmpty)
          normalizeBaseUrl(AppConfig.defaultProductionUrl):
              'Cloud server (Render)',
        if (_activeUrl.isNotEmpty) _activeUrl: 'Cached server',
        'http://${AppConfig.defaultMdnsHost}:${AppConfig.defaultServerPort}':
            'mDNS (${AppConfig.defaultMdnsHost})',
        'http://10.0.2.2:${AppConfig.defaultServerPort}': 'Emulator host',
        'http://127.0.0.1:${AppConfig.defaultServerPort}': 'Localhost / ADB',
      };

      final fastMatch = await _probeMany(fastCandidates);
      if (fastMatch != null) {
        return await _accept(fastMatch.$1, fastMatch.$2);
      }

      // 2. Native Android discovery (NsdManager + raw mDNS + UDP broadcast across
      //    all interfaces including mobile hotspot) + Dart UDP broadcast fallback.
      final nativeResult = await _nativeDiscover();
      final discoveredCandidates = <String, String>{};
      for (final url in nativeResult.urls) {
        discoveredCandidates[normalizeBaseUrl(url)] = 'Auto-discovered (DNS/LAN)';
      }

      if (discoveredCandidates.isEmpty) {
        for (final url in await _dartUdpBroadcastDiscover()) {
          discoveredCandidates[normalizeBaseUrl(url)] = 'UDP broadcast';
        }
      }

      final nativeMatch = await _probeMany(discoveredCandidates);
      if (nativeMatch != null) {
        return await _accept(nativeMatch.$1, nativeMatch.$2);
      }

      // 3. Final fallback: fast parallel TCP port-5000 scan on local /24 subnets.
      if (forceSubnetScan && nativeResult.subnets.isNotEmpty) {
        final scannedUrl = await _scanSubnetsForServer(nativeResult.subnets);
        if (scannedUrl != null) {
          return await _accept(scannedUrl, 'LAN / Hotspot scan');
        }
      }

      return null;
    } finally {
      _discovering = false;
      notifyListeners();
    }
  }

  Future<String> _accept(String url, String method) async {
    final normalized = normalizeBaseUrl(url);
    _activeUrl = normalized;
    _lastMethod = method;
    await SessionStore.saveDiscoveredServerUrl(normalized);
    notifyListeners();
    return normalized;
  }

  Future<(String, String)?> _probeMany(Map<String, String> candidates) async {
    if (candidates.isEmpty) return null;
    final completer = Completer<(String, String)?>();
    var remaining = candidates.length;

    for (final entry in candidates.entries) {
      unawaited(
        _probe(entry.key).then((ok) {
          if (ok && !completer.isCompleted) {
            completer.complete((entry.key, entry.value));
          } else {
            remaining--;
            if (remaining <= 0 && !completer.isCompleted) {
              completer.complete(null);
            }
          }
        }).catchError((_) {
          remaining--;
          if (remaining <= 0 && !completer.isCompleted) {
            completer.complete(null);
          }
        }),
      );
    }

    return completer.future;
  }

  Future<({List<String> urls, List<String> subnets})> _nativeDiscover() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('discover', {
        'port': AppConfig.defaultServerPort,
        'discoveryPort': AppConfig.defaultDiscoveryPort,
        'hostname': AppConfig.defaultMdnsHost,
        'timeoutMs': 1500,
      });
      if (raw is! Map) return (urls: const <String>[], subnets: const <String>[]);
      final urls = ((raw['urls'] as List?) ?? const [])
          .map((e) => '$e')
          .where((s) => s.isNotEmpty)
          .toList();
      final subnets = ((raw['subnets'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => '${m['ip'] ?? ''}')
          .where((ip) => ip.split('.').length == 4)
          .toList();
      return (urls: urls, subnets: subnets);
    } catch (_) {
      return (urls: const <String>[], subnets: const <String>[]);
    }
  }

  Future<List<String>> _dartUdpBroadcastDiscover() async {
    final found = <String>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final sub = sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock?.receive();
        if (dg == null) return;
        try {
          final json = jsonDecode(utf8.decode(dg.data));
          if (json is Map && json['service'] == 'kavach') {
            final port = json['port'] ?? AppConfig.defaultServerPort;
            found.add('http://${dg.address.address}:$port');
            final ip = json['ip']?.toString();
            if (ip != null && ip.isNotEmpty) found.add('http://$ip:$port');
          }
        } catch (_) {}
      });
      sock.send(
        utf8.encode('KAVACH_DISCOVER'),
        InternetAddress('255.255.255.255'),
        AppConfig.defaultDiscoveryPort,
      );
      await Future.delayed(const Duration(milliseconds: 900));
      await sub.cancel();
    } catch (_) {
    } finally {
      sock?.close();
    }
    return found.toList();
  }

  Future<String?> _scanSubnetsForServer(List<String> localIps) async {
    final prefixes = <String>{};
    final selfSet = localIps.toSet();
    for (final ip in localIps) {
      final parts = ip.split('.');
      if (parts.length == 4) {
        prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
      }
    }
    for (final prefix in prefixes) {
      final targets = <String>[
        '$prefix.1',
        for (var host = 2; host <= 254; host++) '$prefix.$host',
      ].where((ip) => !selfSet.contains(ip)).toList();

      const batchSize = 48;
      for (var i = 0; i < targets.length; i += batchSize) {
        final batch = targets.sublist(
          i,
          (i + batchSize) > targets.length ? targets.length : i + batchSize,
        );
        final openIps = await Future.wait(
          batch.map((ip) => _isPortOpen(ip, AppConfig.defaultServerPort)),
        );
        for (var j = 0; j < batch.length; j++) {
          if (!openIps[j]) continue;
          final candidate = 'http://${batch[j]}:${AppConfig.defaultServerPort}';
          if (await _probe(candidate)) return candidate;
        }
      }
    }
    return null;
  }

  static Future<bool> _isPortOpen(String ip, int port) async {
    try {
      final socket = await Socket.connect(
        ip,
        port,
        timeout: const Duration(milliseconds: 350),
      );
      await socket.close();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _defaultProbe(String baseUrl) async {
    final normalized = normalizeBaseUrl(baseUrl);
    if (normalized.isEmpty) return false;
    final client = http.Client();
    try {
      final timeout = normalized.startsWith('https://')
          ? const Duration(seconds: 30)
          : const Duration(milliseconds: 1200);
      final res = await client
          .get(Uri.parse('$normalized/api/discover'))
          .timeout(timeout);
      if (res.statusCode != 200) return false;
      final decoded = jsonDecode(res.body);
      return decoded is Map && decoded['service'] == 'kavach';
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }
}
