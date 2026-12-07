import 'package:flutter/material.dart';

import '../config/theme.dart';
import '../services/server_discovery.dart';

Future<void> showServerSettingsDialog(BuildContext context) async {
  await ServerDiscovery.I.ensureInitialized();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => const _ServerSettingsDialog(),
  );
}

class _ServerSettingsDialog extends StatefulWidget {
  const _ServerSettingsDialog();

  @override
  State<_ServerSettingsDialog> createState() => _ServerSettingsDialogState();
}

class _ServerSettingsDialogState extends State<_ServerSettingsDialog> {
  late final TextEditingController _urlController =
      TextEditingController(text: ServerDiscovery.I.customUrl ?? '');
  bool _busy = false;
  String? _status;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _autoDetect() async {
    setState(() {
      _busy = true;
      _status = 'Searching Wi-Fi / hotspot for kavach.local...';
    });
    _urlController.clear();
    final found = await ServerDiscovery.I.setCustomUrl(null);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = found != null
          ? 'Connected to $found (${ServerDiscovery.I.lastMethod})'
          : 'No server found on this network. Make sure backend is running on the same Wi-Fi or hotspot.';
    });
  }

  Future<void> _saveCustom() async {
    setState(() {
      _busy = true;
      _status = 'Checking server...';
    });
    final entered = _urlController.text.trim();
    final found = await ServerDiscovery.I.setCustomUrl(entered);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (entered.isEmpty) {
        _status = found != null
            ? 'Auto-detected $found'
            : 'Auto-discovery enabled (server offline right now)';
      } else {
        _status = found != null
            ? 'Saved and verified $found'
            : 'Saved, but server did not answer at ${ServerDiscovery.I.activeUrl}';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ServerDiscovery.I,
      builder: (context, _) {
        final d = ServerDiscovery.I;
        return AlertDialog(
          title: const Text('Server connection'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Active: ${d.activeUrl}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  'Mode: ${d.lastMethod}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _urlController,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: 'Custom DNS / URL (optional)',
                    hintText: 'Leave blank for auto (kavach.local)',
                  ),
                  keyboardType: TextInputType.url,
                ),
                if (_status != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _status!,
                    style: const TextStyle(fontSize: 13, color: AppColors.muted),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _busy ? null : _autoDetect,
              child: const Text('Auto-detect'),
            ),
            TextButton(
              onPressed: _busy ? null : () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: _busy ? null : _saveCustom,
              style: FilledButton.styleFrom(minimumSize: const Size(88, 42)),
              child: Text(_busy ? '...' : 'Save'),
            ),
          ],
        );
      },
    );
  }
}

/// Small tappable pill showing the currently resolved server address.
class ServerStatusChip extends StatelessWidget {
  const ServerStatusChip({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ServerDiscovery.I,
      builder: (context, _) {
        final d = ServerDiscovery.I;
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => showServerSettingsDialog(context),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.border),
              color: Colors.white,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  d.discovering ? Icons.sync : Icons.dns_outlined,
                  size: 16,
                  color: AppColors.muted,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    d.discovering
                        ? 'Finding server...'
                        : d.activeUrl.replaceFirst(RegExp(r'^https?://'), ''),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: AppColors.muted),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
