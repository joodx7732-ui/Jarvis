import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/ai_service.dart';
import '../../services/app_localization.dart';
import '../../services/gemini_tts_service.dart';
import '../../services/settings_service.dart';
import '../../widgets/glass_widgets.dart';

/// Gemini API কনফিগারেশন স্ক্রিন — একমাত্র AI প্রোভাইডার।
///
/// - API key Android Keystore-এ (AES-256-GCM) সংরক্ষিত হয়, SharedPreferences-এ নয়।
/// - মডেল নির্বাচন, temperature, max tokens ও system prompt নিয়ন্ত্রণ।
/// - "সংযোগ পরীক্ষা" বোতাম দিয়ে কী + মডেল যাচাই করা যায়।
class GeminiSettingsScreen extends StatefulWidget {
  const GeminiSettingsScreen({super.key});

  @override
  State<GeminiSettingsScreen> createState() => _GeminiSettingsScreenState();
}

class _GeminiSettingsScreenState extends State<GeminiSettingsScreen> {
  final _settings = SettingsService.instance;
  late final TextEditingController _keyController;

  bool _obscureKey = true;
  bool _testing = false;
  bool? _testOk;
  String? _testMessage;

  @override
  void initState() {
    super.initState();
    _keyController = TextEditingController(text: _settings.apiKey);
    _keyController.addListener(_onChanged);
    _settings.addListener(_onChanged);
  }

