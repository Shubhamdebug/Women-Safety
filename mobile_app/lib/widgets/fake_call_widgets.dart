import 'package:flutter/material.dart';

/// Plain grey circle with the caller's first letter (no real phone brand look).
class CallerAvatar extends StatelessWidget {
  const CallerAvatar(this.name, {super.key, this.radius = 56});
  final String name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = name.trim();
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFF3A424C),
      child: Text(t.isEmpty ? '?' : t[0].toUpperCase(),
          style: TextStyle(
              color: Colors.white, fontSize: radius * 0.8, fontWeight: FontWeight.w600)),
    );
  }
}

/// Big round Answer / Decline / End button with a label underneath.
class RoundCallButton extends StatelessWidget {
  const RoundCallButton(
      {super.key,
      required this.icon,
      required this.color,
      required this.label,
      required this.onTap});
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          InkResponse(
            onTap: onTap,
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: Icon(icon, color: Colors.white, size: 34),
            ),
          ),
          const SizedBox(height: 10),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 15)),
        ]),
      );
}

/// Small in-call button (Mute, Speaker...). Only looks like a toggle.
class InCallToggle extends StatelessWidget {
  const InCallToggle(
      {super.key, required this.icon, required this.label, this.active = false, this.onTap});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        InkResponse(
          onTap: onTap,
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? Colors.white : const Color(0xFF2A3038),
            ),
            child: Icon(icon,
                color: active ? const Color(0xFF14181D) : Colors.white, size: 28),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13)),
      ]);
}
