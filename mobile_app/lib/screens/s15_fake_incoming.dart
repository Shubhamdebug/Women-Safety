import 'dart:async';
import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../config/routes.dart';
import '../services/fake_call_device.dart';
import '../services/fake_call_service.dart';
import '../widgets/fake_call_widgets.dart';

/// S15 Fake incoming call. Arrows: Answer -> S16, Decline / not answered -> back.
/// Opened by FakeCallService through openFakeCall(). The back button is
/// disabled, like a real incoming call: you must answer or decline.
class S15FakeIncoming extends StatefulWidget {
  const S15FakeIncoming({super.key});
  @override
  State<S15FakeIncoming> createState() => _S15State();
}

class _S15State extends State<S15FakeIncoming> {
  Timer? _missed;

  @override
  void initState() {
    super.initState();
    FakeCallDevice.I.startRinging();
    // Nobody answered: stop ringing, like a missed call.
    _missed = Timer(AppConfig.fakeCallRingTimeout, _decline);
  }

  void _answer() {
    _missed?.cancel();
    FakeCallDevice.I.stopRinging();
    FakeCallService.I.answer();
    Navigator.pushReplacementNamed(context, Routes.fakeInCall);
  }

  void _decline() {
    if (!mounted) return;
    _missed?.cancel();
    FakeCallDevice.I.stopRinging();
    FakeCallService.I.end();
    Navigator.pop(context);
  }

  @override
  void dispose() {
    _missed?.cancel();
    FakeCallDevice.I.stopRinging();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cfg = FakeCallService.I.config;
    final name = cfg?.name ?? 'Unknown';
    final number = cfg?.number ?? '';
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF14181D),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 56, 24, 48),
            child: Column(children: [
              const Text('Incoming call',
                  style: TextStyle(color: Colors.white70, fontSize: 17)),
              const SizedBox(height: 20),
              Text(name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 38, fontWeight: FontWeight.w600)),
              if (number.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(number,
                    style: const TextStyle(color: Colors.white70, fontSize: 18)),
              ],
              const Spacer(),
              CallerAvatar(name, radius: 64),
              const Spacer(),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                RoundCallButton(
                    icon: Icons.call_end,
                    color: const Color(0xFFE5484D),
                    label: 'Decline',
                    onTap: _decline),
                RoundCallButton(
                    icon: Icons.call,
                    color: const Color(0xFF2E9E5B),
                    label: 'Answer',
                    onTap: _answer),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