  @override
  void dispose() {
    _settings.removeListener(_onChanged);
    _keyController.removeListener(_onChanged);
    _keyController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  bool get _keyDirty =>
      _keyController.text.trim() != _settings.apiKey ||
      (_settings.hasApiKey && !_settings.isApiKeyPersisted);

  Future<void> _saveKey() async {
    final stored = await _settings.setApiKey(_keyController.text.trim());
    if (!mounted) return;
    setState(() {
      _testOk = null;
      _testMessage = null;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            stored
                ? context.t('Gemini API কী নিরাপদে সংরক্ষিত হয়েছে',
                    'Gemini API key saved securely')
                : context.t(
                    'API কী সংরক্ষণ করা যায়নি। নিরাপদ স্টোরেজ/রুটেড ডিভাইস কনফিগারেশন যাচাই করুন।',
                    'Could not save the API key. Check secure storage/rooted device setup.'),
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _testConnection() async {
    if (_keyDirty) {
      final stored = await _settings.setApiKey(_keyController.text.trim());
      if (!mounted) return;
      if (!stored) {
        setState(() {
          _testOk = false;
          _testMessage = context.t(
              'API কী সংরক্ষণ করা যায়নি; পরীক্ষা চালানোর আগে নিরাপদ স্টোরেজ ঠিক করুন।',
              'Could not save the API key. Fix secure storage before testing.');
        });
        return;
      }
    }
    setState(() {
      _testing = true;
      _testOk = null;
      _testMessage = null;
    });
    final result = await AiService.instance.testConnection();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = result.ok;
      _testMessage = result.message;
    });
  }

  Future<void> _clearKey() async {
    final cleared = await _settings.clearApiKey();
    if (!mounted) return;
    _keyController.clear();
    setState(() {
      _testOk = cleared ? null : false;
      _testMessage = cleared
          ? null
          : context.t('API কী পুরোপুরি মুছতে সমস্যা হয়েছে।',
              'Could not fully remove the API key.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasKey = _settings.hasApiKey;
    final persisted = _settings.isApiKeyPersisted;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          context.t('Gemini সেটিংস', 'Gemini settings'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          // Status card
          GlassCard(
            borderRadius: 22,
            padding: const EdgeInsets.all(16),
            borderColor: (hasKey && persisted
                    ? Colors.greenAccent
                    : Colors.amberAccent)
                .withValues(alpha: 0.35),
            child: Row(
              children: [
                Icon(
                  hasKey && persisted
                      ? Icons.verified_user_rounded
                      : (hasKey
                          ? Icons.warning_amber_rounded
                          : Icons.key_off_rounded),
                  color: hasKey && persisted
                      ? Colors.greenAccent
                      : Colors.amberAccent,
                  size: 26,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hasKey && persisted
                            ? context.t('API কী সংরক্ষিত (encrypted)',
                                'API key saved (encrypted)')
                            : (hasKey
                                ? context.t('API কী সংরক্ষিত নয় (শুধু এই সেশনে)',
                                    'API key not saved (session only)')
                                : context.t('API কী সেট করা নেই',
                                    'No API key set')),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        hasKey && persisted
                            ? context.t(
                                'কী Android Keystore-এ AES-256-GCM দিয়ে সুরক্ষিত। কোথাও প্লেইনটেক্সটে রাখা হয় না।',
                                'The key is protected by Android Keystore (AES-256-GCM). It is never stored in plaintext.')
                            : (hasKey
                                ? context.t(
                                    'নিরাপদ স্টোরেজে কী লেখা যায়নি। আবার সংরক্ষণ করার চেষ্টা করুন।',
                                    'The key could not be written to secure storage. Try saving again.')
                                : context.t(
                                    'Google AI Studio থেকে একটি Gemini API কী নিয়ে নিচে যোগ করুন।',
                                    'Create a Gemini API key in Google AI Studio and add it below.')),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // API key
          GlassCard(
            borderRadius: 22,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.t('API কী', 'API key'),
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  context.t(
                    'aistudio.google.com/apikey থেকে বিনামূল্যে কী তৈরি করুন। '
                    'কী শুধু ডিভাইস থেকে Google-এর সার্ভারে পাঠানো হয়।',
                    'Create a free key at aistudio.google.com/apikey. '
                    'The key is sent only from your device to Google servers.'),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                GlassTextField(
                  controller: _keyController,
                  labelText: context.t('Gemini API কী', 'Gemini API key'),
                  hintText: 'AIza…',
                  obscureText: _obscureKey,
                  keyboardType: TextInputType.visiblePassword,
                  prefixIcon: const Icon(Icons.vpn_key_outlined, size: 20),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureKey
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 20,
                    ),
                    onPressed: () => setState(() => _obscureKey = !_obscureKey),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _keyDirty ? _saveKey : null,
                        icon: Icon(
                          _keyDirty
                              ? Icons.save_rounded
                              : Icons.check_circle_outline,
                          size: 18,
                        ),
                        label: Text(_keyDirty
                            ? context.t('কী সংরক্ষণ করুন', 'Save key')
                            : context.t('সংরক্ষিত', 'Saved')),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: _testing ? null : _testConnection,
                      icon: _testing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_tethering_rounded, size: 18),
                      label: Text(_testing
                          ? context.t('পরীক্ষা হচ্ছে…', 'Testing…')
                          : context.t('সংযোগ পরীক্ষা', 'Test connection')),
                    ),
                  ],
                ),
                if (_testMessage != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _testOk == true
                            ? Icons.check_circle_rounded
                            : Icons.error_outline_rounded,
                        size: 18,
                        color: _testOk == true
                            ? Colors.greenAccent
                            : Colors.redAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _testMessage!,
                          style: TextStyle(
                            fontSize: 12,
                            color: _testOk == true
                                ? Colors.greenAccent
                                : Colors.redAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (hasKey) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _testing ? null : _clearKey,
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                      label: Text(context.t('কী মুছে ফেলুন', 'Delete key')),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Model selection
          GlassCard(
            borderRadius: 22,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.t('Gemini মডেল', 'Gemini model'),
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  context.t('বর্তমান: ${_settings.geminiModel}',
                      'Current: ${_settings.geminiModel}'),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in SettingsService.geminiModelLabels.entries)
                      GlassPill(
                        label: entry.value,
                        isSelected: _settings.geminiModel == entry.key,
                        onTap: () => _settings.setGeminiModel(entry.key),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          _ttsCard(theme),
          const SizedBox(height: 16),

          // Generation controls
          GlassCard(
            borderRadius: 22,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.t('জেনারেশন নিয়ন্ত্রণ', 'Generation controls'),
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                GlassSwitchTile(
                  title: context.t('সিস্টেম প্রম্পট পাঠান', 'Send system prompt'),
                  subtitle: context.t('সুপারিশকৃত — এজেন্ট অ্যাকশন ও পার্সোনা নিয়ম পাঠায়',
                      'Recommended — sends agent action and persona rules'),
                  icon: Icons.code_rounded,
                  value: _settings.useSystemPrompt,
                  onChanged: (v) => _settings.setUseSystemPrompt(v),
                ),
                GlassSliderRow(
                  label: context.t('Temperature (সৃজনশীলতা)', 'Temperature (creativity)'),
                  value: _settings.temperature,
                  min: 0,
                  max: 2,
                  divisions: 20,
                  displayValue: _settings.temperature.toStringAsFixed(1),
                  onChanged: (v) => _settings.setTemperature(v),
                ),
                GlassSliderRow(
                  label: context.t('সর্বোচ্চ রেসপন্স টোকেন', 'Max response tokens'),
                  value: _settings.maxTokens.toDouble(),
                  min: 256,
                  max: 4096,
                  divisions: 15,
                  displayValue: '${_settings.maxTokens}',
                  onChanged: (v) => _settings.setMaxTokens(v.round()),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Note
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded,
                    size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.t(
                      'সব AI ফিচার (চ্যাট, এজেন্ট, Jarvis Eye, অনুবাদ, কনটেন্ট সারমর্ম) '
                      'এখন Google Gemini ব্যবহার করে। Ollama বা অন্য কোনো প্রোভাইডার সমর্থিত নয়। '
                      'API কী ছাড়া AI কাজ করবে না, কিন্তু ডিভাইসের রুট-ভিত্তিক কন্ট্রোল আগের মতোই চলবে।',
                      'All AI features (chat, agent, Jarvis Eye, translation, content summaries) '
                      'now use Google Gemini. Ollama and other providers are not supported. '
                      'AI needs an API key, while rooted device control keeps working as before.'),
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _ttsCard(ThemeData theme) {
    final hasKey = _settings.hasApiKey;
    return GlassCard(
      borderRadius: 22,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.t('Gemini TTS — কণ্ঠ আউটপুট', 'Gemini TTS — speech output'),
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            context.t(
              'Gemini-র নেটিভ অডিও মডেল বাংলা ও ইংরেজিতে কথা বলবে। API কী না থাকলে Edge/অফলাইন TTS-এ ফিরে যাবে।',
              'Gemini native audio speaks in Bangla or English. Without an API key it falls back to Edge/offline TTS.',
            ),
            style: TextStyle(
              fontSize: 11.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          GlassSwitchTile(
            title: context.t('Gemini TTS ব্যবহার করুন', 'Use Gemini TTS'),
            subtitle: hasKey
                ? context.t('নির্বাচিত ভাষা ও ভয়েসে উত্তর বলা হবে',
                    'Replies use the selected language and voice')
                : context.t('API কী যোগ না করা পর্যন্ত নিষ্ক্রিয়',
                    'Inactive until you add an API key'),
            icon: Icons.record_voice_over_rounded,
            value: _settings.useGeminiTts,
            onChanged: (v) => _settings.setUseGeminiTts(v),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _settings.geminiTtsModel,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.t('TTS মডেল', 'TTS model'),
              border: const OutlineInputBorder(),
            ),
            items: SettingsService.geminiTtsModelLabels.entries
                .map((entry) => DropdownMenuItem<String>(
                      value: entry.key,
                      child: Text(entry.value, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: (value) {
              if (value != null) unawaited(_settings.setGeminiTtsModel(value));
            },
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _settings.geminiTtsVoice,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.t('ভয়েস', 'Voice'),
              border: const OutlineInputBorder(),
            ),
            items: SettingsService.geminiTtsVoiceLabels.entries
                .map((entry) => DropdownMenuItem<String>(
                      value: entry.key,
                      child: Text(entry.value),
                    ))
                .toList(),
            onChanged: (value) {
              if (value != null) unawaited(_settings.setGeminiTtsVoice(value));
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: hasKey
                ? () async {
                    try {
                      final ok = await GeminiTtsService.instance.speak(
                        context.t(
                          'জার্ভিস সিস্টেম সবকিছু প্রস্তুত, স্যার।',
                          'Jarvis systems are ready, sir.',
                        ),
                      );
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(ok
                              ? context.t('Gemini TTS পরীক্ষা সফল',
                                  'Gemini TTS test succeeded')
                              : context.t('Gemini TTS পরীক্ষা ব্যর্থ',
                                  'Gemini TTS test failed')),
                        ),
                      );
                    } catch (e) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('$e')),
                      );
                    }
                  }
                : null,
            icon: const Icon(Icons.volume_up_rounded),
            label: Text(context.t('TTS পরীক্ষা', 'Test TTS')),
          ),
        ],
      ),
    );
  }
}
