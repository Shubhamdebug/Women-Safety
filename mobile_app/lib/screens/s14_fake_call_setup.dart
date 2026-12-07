import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../config/routes.dart';
import '../config/theme.dart';
import '../services/fake_call_service.dart';
import '../services/session_store.dart';
import '../widgets/common.dart';

/// S14 Fake call setup. Arrows: Schedule -> back to S03, later S15 rings.
/// If a call is already waiting, this screen shows it with a Cancel button.
class S14FakeCallSetup extends StatefulWidget {
  const S14FakeCallSetup({super.key});
  @override
  State<S14FakeCallSetup> createState() => _S14State();
}

class _S14State extends State<S14FakeCallSetup> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(text: AppConfig.fakeCallDefaultName);
  final _number = TextEditingController();
  int _delay = 1; // index into AppConfig.fakeCallDelays

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final saved = await SessionStore.loadFakeCaller();
    if (saved == null || !mounted) return;
    _name.text = saved.$1;
    _number.text = saved.$2;
  }

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  static String _label(Duration d) =>
      d.inMinutes >= 1 ? '${d.inMinutes} min' : '${d.inSeconds} sec';

  String _clock(DateTime d) => '${fmtTime(d)}:${two(d.second)}';

  void _schedule() {
    if (!_form.currentState!.validate()) return;
    final name = _name.text.trim();
    final number = _number.text.trim();
    final delay = AppConfig.fakeCallDelays[_delay];
    final ok = FakeCallService.I.schedule(
      FakeCallConfig(name: name, number: number, delay: delay),
      openFakeCall,
    );
    if (!ok) {
      snack(context, 'A fake call is already in progress.');
      return;
    }
    SessionStore.saveFakeCaller(name, number);
    snack(context, 'Fake call from $name in ${_label(delay)}. Keep the app open.');
    Navigator.pop(context);
  }

  Widget _scheduledCard(FakeCallService svc) => AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Call scheduled',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('${svc.config!.name} will call at ${_clock(svc.ringsAt!)}.',
              style: const TextStyle(color: AppColors.muted, fontSize: 16)),
          const SizedBox(height: 14),
          OutlinedButton(onPressed: svc.cancel, child: const Text('Cancel fake call')),
        ]),
      );

  Widget _formBody() => Form(
        key: _form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 16),
            child: Text(
                'Your phone will ring like a real call, so you have a reason to leave. '
                'Keep the app open until it rings.',
                style: TextStyle(color: AppColors.muted)),
          ),
          AppField(
              label: 'Caller name',
              controller: _name,
              validator: (v) => Validators.required(v, 'Caller name')),
          AppField(
              label: 'Caller number (optional)',
              controller: _number,
              keyboard: TextInputType.phone),
          const Text('Ring in',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < AppConfig.fakeCallDelays.length; i++)
              ChoiceChip(
                label: Text(_label(AppConfig.fakeCallDelays[i])),
                selected: _delay == i,
                onSelected: (_) => setState(() => _delay = i),
              ),
          ]),
          const SizedBox(height: 28),
          FilledButton(onPressed: _schedule, child: const Text('Schedule call')),
        ]),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Fake call')),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: FakeCallService.I,
            builder: (context, _) {
              final svc = FakeCallService.I;
              return ListView(
                padding: const EdgeInsets.all(20),
                children: [svc.isScheduled ? _scheduledCard(svc) : _formBody()],
              );
            },
          ),
        ),
      );
}
