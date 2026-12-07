import 'dart:async';
import 'package:flutter/material.dart';
import '../services/fake_call_device.dart';
import '../services/fake_call_service.dart';
import '../widgets/common.dart';
import '../widgets/fake_call_widgets.dart';

/// S16 Fake call in progress. Arrow: End -> back to where the user was.
/// The buttons only look like a real call screen; Mute and Speaker just toggle
/// their highlight. The back button is disabled so the call is ended with End.
class S16FakeInCall extends StatefulWidget {
  const S16FakeInCall({super.key});
  @override
  State<S16FakeInCall> createState() => _S16State();
}

class _S16State extends State<S16FakeInCall> {
  Timer? _tick;
  bool _mute = false, _speaker = false;

  @override
  void initState() {
    super.initState();
    FakeCallDevice.I.keepScreenOn(true);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _end() {
    FakeCallService.I.end();
    Navigator.pop(context);
  }

  @override
  void dispose() {
    _tick?.cancel();
    FakeCallDevice.I.keepScreenOn(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cfg = FakeCallService.I.config;
    final name = cfg?.name ?? 'Unknown';
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF14181D),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 56, 24, 40),
            child: Column(children: [
              CallerAvatar(name, radius: 44),
              const SizedBox(height: 18),
              Text(name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 32, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(fmtDuration(FakeCallService.I.talkTime),
                  style: const TextStyle(color: Colors.white70, fontSize: 18)),
              const Spacer(),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                InCallToggle(
                    icon: _mute ? Icons.mic_off : Icons.mic,
                    label: 'Mute',
                    active: _mute,
                    onTap: () => setState(() => _mute = !_mute)),
                const InCallToggle(icon: Icons.dialpad, label: 'Keypad'),
                InCallToggle(
                    icon: Icons.volume_up,
                    label: 'Speaker',
                    active: _speaker,
                    onTap: () => setState(() => _speaker = !_speaker)),
              ]),
              const SizedBox(height: 28),
              const Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                InCallToggle(icon: Icons.person_add_alt, label: 'Add call'),
                InCallToggle(icon: Icons.videocam_outlined, label: 'Video'),
                InCallToggle(icon: Icons.contacts_outlined, label: 'Contacts'),
              ]),
              const Spacer(),
              RoundCallButton(
                  icon: Icons.call_end,
                  color: const Color(0xFFE5484D),
                  label: 'End',
                  onTap: _end),
            ]),
          ),
        ),
      ),
    );
  }
}
