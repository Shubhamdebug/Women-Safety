import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../config/app_config.dart';
import '../config/theme.dart';
import '../services/app_state.dart';
import '../services/map_start.dart';
import '../widgets/common.dart';
import '../widgets/osm_map.dart';

/// S11 Safety Map. Works without login. Shows anonymous reports only.
/// Never shows SOS events or personal locations.
///
/// The map is not limited to one place: it can be moved anywhere. It opens on
/// the phone's location when that is known, otherwise on the first report,
/// otherwise on an overview of India.
class S11SafetyMap extends StatefulWidget {
  const S11SafetyMap({super.key});

  @override
  State<S11SafetyMap> createState() => _S11State();
}

class _S11State extends State<S11SafetyMap> {
  final _map = MapController();
  bool _ready = false;
  bool _moved = false;
  LatLng? _me;

  @override
  void initState() {
    super.initState();
    unawaited(
      MapStart.I.userLocation().then((p) {
        if (!mounted || p == null) return;
        _me = p;
        _goToMe();
      }),
    );
  }

  /// Moves once, when both the location and the map are ready, so it never
  /// fights the user who is already panning.
  void _goToMe() {
    final me = _me;
    if (me == null || !_ready || _moved) return;
    _moved = true;
    _map.move(me, AppConfig.nearbyZoom);
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final pts = AppState.I.reports
            .where((r) => r.lat != null && r.lng != null)
            .map((r) => LatLng(r.lat!, r.lng!))
            .toList();
        final center = pts.isEmpty ? AppConfig.defaultCenter : pts.first;
        final zoom = pts.isEmpty ? AppConfig.defaultZoom : AppConfig.nearbyZoom;
        return Scaffold(
          appBar: AppBar(title: const Text('Safety Map')),
          body: SafeArea(
            child: Column(children: [
              Expanded(
                child: Stack(children: [
                  OsmMap(
                    center: center,
                    zoom: zoom,
                    points: pts,
                    controller: _map,
                    onReady: () {
                      _ready = true;
                      _goToMe();
                    },
                  ),
                  if (pts.isEmpty)
                    const Positioned(
                      top: 12,
                      left: 12,
                      right: 12,
                      child: AppCard(
                        child: Text('No reports with a map location yet.',
                            style: TextStyle(color: AppColors.muted)),
                      ),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: AppCard(
                  child: Row(children: [
                    Container(
                      width: 16,
                      height: 16,
                      decoration: const BoxDecoration(
                          color: AppColors.orange, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Anonymous reports',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                        Text('Shows reports only. No SOS or personal locations are ever shown.',
                            style: TextStyle(color: AppColors.muted)),
                      ]),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}
