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

/// S12 Anonymous Report. Works without login. No name or phone is attached.
class S12Report extends StatefulWidget {
  const S12Report({super.key});
  @override
  State<S12Report> createState() => _S12State();
}

class _S12State extends State<S12Report> {
  static final categories = AppState.reportCategories.keys.toList();
  final _key = GlobalKey<FormState>();
  final _location = TextEditingController();
  final _desc = TextEditingController();
  String? _cat;
  DateTime _date = DateTime.now();
  TimeOfDay _time = TimeOfDay.now();
  LatLng? _point;
  bool _busy = false;
  final _map = MapController();
  bool _mapReady = false;
  bool _movedToMe = false;
  LatLng? _me;

  @override
  void initState() {
    super.initState();
    // Open the map where the user is, so marking the spot is one tap, not a
    // search across the whole country. Never asks for permission.
    unawaited(
      MapStart.I.userLocation().then((p) {
        if (!mounted || p == null) return;
        _me = p;
        _goToMe();
      }),
    );
  }

  void _goToMe() {
    final me = _me;
    if (me == null || !_mapReady || _movedToMe || _point != null) return;
    _movedToMe = true;
    _map.move(me, AppConfig.nearbyZoom);
  }

  @override
  void dispose() {
    _map.dispose();
    _location.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now(),
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time);
    if (t != null) setState(() => _time = t);
  }

  Future<void> _submit() async {
    if (_busy || !_key.currentState!.validate()) return;
    // The backend needs coordinates, so the map point is required.
    final point = _point;
    if (point == null) return snack(context, 'Tap the map to mark the spot.');
    setState(() => _busy = true);
    final when = DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);
    final err = await AppState.I.submitReport(
        _cat!, _location.text.trim(), _desc.text.trim(), when, point.latitude, point.longitude);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) return snack(context, err); // stay on the form so nothing typed is lost
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Report sent'),
        content: const Text(
            'Thank you. Nothing identifying you was attached: no name, phone number or login.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Report')),
        body: SafeArea(
          child: Form(
            key: _key,
            child: ListView(padding: const EdgeInsets.all(24), children: [
              const AppCard(
                child: Row(children: [
                  Icon(Icons.visibility_off_outlined, color: AppColors.teal),
                  SizedBox(width: 12),
                  Expanded(child: Text('Anonymous: your name and phone number are not attached.')),
                ]),
              ),
              const FieldLabel('Incident category'),
              DropdownButtonFormField<String>(
                value: _cat,
                hint: const Text('Choose a category'),
                items: categories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                onChanged: (v) => setState(() => _cat = v),
                validator: (v) => v == null ? 'Choose a category' : null,
              ),
              const SizedBox(height: 18),
              AppField(
                  label: 'Location (e.g. Library back gate)',
                  controller: _location,
                  validator: (v) => Validators.required(v, 'Location')),
              const FieldLabel('Tap the map to mark the spot'),
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: 220,
                  child: OsmMap(
                    center: _point ?? AppConfig.defaultCenter,
                    zoom: AppConfig.defaultZoom,
                    points: _point == null ? const [] : [_point!],
                    controller: _map,
                    onReady: () {
                      _mapReady = true;
                      _goToMe();
                    },
                    onTap: (p) => setState(() => _point = p),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const FieldLabel('Date and time of incident'),
              Row(children: [
                Expanded(
                    child: OutlinedButton(
                        onPressed: _pickDate, child: Text(fmtDate(_date)))),
                const SizedBox(width: 12),
                Expanded(
                    child: OutlinedButton(
                        onPressed: _pickTime, child: Text(_time.format(context)))),
              ]),
              const SizedBox(height: 18),
              AppField(label: 'Description (optional)', controller: _desc, maxLines: 4),
              FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? 'Sending...' : 'Submit report')),
            ]),
          ),
        ),
      );
}
