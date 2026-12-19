import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/app_localization.dart';
import '../../services/screen_automation_service.dart';
import '../../services/settings_service.dart';

/// Blocks the app until the accessibility service or root access is available.
class RootRequiredScreen extends StatelessWidget {
  final bool checking;
  final bool rootLost;
  final Future<void> Function() onCheck;
  final Future<void> Function() onRequestRoot;

  const RootRequiredScreen({
    super.key,
    required this.checking,
    required this.rootLost,
    required this.onCheck,
    required this.onRequestRoot,
  });

  Future<void> _openAppInfo() async {
    try {
      await ScreenAutomationService.instance.openAppInfoSettings();
    } catch (_) {}
  }

  Future<void> _openAccessibility() async {
    try {
      await ScreenAutomationService.instance.openAccessibilitySettings();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsService.instance;
    final theme = Theme.of(context);
    final title = rootLost
        ? context.t('অটোমেশন অ্যাক্সেস বন্ধ হয়ে গেছে', 'Automation access was lost')
        : context.t('স্ক্রিন কন্ট্রোল অ্যাক্সেস প্রয়োজন', 'Screen-control access required');
    final body = rootLost
        ? context.t(
            'অ্যাক্সেসিবিলিটি সার্ভিস এবং রুট (su) — দুটোই এখন পাওয়া যাচ্ছে না। '
            'নিরাপত্তার কারণে এজেন্ট কাজগুলো বন্ধ করা হয়েছে। '
            'যেকোনো একটি চালু করে “আবার যাচাই” চাপুন।',
            'Both the accessibility service and root (su) are unavailable. '
            'Agent work was stopped for safety. Enable either one and tap “Check again”.',
          )
        : context.t(
            'স্ক্রিন পড়া, ট্যাপ, টাইপ, স্ক্রল, স্ক্রিনশট ও অ্যাপ কন্ট্রোলের জন্য '
            'অ্যাক্সেসিবিলিটি সার্ভিস অথবা রুট (su) — যেকোনো একটি চালু থাকলেই যথেষ্ট। '
            'নিচের বাটন থেকে অ্যাক্সেসিবিলিটি সেটিংস খুলে JARVIS Screen Control চালু করুন, '
            'অথবা রুট অনুমতি দিন।',
            'Screen reading, taps, typing, scrolling, screenshots and app control need '
            'either the accessibility service or root (su). Open accessibility settings '
            'below and enable JARVIS Screen Control, or grant root access.',
          );

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 86,
                    height: 86,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: (rootLost ? Colors.redAccent : Colors.amber)
                          .withValues(alpha: 0.14),
                      border: Border.all(
                        color: (rootLost ? Colors.redAccent : Colors.amber)
                            .withValues(alpha: 0.55),
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      rootLost ? Icons.lock_outline : Icons.developer_mode_rounded,
                      size: 42,
                      color: rootLost ? Colors.redAccent : Colors.amber,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    body,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 28),
                  SegmentedButton<AppLanguage>(
                    segments: [
                      ButtonSegment(
                        value: AppLanguage.bengali,
                        label: Text(context.t('বাংলা', 'Bangla')),
                        icon: const Icon(Icons.translate_rounded, size: 16),
                      ),
                      ButtonSegment(
                        value: AppLanguage.english,
                        label: Text(context.t('ইংরেজি', 'English')),
                        icon: const Icon(Icons.language_rounded, size: 16),
                      ),
                    ],
                    selected: {settings.language},
                    onSelectionChanged: (value) async {
                      await settings.setLanguage(value.first);
                    },
                  ),
                  const SizedBox(height: 24),
                  if (checking)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 14),
                          Text(
                            context.t(
                              'অটোমেশন অ্যাক্সেস যাচাই হচ্ছে…',
                              'Checking automation access…',
                            ),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: FilledButton.icon(
                        onPressed: _openAccessibility,
                        icon: const Icon(Icons.accessibility_new_rounded),
                        label: Text(context.t(
                          'অ্যাক্সেসিবিলিটি সেটিংস খুলুন',
                          'Open accessibility settings',
                        )),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: OutlinedButton.icon(
                        onPressed: () => unawaited(onRequestRoot()),
                        icon: const Icon(Icons.developer_mode_rounded),
                        label: Text(context.t(
                          'রুট অনুমতি চান',
                          'Request root access',
                        )),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: OutlinedButton.icon(
                        onPressed: () => unawaited(onCheck()),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(context.t(
                          'আবার যাচাই করুন',
                          'Check again',
                        )),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: _openAppInfo,
                      icon: const Icon(Icons.info_outline_rounded),
                      label: Text(context.t(
                        'অ্যাপ ইনফো খুলুন',
                        'Open app info',
                      )),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
