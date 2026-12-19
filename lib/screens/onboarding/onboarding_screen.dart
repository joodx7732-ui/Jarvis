import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../services/app_localization.dart';
import '../../services/screen_automation_service.dart';
import '../../services/settings_service.dart';
import '../../theme/app_theme.dart';

/// Multi-page first-run guide: welcome, root access setup, Gemini API key
/// setup and runtime permissions. Bangla-first.
class OnboardingScreen extends StatefulWidget {
  final VoidCallback onFinished;
  const OnboardingScreen({super.key, required this.onFinished});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {
  final _pageController = PageController();
  final _automation = ScreenAutomationService.instance;
  final _settings = SettingsService.instance;
  final _apiKeyController = TextEditingController();

  int _page = 0;
  bool _serviceEnabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _apiKeyController.text = _settings.apiKey;
    _refreshServiceState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshServiceState();
  }

  Future<void> _refreshServiceState() async {
    final enabled = await _automation.isAutomationReady();
    if (mounted) setState(() => _serviceEnabled = enabled);
  }

  void _next() {
    if (_page < 3) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      _finish();
    }
  }

  Future<void> _finish() async {
    await _settings.setOnboardingComplete(true);
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
              child: Row(
                children: [
                  ...List.generate(
                    4,
                    (i) => Expanded(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        height: 4,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: i <= _page
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outline
                                  .withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  _welcomePage(theme),
                  _rootPage(theme),
                  _aiPage(theme),
                  _permissionsPage(theme),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Row(
                children: [
                  if (_page > 0)
                    TextButton(
                      onPressed: () => _pageController.previousPage(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                      ),
                      child: Text(context.t('পেছনে', 'Back')),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _next,
                    child: Text(_page == 3
                        ? context.t('শুরু করুন', 'Get started')
                        : context.t('পরবর্তী', 'Next')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
  Widget _pageShell(ThemeData theme,
      {required IconData icon,
      required String title,
      required String subtitle,
      required List<Widget> children}) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, size: 32, color: theme.colorScheme.primary),
          ),
          const SizedBox(height: 20),
          Text(title,
              style: theme.textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5)),
          const SizedBox(height: 8),
          Text(subtitle,
              style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant, height: 1.5)),
          const SizedBox(height: 24),
          ...children,
        ],
      ),
    );
  }

  Widget _welcomePage(ThemeData theme) {
    return _pageShell(
      theme,
      icon: Icons.shield_outlined,
      title: context.t('J.A.R.V.I.S.-এর সাথে পরিচয়', 'Meet J.A.R.V.I.S.'),
      subtitle: context.t(
        'আপনার পরবর্তী প্রজন্মের স্বায়ত্তশাসিত AI সঙ্গী ও ফোন সহ-চালক। '
        'কণ্ঠ-নির্ভর বুদ্ধিমত্তা, এয়ার জেসচার, লাইভ চার্জিং টেলিমেট্রি '
        'এবং রুট-ভিত্তিক ডিভাইস অটোমেশন।',
        'Your next-generation autonomous AI companion and phone co-pilot. '
        'Voice intelligence, air gestures, live charging telemetry '
        'and root-based device automation.',
      ),
      children: [
        Row(
          children: [
            Text(context.t('ভাষা: ', 'Language: '),
                style: theme.textTheme.bodySmall),
            SegmentedButton<AppLanguage>(
              segments: [
                ButtonSegment(
                    value: AppLanguage.bengali,
                    label: Text(context.t('বাংলা', 'Bangla'))),
                ButtonSegment(
                    value: AppLanguage.english,
                    label: Text(context.t('ইংরেজি', 'English'))),
              ],
              selected: {_settings.language},
              onSelectionChanged: (value) async {
                await _settings.setLanguage(value.first);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        _featureRow(
          theme,
          Icons.record_voice_over_rounded,
          context.t('হ্যান্ডস-ফ্রি ভয়েস বুদ্ধিমত্তা', 'Hands-free voice intelligence'),
          context.t(
            'বাংলা বা ইংরেজি নিউরাল ভয়েসে স্বাভাবিকভাবে কথা বলুন, দৈনিক ক্যালেন্ডার ও এজেন্ডা ব্রিফিং শুনুন এবং ফোনের কাজ করান।',
            'Talk naturally in Bangla or English neural voice, hear daily calendar and agenda briefings, and run phone tasks.',
          ),
        ),
        _featureRow(
          theme,
          Icons.pan_tool_rounded,
          context.t('জিরো-টাচ এয়ার জেসচার', 'Zero-touch air gestures'),
          context.t(
            'হাত নাড়িয়ে গান স্কিপ, হোভার করে প্লে/পজ, বা ডাবল-ওয়েভে স্ক্রিনশট নিন।',
            'Wave to skip tracks, hover to play/pause, or double-wave for a screenshot.',
          ),
        ),
        _featureRow(
          theme,
          Icons.view_in_ar_rounded,
          context.t('ডুয়াল 3D হলোগ্রাম HUD', 'Dual 3D hologram HUD'),
          context.t(
            'ঘূর্ণায়মান Arc Reactor কোর ও 3D Iron Man হলোগ্রাম স্যুটের মধ্যে বদল করুন — রঙও প্রতিক্রিয়াশীল।',
            'Switch between a rotating Arc Reactor core and a 3D Iron Man hologram suit with reactive colors.',
          ),
        ),
        _featureRow(
          theme,
          Icons.security_rounded,
          context.t('সাইবার ডিফেন্স ও সেন্ট্রি মোড', 'Cyber defence & sentry mode'),
          context.t(
            'অ্যান্টি-থেফট সাইরেন, Code Black ইমার্জেন্সি লকআউট, Wi-Fi ডিভাইস অডিট ও এয়ারস্পেস রাডার।',
            'Anti-theft siren, Code Black emergency lockout, Wi-Fi device audit and airspace radar.',
          ),
        ),
        _featureRow(
          theme,
          Icons.translate_rounded,
          context.t('পলিগ্লট অনুবাদক ও অপটিক্যাল সলভার',
              'Polyglot translator & optical solver'),
          context.t(
            '১৪+ ভাষায় রিয়েল-টাইম অনুবাদ এবং ক্যামেরা HUD-এ সমীকরণ, কোড ও বিলের সমাধান।',
            'Real-time translation in 14+ languages and camera-HUD solving for equations, code and bills.',
          ),
        ),
      ],
    );
  }

  Widget _featureRow(
      ThemeData theme, IconData icon, String title, String body) {
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.black.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.20),
          width: 1.0,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 20, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _rootPage(ThemeData theme) {
    return _pageShell(
      theme,
      icon: Icons.developer_mode_rounded,
      title: context.t('স্ক্রিন কন্ট্রোল চালু করুন', 'Enable screen control'),
      subtitle: context.t(
        'স্ক্রিন পড়া, ট্যাপ, টাইপ, স্ক্রল ও স্ক্রিনশটের জন্য অ্যাক্সেসিবিলিটি '
        'সার্ভিস অথবা রুট (su) — যেকোনো একটি চালু থাকলেই চলবে।',
        'Screen reading, taps, typing, scrolling and screenshots work with either '
        'the accessibility service or root (su) enabled.',
      ),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  _serviceEnabled
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color:
                      _serviceEnabled ? AppTheme.success : AppTheme.danger,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _serviceEnabled
                        ? context.t('অটোমেশন অ্যাক্সেস সক্রিয়', 'Automation access active')
                        : context.t('অ্যাক্সেসিবিলিটি বা রুট নেই', 'No accessibility or root'),
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: context.t('আবার যাচাই', 'Check again'),
                  onPressed: _refreshServiceState,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () async {
            await _automation.openAccessibilitySettings();
          },
          icon: const Icon(Icons.accessibility_new_rounded),
          label: Text(context.t(
              'অ্যাক্সেসিবিলিটি সার্ভিস চালু করুন', 'Enable accessibility service')),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () async {
            await _automation.requestRootAccess();
            await _refreshServiceState();
          },
          icon: const Icon(Icons.developer_mode_rounded),
          label: Text(context.t('রুট অনুমতি চান', 'Request root access')),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => _automation.openAppInfoSettings(),
          icon: const Icon(Icons.info_outline),
          label: Text(context.t('অ্যাপ ইনফো খুলুন', 'Open app info')),
        ),
        const SizedBox(height: 16),
        Text(
          context.t(
            'সেটিংস খুলে JARVIS Screen Control সার্ভিস চালু করুন, অথবা root (su) অনুমতি দিন। '
            'যেকোনো একটি সক্রিয় থাকলেই অ্যাপ ও স্ক্রিন কন্ট্রোল চলবে।',
            'Open settings and enable the JARVIS Screen Control service, or grant root (su). '
            'Either one is enough for the app and screen control.'),
          style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant, height: 1.5),
        ),
      ],
    );
  }
  Widget _aiPage(ThemeData theme) {
    return _pageShell(
      theme,
      icon: Icons.key_outlined,
      title: context.t('Gemini API কী যোগ করুন', 'Add a Gemini API key'),
      subtitle: context.t(
        'সব AI ফিচার Google Gemini ব্যবহার করে। আপনার নিজের API কী '
        'নিচে দিন — এটি Android Keystore-এ এনক্রিপ্ট করে সংরক্ষিত থাকবে।',
        'All AI features use Google Gemini. Add your own API key below — '
        'it is encrypted in Android Keystore.',
      ),
      children: [
        TextField(
          controller: _apiKeyController,
          obscureText: true,
          onChanged: (v) async {
            await _settings.setApiKey(v);
            if (mounted) setState(() {});
          },
          decoration: InputDecoration(
            labelText: context.t('Gemini API কী', 'Gemini API key'),
            hintText: 'AIza…',
            prefixIcon: const Icon(Icons.vpn_key_outlined),
          ),
        ),
        if (_settings.hasApiKey && !_settings.isApiKeyPersisted) ...[
          const SizedBox(height: 8),
          Text(
            context.t(
              'নিরাপদ স্টোরেজে কী সংরক্ষণ করা যায়নি। পরে Settings → Gemini থেকে আবার চেষ্টা করুন।',
              'The key could not be saved to secure storage. Retry later in Settings → Gemini.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: Colors.amberAccent,
              height: 1.4,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          context.t(
            'aistudio.google.com/apikey থেকে বিনামূল্যে কী তৈরি করুন। '
            'পরে সেটিংস → Gemini থেকে মডেল বদলাতে পারবেন '
            '(ডিফল্ট: ${SettingsService.defaultGeminiModel})। এখানে কী না দিলেও '
            'পরে সেটিংস থেকে যোগ করা যাবে।',
            'Create a free key at aistudio.google.com/apikey. '
            'You can change the model later in Settings → Gemini '
            '(default: ${SettingsService.defaultGeminiModel}). You may skip this now.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant, height: 1.5),
        ),
      ],
    );
  }

  Widget _permissionsPage(ThemeData theme) {
    return _pageShell(
      theme,
      icon: Icons.verified_user_outlined,
      title: context.t('ঐচ্ছিক অনুমতি', 'Optional permissions'),
      subtitle: context.t(
        'ভয়েস কমান্ড, ভাসমান বাবল, নোটিফিকেশন ও কনট্যাক্ট খোঁজার জন্য দরকার। '
        'যা দরকার নেই তা এড়িয়ে যেতে পারেন।',
        'Needed for voice commands, the floating bubble, notifications and contact lookup. '
        'Skip anything you do not need.',
      ),
      children: [
        _permissionTile(
          theme,
          icon: Icons.mic_none,
          title: context.t('মাইক্রোফোন', 'Microphone'),
          subtitle: context.t('টাইপ না করে মুখে বলে কাজ দিন',
              'Run tasks by voice instead of typing'),
          onTap: () async {
          await Permission.microphone.request();
        },
        ),
        _permissionTile(
          theme,
          icon: Icons.notifications_none,
          title: context.t('নোটিফিকেশন', 'Notifications'),
          subtitle: context.t('কাজের অগ্রগতি ও শেষের অ্যালার্ট',
              'Task progress and completion alerts'),
          onTap: () async {
            await Permission.notification.request();
          },
        ),
        _permissionTile(
          theme,
          icon: Icons.contacts_outlined,
          title: context.t('কনট্যাক্ট', 'Contacts'),
          subtitle: context.t('“মাকে কল করো” জাতীয় কমান্ড',
              'Commands like “call Mum”'),
          onTap: () async {
            await Permission.contacts.request();
          },
        ),
        _permissionTile(
          theme,
          icon: Icons.bubble_chart_outlined,
          title: context.t('ভাসমান বাবল', 'Floating bubble'),
          subtitle: context.t('অন্য অ্যাপ ব্যবহারের সময়ও এজেন্ট নিয়ন্ত্রণ করুন',
              'Control the agent while using other apps'),
          onTap: () async {
            await FlutterOverlayWindow.requestPermission();
          },
        ),
      ],
    );
  }

  Widget _permissionTile(ThemeData theme,
      {required IconData icon,
      required String title,
      required String subtitle,
      required Future<void> Function() onTap}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Icon(icon, color: theme.colorScheme.primary),
        title: Text(title,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          try {
            await onTap();
          } catch (_) {}
        },
      ),
    );
  }
}
