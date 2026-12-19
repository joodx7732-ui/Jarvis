import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/app_localization.dart';
import '../../services/screen_automation_service.dart';
import '../../services/settings_service.dart';

/// Blocks the app until root (su) access is available.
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

  @override
  Widget build(BuildContext context) {
    final settings = SettingsService.instance;
    final theme = Theme.of(context);
    final title = rootLost
        ? context.t('রুট অ্যাক্সেস হারিয়ে ফেলেছি', 'Root access was lost')
        : context.t('এই অ্যাপের জন্য রুট আবশ্যক', 'Root access is required');
    final body = rootLost
        ? context.t(
            'রুট (su) অনুমতি প্রত্যাহার করা হয়েছে বা su আর কাজ করছে না। '
            'নিরাপত্তার কারণে সমস্ত এজেন্ট কাজ বন্ধ করে দেওয়া হয়েছে। '
            'আবার অনুমতি দিয়ে “আবার যাচাই” চাপুন।',
            'Root authorization was revoked or su stopped working. '
            'All agent features have been stopped for safety. '
            'Grant root again and tap “Check again”.',
          )
        : context.t(
            'JARVIS শুধুমাত্র root-ভিত্তিক ডিভাইসে চলে। স্ক্রিন পড়া, ট্যাপ, টাইপ, '
            'স্ক্রল, স্ক্রিনশট, ফাইল ও অ্যাপ কন্ট্রোলের জন্য su অ্যাক্সেস দরকার। '
            'Magisk, KernelSU বা Kitsune Superuser ইনস্টল করুন, '
            'অনুমতি দিয়ে নিচের বাটন দিয়ে যাচাই করুন।',
            'JARVIS runs only on rooted devices. Screen reading, taps, typing, '
            'scrolling, screenshots, file and app control need su access. '
            'Install Magisk, KernelSU or Kitsune Superuser, grant permission, '
            'then verify with the button below.',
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
