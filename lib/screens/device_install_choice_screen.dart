import 'package:flutter/material.dart';

/// First-run device choice. The choice is stored locally so each device
/// (PC and phone) can independently select its own installation guidance.
class DeviceInstallChoiceScreen extends StatefulWidget {
  const DeviceInstallChoiceScreen({super.key, required this.onContinue});

  final ValueChanged<String> onContinue;

  @override
  State<DeviceInstallChoiceScreen> createState() => _DeviceInstallChoiceScreenState();
}

class _DeviceInstallChoiceScreenState extends State<DeviceInstallChoiceScreen> {
  static const burgundy = Color(0xFF70243B);
  String? _choice;

  @override
  Widget build(BuildContext context) {
    final isPc = _choice == 'pc';
    return Scaffold(
      backgroundColor: const Color(0xFFFFF8EC),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Card(
                color: Colors.white,
                elevation: 5,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: burgundy, width: 1),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.devices_rounded, color: burgundy, size: 52),
                      const SizedBox(height: 16),
                      const Text(
                        'Where do you want to use Wedding Video Share?',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: burgundy,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Choose the device you are using now. We will show the right install instructions.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF6F5C59), height: 1.4),
                      ),
                      const SizedBox(height: 22),
                      _DeviceOption(
                        selected: _choice == 'pc',
                        icon: Icons.desktop_windows_rounded,
                        title: 'PC / Laptop',
                        subtitle: 'Windows, Mac or Chromebook',
                        onTap: () => setState(() => _choice = 'pc'),
                      ),
                      const SizedBox(height: 12),
                      _DeviceOption(
                        selected: _choice == 'mobile',
                        icon: Icons.phone_android_rounded,
                        title: 'Mobile',
                        subtitle: 'Android phone or iPhone',
                        onTap: () => setState(() => _choice = 'mobile'),
                      ),
                      if (_choice != null) ...[
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF8EC),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            isPc
                                ? 'On PC: open this app in Chrome or Edge, then use the Install icon in the address bar or the browser menu → Install Wedding Video Share. If Install is not offered, continue in the browser.'
                                : 'On Android: open this page in Chrome → menu → Install app or Add to Home screen. On iPhone: open in Safari → Share → Add to Home Screen. If installation is unavailable, continue in the browser.',
                            style: const TextStyle(
                              color: Color(0xFF49363D),
                              height: 1.45,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        FilledButton(
                          onPressed: () => widget.onContinue(_choice!),
                          style: FilledButton.styleFrom(
                            backgroundColor: burgundy,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                          child: const Text('Continue to Wedding Video Share'),
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        'You can use the same account and wedding workspace on both devices. Open this link separately on each device to install it there.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Color(0xFF6F5C59),
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeviceOption extends StatelessWidget {
  const _DeviceOption({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const burgundy = Color(0xFF70243B);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? burgundy : const Color(0xFFE5D8DE),
            width: selected ? 2 : 1,
          ),
          color: selected ? const Color(0xFFFFF5F7) : Colors.white,
        ),
        child: Row(
          children: [
            Icon(icon, color: burgundy, size: 30),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 3),
                  Text(subtitle, style: const TextStyle(color: Color(0xFF6F5C59), fontSize: 12)),
                ],
              ),
            ),
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? burgundy : Colors.grey,
            ),
          ],
        ),
      ),
    );
  }
}
