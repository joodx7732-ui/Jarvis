import 'dart:ui';
import 'package:flutter/material.dart';

import '../../services/app_localization.dart';
import '../../services/jarvis_debug_log_service.dart';
import '../../services/personality_service.dart';
import '../../services/settings_service.dart';
import '../../services/telegram_service.dart';
import '../../widgets/glass_widgets.dart';
import 'gemini_settings_screen.dart';
import 'jarvis_settings_screen.dart';
import 'permissions_screen.dart';

/// Liquid Glass সেটিংস স্ক্রিন — বাংলা প্রাথমিক ভাষা।
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _settings = SettingsService.instance;
  final _telegram = TelegramService.instance;

  late final TextEditingController _tokenController;
  late final TextEditingController _chatsController;

  bool _obscureToken = true;

  @override
  void initState() {
    super.initState();
    _tokenController = TextEditingController(text: _settings.telegramToken);
    _chatsController =
        TextEditingController(text: _settings.telegramAllowedChats.join(', '));

    PersonalityService.instance.init().then((_) {
      if (mounted) setState(() {});
    });

    _tokenController.addListener(_onTelegramFieldChanged);
    _chatsController.addListener(_onTelegramFieldChanged);
    _settings.addListener(_onSettingsChanged);
    _telegram.addListener(_onTelegramChanged);
    PersonalityService.instance.addListener(_onServiceChanged);
  }

  @override
  void dispose() {
    _settings.removeListener(_onSettingsChanged);
    _telegram.removeListener(_onTelegramChanged);
    PersonalityService.instance.removeListener(_onServiceChanged);
    _tokenController.removeListener(_onTelegramFieldChanged);
    _chatsController.removeListener(_onTelegramFieldChanged);
    _tokenController.dispose();
    _chatsController.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  void _onTelegramChanged() {
    if (mounted) setState(() {});
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  void _onTelegramFieldChanged() {
    if (mounted) setState(() {});
  }

  bool get _telegramDirty =>
      _tokenController.text.trim() != _settings.telegramToken ||
      _chatsController.text.trim() != _settings.telegramAllowedChats.join(', ');

  Future<void> _saveTelegramSettings() async {
    await _settings.setTelegramToken(_tokenController.text.trim());
    await _settings.setTelegramAllowedChats(
      _chatsController.text
          .split(RegExp(r'[,\s]+'))
          .where((s) => s.isNotEmpty)
          .toList(),
    );
    if (_settings.telegramEnabled) {
      await _telegram.restart();
    }
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(Icons.check_circle_outline, color: Colors.greenAccent, size: 20),
              SizedBox(width: 10),
              Text(context.t('টেলিগ্রাম সেটিংস সংরক্ষিত ও পুনরায় লোড হয়েছে',
                  'Telegram settings saved and reloaded')),
            ],
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          context.t('সেটিংস', 'Settings'),
          style: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.3),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0x60090E17)
                  : const Color(0x60F1F5F9),
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned(
            top: 40,
            right: -40,
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF6366F1).withValues(alpha: 0.12),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 100,
            left: -50,
            child: Container(
              width: 280,
              height: 280,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF00E5FF).withValues(alpha: 0.08),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                _sectionHeader(
                  icon: Icons.language_rounded,
                  title: context.t('ভাষা', 'Language'),
                  color: Colors.tealAccent,
                ),
                _languageCard(),
                const SizedBox(height: 22),

                _sectionHeader(
                  icon: Icons.psychology_rounded,
                  title: context.t('AI ইঞ্জিন — Gemini', 'AI engine — Gemini'),
                  color: const Color(0xFF818CF8),
                ),
                _geminiCard(),
                const SizedBox(height: 22),

                _sectionHeader(
                  icon: Icons.bug_report_rounded,
                  title: context.t('ডিবাগ লগ', 'Debug log'),
                  color: Colors.amberAccent,
                ),
                _debugLogCard(),
                const SizedBox(height: 22),

                _sectionHeader(
                  icon: Icons.shield_rounded,
                  title: context.t('স্বায়ত্তশাসিত J.A.R.V.I.S. কোর', 'Autonomous J.A.R.V.I.S. core'),
                  color: const Color(0xFF00E5FF),
                ),
                _jarvisCard(),
                const SizedBox(height: 22),

                _sectionHeader(
                  icon: Icons.security_rounded,
                  title: context.t('পারমিশন ও ইনবক্স', 'Permissions & inbox'),
                  color: const Color(0xFF38BDF8),
                ),
                _permissionsCard(),
                const SizedBox(height: 22),

                _sectionHeader(
                  icon: Icons.smart_toy_rounded,
                  title: context.t('ডিভাইস অটোমেশন এজেন্ট', 'Device automation agent'),
                  color: const Color(0xFFA78BFA),
                ),
                _agentCard(),
                const SizedBox(height: 22),

                _sectionHeader(
                  icon: Icons.send_rounded,
                  title: context.t('টেলিগ্রাম রিমোট ব্রিজ', 'Telegram remote bridge'),
                  color: const Color(0xFF0EA5E9),
                ),
                _telegramCard(),
                const SizedBox(height: 22),

                _sectionHeader(
                  icon: Icons.palette_outlined,
                  title: context.t('অ্যাপিয়ারেন্স ও থিম', 'Appearance & theme'),
                  color: const Color(0xFFF472B6),
                ),
                _appearanceCard(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _debugLogCard() {
    final theme = Theme.of(context);
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.15),
          child: Icon(
            Icons.bug_report_rounded,
            size: 18,
            color: theme.colorScheme.primary,
          ),
        ),
        title: Text(context.t('Gemini ও root কমান্ড লগ', 'Gemini & root command log')),
        subtitle: Text(context.t(
          'finishReason, টোকেন, intent ও root exit/output — সব মাস্ক করে দেখুন।',
          'View masked finishReason, tokens, intent and root exit/output.',
        )),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
        onTap: _showDebugLog,
      ),
    );
  }

  Future<void> _showDebugLog() async {
    final log = JarvisDebugLogService.instance;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.bug_report_rounded, size: 18),
            const SizedBox(width: 8),
            Text(context.t('ডিবাগ লগ', 'Debug log')),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: 420,
          child: AnimatedBuilder(
            animation: log,
            builder: (context, _) {
              final entries = log.entries;
              if (entries.isEmpty) {
                return Center(
                  child: Text(context.t(
                    'এখনো কোনো লগ নেই।',
                    'No log entries yet.',
                  )),
                );
              }
              return ListView.separated(
                itemCount: entries.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  return ListTile(
                    dense: true,
                    title: Text(
                      '${entry.formattedTime}  ${entry.kind}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    subtitle: Text(
                      entry.summary,
                      style: const TextStyle(fontSize: 10.5),
                    ),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: log.clear,
            child: Text(context.t('মুছে ফেলুন', 'Clear')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(context.t('বন্ধ', 'Close')),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader({
    required IconData icon,
    required String title,
    required Color color,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 8),
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _geminiCard() {
    final hasKey = _settings.hasApiKey;
    final persisted = _settings.isApiKeyPersisted;
    return GlassCard(
      borderRadius: 22,
      padding: EdgeInsets.zero,
      borderColor: const Color(0xFF818CF8).withValues(alpha: 0.35),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          Navigator.of(context)
              .push(
                MaterialPageRoute(builder: (_) => const GeminiSettingsScreen()),
              )
              .then((_) => setState(() {}));
        },
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: const Color(0xFF818CF8).withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFF818CF8).withValues(alpha: 0.5),
                      ),
                    ),
                    child: const Icon(
                      Icons.auto_awesome_rounded,
                      color: Color(0xFF818CF8),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.t('Google Gemini কনফিগারেশন',
                              'Google Gemini configuration'),
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          persisted
                              ? context.t(
                                  'API কী সংরক্ষিত আছে — ট্যাপ করে মডেল ও কী বদলান',
                                  'API key saved — tap to change the key or model')
                              : (hasKey
                                  ? context.t(
                                      'API কী শুধু এই সেশনে আছে — সংরক্ষণ করতে ট্যাপ করুন',
                                      'API key is session-only — tap to save it')
                                  : context.t(
                                      'API কী যোগ করুন — সব AI ফিচার Gemini ব্যবহার করে',
                                      'Add an API key — all AI features use Gemini')),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 16,
                    color: Color(0xFF818CF8),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  GlassPill(
                    icon: Icon(
                      persisted
                          ? Icons.verified_user_rounded
                          : (hasKey
                              ? Icons.warning_amber_rounded
                              : Icons.key_off_rounded),
                      size: 13,
                      color: persisted ? Colors.greenAccent : Colors.amberAccent,
                    ),
                    label: persisted
                        ? context.t('কী সংরক্ষিত', 'Key saved')
                        : (hasKey
                            ? context.t('সংরক্ষিত নয়', 'Not saved')
                            : context.t('কী নেই', 'No key')),
                    color: persisted ? Colors.greenAccent : Colors.amberAccent,
                  ),
                  GlassPill(
                    icon: const Icon(Icons.memory_rounded,
                        size: 13, color: Color(0xFF818CF8)),
                    label: _settings.geminiModel,
                    color: const Color(0xFF818CF8),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _jarvisCard() {
    final theme = Theme.of(context);
    final isAlwaysOn = _settings.jarvisAlwaysOn;
    final persona = PersonalityService.instance.archetype.name.toUpperCase();
    final voice = _settings.jarvisNeuralVoice.split('-').length > 2
        ? _settings.jarvisNeuralVoice.split('-')[2].replaceAll('Neural', '')
        : 'Nabanita';

    return GlassCard(
      borderRadius: 22,
      padding: EdgeInsets.zero,
      borderColor: const Color(0xFF00E5FF).withValues(alpha: 0.35),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          Navigator.of(context)
              .push(
                MaterialPageRoute(builder: (_) => const JarvisSettingsScreen()),
              )
              .then((_) => setState(() {}));
        },
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        colors: [
                          const Color(0xFF00E5FF).withValues(alpha: 0.35),
                          const Color(0xFF00E5FF).withValues(alpha: 0.08),
                        ],
                      ),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFF00E5FF).withValues(alpha: 0.7),
                        width: 1.5,
                      ),
                    ),
                    child: const Icon(
                      Icons.shield_outlined,
                      color: Color(0xFF00E5FF),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'J.A.R.V.I.S.',
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.4,
                                fontFamily: 'monospace',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: isAlwaysOn
                                    ? const Color(0xFF00E5FF).withValues(alpha: 0.18)
                                    : theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: isAlwaysOn
                                      ? const Color(0xFF00E5FF).withValues(alpha: 0.6)
                                      : theme.colorScheme.outline.withValues(alpha: 0.3),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                isAlwaysOn
                                    ? context.t('সর্বদা সক্রিয়', 'Always on')
                                    : context.t('স্ট্যান্ডবাই', 'Standby'),
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.8,
                                  color: isAlwaysOn
                                      ? const Color(0xFF00E5FF)
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          context.t('সর্বদা-শ্রবণ, নিউরাল ভয়েস, পার্সোনালিটি, ওয়ার্কফ্লো ও মেমোরি',
                            'Always-on listening, neural voice, personality, workflows and memory'),
                          style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 16,
                    color: Color(0xFF00E5FF),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  GlassPill(
                    icon: const Icon(Icons.mic_rounded,
                        size: 13, color: Color(0xFF00E5FF)),
                    label: isAlwaysOn
                        ? context.t('হ্যান্ডস-ফ্রি', 'Hands-free')
                        : context.t('ট্যাপ করে বলুন', 'Tap to talk'),
                    color: const Color(0xFF00E5FF),
                  ),
                  GlassPill(
                    icon: const Icon(Icons.record_voice_over_rounded,
                        size: 13, color: Color(0xFFFFD700)),
                    label: context.t('$voice ভয়েস', '$voice voice'),
                    color: const Color(0xFFFFD700),
                  ),
                  GlassPill(
                    icon: const Icon(Icons.psychology_outlined,
                        size: 13, color: Color(0xFFBA68C8)),
                    label: context.t('$persona টোন', '$persona tone'),
                    color: const Color(0xFFBA68C8),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _permissionsCard() {
    return GlassCard(
      borderRadius: 22,
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const PermissionsScreen()),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: const Color(0xFF38BDF8).withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFF38BDF8).withValues(alpha: 0.4),
                      ),
                    ),
                    child: const Icon(
                      Icons.lock_open_rounded,
                      color: Color(0xFF38BDF8),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.t('অ্যাপ পারমিশন ও ইনবক্স',
                              'App permissions & inbox'),
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          context.t('মাইক, এসএমএস, ইমেইল ইনবক্স ও রুট অ্যাক্সেস',
                              'Mic, SMS, email inbox and root access'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 16,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurfaceVariant
                        .withValues(alpha: 0.6),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  GlassPill(
                    icon: Icon(Icons.sms_outlined, size: 13, color: Colors.blueAccent),
                    label: context.t('এসএমএস', 'SMS'),
                    color: Colors.blueAccent,
                  ),
                  GlassPill(
                    icon: Icon(Icons.mark_email_unread_outlined,
                        size: 13, color: Colors.amber),
                    label: context.t('ইমেইল', 'Email'),
                    color: Colors.amber,
                  ),
                  GlassPill(
                    icon: Icon(Icons.mic_rounded, size: 13, color: Color(0xFF00E5FF)),
                    label: context.t('মাইক', 'Mic'),
                    color: Color(0xFF00E5FF),
                  ),
                  GlassPill(
                    icon: Icon(Icons.developer_mode_rounded,
                        size: 13, color: Color(0xFF818CF8)),
                    label: context.t('রুট কন্ট্রোল', 'Root control'),
                    color: Color(0xFF818CF8),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _agentCard() {
    return GlassCard(
      borderRadius: 22,
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          GlassSliderRow(
            label: context.t('সর্বোচ্চ টাস্ক ধাপ', 'Max task steps'),
            value: _settings.maxSteps.toDouble(),
            min: 3,
            max: 40,
            divisions: 37,
            displayValue: context.t('${_settings.maxSteps} ধাপ', '${_settings.maxSteps} steps'),
            onChanged: (v) => _settings.setMaxSteps(v.round()),
          ),
          GlassSliderRow(
            label: context.t('ধাপের মধ্যে বিরতি', 'Delay between steps'),
            value: _settings.stepDelayMs.toDouble(),
            min: 200,
            max: 5000,
            divisions: 24,
            displayValue: context.t('${(_settings.stepDelayMs / 1000).toStringAsFixed(1)}সে',
                '${(_settings.stepDelayMs / 1000).toStringAsFixed(1)}s'),
            onChanged: (v) => _settings.setStepDelayMs(v.round()),
          ),
          const SizedBox(height: 4),
          GlassSwitchTile(
            title: context.t('স্কিল মেমোরি (ম্যাক্রো ফাস্ট রিপ্লে)',
                'Skill memory (fast macro replay)'),
            subtitle: context.t('জানা সিকোয়েন্স AI মডেল ছাড়াই রিপ্লে করে',
                'Replays known sequences without an AI model'),
            icon: Icons.auto_awesome_rounded,
            value: _settings.skillsEnabled,
            onChanged: (v) => _settings.setSkillsEnabled(v),
          ),
          GlassSwitchTile(
            title: context.t('spoken ভয়েস ফিডব্যাক', 'Spoken voice feedback'),
            subtitle: context.t('অটোমেশনের অগ্রগতি ও ফলাফল জোরে পড়ে',
                'Reads automation progress and results aloud'),
            icon: Icons.record_voice_over_rounded,
            value: _settings.voiceFeedback,
            onChanged: (v) => _settings.setVoiceFeedback(v),
          ),
        ],
      ),
    );
  }

  Widget _telegramCard() {
    final running = _telegram.isRunning;
    final owner = _settings.telegramOwnerChatId;

    return GlassCard(
      borderRadius: 22,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GlassSwitchTile(
            title: context.t('টেলিগ্রাম রিমোট ব্রিজ চালু করুন',
                'Enable Telegram remote bridge'),
            subtitle: running
                ? context.t('বট কমান্ডের অপেক্ষায় আছে', 'Bot is awaiting commands')
                : context.t('বট সার্ভিস বন্ধ', 'Bot service is off'),
            icon: Icons.send_rounded,
            value: _settings.telegramEnabled,
            onChanged: (v) async {
              await _settings.setTelegramEnabled(v);
              if (v) {
                await _telegram.start();
              } else {
                _telegram.stop();
              }
            },
          ),
          const SizedBox(height: 12),
          GlassTextField(
            controller: _tokenController,
            labelText: context.t('টেলিগ্রাম বট টোকেন (@BotFather)',
                'Telegram bot token (@BotFather)'),
            obscureText: _obscureToken,
            prefixIcon: const Icon(Icons.key_outlined, size: 20),
            suffixIcon: IconButton(
              icon: Icon(
                _obscureToken
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
              ),
              onPressed: () => setState(() => _obscureToken = !_obscureToken),
            ),
          ),
          const SizedBox(height: 12),
          GlassTextField(
            controller: _chatsController,
            labelText: context.t('অনুমোদিত চ্যাট আইডি', 'Allowed chat IDs'),
            hintText: context.t('কমা দিয়ে আলাদা (ফাঁকা রাখলে অটো-পেয়ারিং)',
                'Comma-separated (leave empty for auto-pairing)'),
            prefixIcon: const Icon(Icons.group_outlined, size: 20),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: _telegramDirty ? _saveTelegramSettings : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _telegramDirty
                    ? const Color(0xFF0EA5E9)
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                foregroundColor: Colors.white,
                shape:
                    RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                elevation: _telegramDirty ? 4 : 0,
              ),
              icon: Icon(
                _telegramDirty ? Icons.save_rounded : Icons.check_circle_outline,
                size: 18,
              ),
              label: Text(
                _telegramDirty
                    ? context.t('টেলিগ্রাম সেটিংস সংরক্ষণ', 'Save Telegram settings')
                    : context.t('টেলিগ্রাম সংরক্ষিত', 'Telegram saved'),
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (owner.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.greenAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: Colors.greenAccent.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.verified_user_rounded,
                      size: 18, color: Colors.greenAccent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.t('পেয়ার করা মালিক ডিভাইস', 'Paired owner device'),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.greenAccent,
                          ),
                        ),
                        Text(
                          context.t('চ্যাট আইডি: $owner', 'Chat ID: $owner'),
                          style: TextStyle(
                            fontSize: 11.5,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      backgroundColor: Colors.redAccent.withValues(alpha: 0.12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                    ),
                    icon: const Icon(Icons.link_off_rounded, size: 15),
                    label: Text(context.t('আনপেয়ার', 'Unpair'),
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 12)),
                    onPressed: () async {
                      await _settings.setTelegramOwnerChatId('');
                      if (!mounted) return;
                      setState(() {});
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(context.t('টেলিগ্রাম পেয়ারিং বিচ্ছিন্ন হয়েছে',
                              'Telegram pairing removed')),
                          duration: const Duration(seconds: 2),
                          behavior: SnackBarBehavior.floating,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      );
                    },
                  ),
                ],
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.amberAccent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: Colors.amberAccent.withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.link_outlined,
                      size: 18, color: Colors.amberAccent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.t('অবস্থা: আনপেয়ার্ড', 'Status: unpaired'),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.amberAccent,
                          ),
                        ),
                        Text(
                          context.t(
                            'টেলিগ্রামে আপনার বটকে /start বা /pair পাঠিয়ে অটো-পেয়ার করুন, অথবা উপরে চ্যাট আইডি দিন।',
                            'Send /start or /pair to your bot in Telegram to auto-pair, or enter a chat ID above.',
                          ),
                          style: TextStyle(
                            fontSize: 11,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _languageCard() {
    return GlassCard(
      borderRadius: 22,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.t('ইন্টারফেস ও কণ্ঠ ভাষা', 'Interface & voice language'),
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            context.t(
              'UI, বাটন, নোটিফিকেশন, স্টেটমেন্ট, স্পিচ ইনপুট ও AI উত্তর একই ভাষায় থাকবে।',
              'UI, buttons, notifications, status messages, speech input and AI replies stay in one language.',
            ),
            style: TextStyle(
              fontSize: 11.5,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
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
            selected: {_settings.language},
            onSelectionChanged: (value) async {
              await _settings.setLanguage(value.first);
              if (!mounted) return;
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Widget _appearanceCard() {
    return GlassCard(
      borderRadius: 22,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.t('থিম পছন্দ', 'Theme preference'),
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _themeOption(
                  mode: ThemeMode.system,
                  label: context.t('সিস্টেম', 'System'),
                  icon: Icons.brightness_auto_rounded,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _themeOption(
                  mode: ThemeMode.light,
                  label: context.t('লাইট', 'Light'),
                  icon: Icons.light_mode_rounded,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _themeOption(
                  mode: ThemeMode.dark,
                  label: context.t('ডার্ক', 'Dark'),
                  icon: Icons.dark_mode_rounded,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _themeOption({
    required ThemeMode mode,
    required String label,
    required IconData icon,
  }) {
    final isSelected = _settings.themeMode == mode;
    final theme = Theme.of(context);

    return GestureDetector(
      onTap: () => _settings.setThemeMode(mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary.withValues(alpha: 0.20)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected
                ? theme.colorScheme.primary.withValues(alpha: 0.6)
                : Colors.white.withValues(alpha: 0.10),
            width: isSelected ? 1.4 : 1.0,
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              size: 20,
              color: isSelected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
