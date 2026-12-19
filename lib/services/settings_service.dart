import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'secure_storage_service.dart';

/// Interaction mode of the home screen.
///
/// - [agent]: agent mode — tasks are executed on the device via the
///   observe → think → act loop (root required).
/// - [chat]: plain chatbot mode — messages get a conversational LLM reply,
///   no screen reading and no device actions.
/// - [jarvis]: JARVIS mode — hands-free voice-first autonomous agent & assistant
///   with live holographic Iron Man HUD animation, intelligent action/chat routing,
///   and full device control.
enum AppMode { agent, chat, jarvis }

/// UI, speech recognition and AI response language.
enum AppLanguage { bengali, english }

/// Visual HUD display style for JARVIS mode.
///
/// - [arcReactor]: Arc Reactor (3D spherical consciousness core with gyroscopic armillary rings).
/// - [jarvis]: Jarvis (3D Iron Man hologram suit avatar with reactive telemetry).
enum JarvisScreenStyle { arcReactor, jarvis }

/// Central, observable store for all user-configurable settings.
///
/// Backed by SharedPreferences for non-sensitive flags, and by
/// [SecureStorageService] (Android Keystore) for the Gemini API key.
/// Access via [SettingsService.instance] after calling [init] once at app start.
class SettingsService extends ChangeNotifier {
  SettingsService._();
  static final SettingsService instance = SettingsService._();

  SharedPreferences? _prefs;
  String _apiKey = '';
  bool _apiKeyLoaded = false;
  bool _apiKeyPersisted = false;

  bool get isReady => _prefs != null;

  static const String _secureKeyName = 'gemini_api_key';
  static const String _legacyKeyPref = 'ai_api_key';

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
    // Default to true for action parsing, but preserve explicit user choice.
    if (!_prefs!.containsKey('ai_use_system_prompt')) {
      await _prefs!.setBool('ai_use_system_prompt', true);
    }
    await _loadApiKey();
  }

  // ------------------------------------------------------------------
  // Gemini (sole AI provider)
  // ------------------------------------------------------------------

  /// Default Gemini model. Verified against the live free-tier key.
  static const String defaultGeminiModel = 'gemini-3.1-flash-lite';

  /// Selectable Gemini models verified to answer on the free API.
  static const Map<String, String> geminiModelLabels = {
    'gemini-3.1-flash-lite': 'Gemini 3.1 Flash Lite (ডিফল্ট — দ্রুত)',
    'gemini-flash-lite-latest': 'Gemini Flash Lite Latest',
    'gemini-3.5-flash-lite': 'Gemini 3.5 Flash Lite',
    'gemini-3-flash-preview': 'Gemini 3 Flash Preview',
    'gemini-3.6-flash': 'Gemini 3.6 Flash',
  };

  List<String> get geminiModels => geminiModelLabels.keys.toList();

  String get geminiModel {
    final raw = _prefs?.getString('gemini_model');
    if (raw != null && geminiModelLabels.containsKey(raw)) return raw;
    return defaultGeminiModel;
  }

  /// Backward-friendly alias used by the AI layer.
  String get model => geminiModel;

  Future<void> setGeminiModel(String value) async {
    final trimmed = value.trim();
    if (!geminiModelLabels.containsKey(trimmed)) return;
    await _prefs?.setString('gemini_model', trimmed);
    notifyListeners();
  }

  Future<void> setModel(String value) => setGeminiModel(value);

  // ------------------------------------------------------------------
  // Speech output — Gemini TTS
  // ------------------------------------------------------------------

  static const String defaultGeminiTtsModel = 'gemini-3.8-flash-tts';

  static const Map<String, String> geminiTtsModelLabels = {
    'gemini-3.8-flash-tts': 'Gemini 3.8 Flash TTS',
    'gemini-3.8-flash-lite-tts': 'Gemini 3.8 Flash Lite TTS',
  };

  /// Verified prebuilt Gemini TTS voices.
  static const Map<String, String> geminiTtsVoiceLabels = {
    'Kore': 'Kore',
    'Puck': 'Puck',
    'Charon': 'Charon',
    'Fenrir': 'Fenrir',
    'Aoede': 'Aoede',
    'Leda': 'Leda',
    'Orus': 'Orus',
    'Zephyr': 'Zephyr',
  };

  String get geminiTtsModel {
    final raw = _prefs?.getString('gemini_tts_model');
    if (raw != null && geminiTtsModelLabels.containsKey(raw)) return raw;
    return defaultGeminiTtsModel;
  }

  Future<void> setGeminiTtsModel(String value) async {
    if (!geminiTtsModelLabels.containsKey(value)) return;
    await _prefs?.setString('gemini_tts_model', value);
    notifyListeners();
  }

  String get geminiTtsVoice {
    final raw = _prefs?.getString('gemini_tts_voice');
    if (raw != null && geminiTtsVoiceLabels.containsKey(raw)) return raw;
    return 'Kore';
  }

  Future<void> setGeminiTtsVoice(String value) async {
    if (!geminiTtsVoiceLabels.containsKey(value)) return;
    await _prefs?.setString('gemini_tts_voice', value);
    notifyListeners();
  }

  /// Prefer Gemini TTS when an API key is available. Falls back to Edge/local.
  bool get useGeminiTts => _prefs?.getBool('use_gemini_tts') ?? true;
  Future<void> setUseGeminiTts(bool value) async {
    await _prefs?.setBool('use_gemini_tts', value);
    notifyListeners();
  }

  /// Active UI / assistant language.
  AppLanguage get language {
    final raw = _prefs?.getString('ui_language') ?? 'bn';
    return raw == 'en' ? AppLanguage.english : AppLanguage.bengali;
  }

  Locale get locale => language == AppLanguage.english
      ? const Locale('en', 'US')
      : const Locale('bn', 'BD');

  /// BCP-47 locale passed to STT, AI prompts and Gemini TTS.
  String get speechLocale => language == AppLanguage.english ? 'en-US' : 'bn-BD';

  Future<void> setLanguage(AppLanguage value) async {
    await _prefs?.setString('ui_language', value.name == 'english' ? 'en' : 'bn');
    notifyListeners();
  }

  Future<void> _loadApiKey() async {
    _apiKeyPersisted = false;
    try {
      var key = (await SecureStorageService.instance.load(_secureKeyName))
              ?.trim() ??
          '';
      // One-time migration of the old plaintext SharedPreferences key.
      final legacy = _prefs?.getString(_legacyKeyPref)?.trim() ?? '';
      if (key.isEmpty && legacy.isNotEmpty) {
        final migrated =
            await SecureStorageService.instance.save(_secureKeyName, legacy);
        if (migrated) {
          key = legacy;
          await _prefs?.remove(_legacyKeyPref);
        } else {
          debugPrint(
            '[SettingsService] legacy API key migration failed: '
            '${SecureStorageService.instance.lastError}',
          );
          key = '';
        }
      } else if (key.isNotEmpty && legacy.isNotEmpty) {
        await _prefs?.remove(_legacyKeyPref);
      }
      _apiKey = key;
      _apiKeyPersisted = key.isNotEmpty;
    } catch (e) {
      debugPrint('[SettingsService] failed to load API key: $e');
      _apiKey = '';
      _apiKeyPersisted = false;
    }
    _apiKeyLoaded = true;
    notifyListeners();
  }

  bool get isApiKeyLoaded => _apiKeyLoaded;

  bool get hasApiKey => _apiKey.isNotEmpty;

  /// True only when the current key was actually saved/loaded from the
  /// Keystore-backed native vault. False means it is session-only or unsaved.
  bool get isApiKeyPersisted => _apiKeyPersisted;

  String get apiKey => _apiKey;

  /// Persists the key to Android Keystore-backed secure storage.
  /// Returns false when secure storage could not persist the value.
  Future<bool> setApiKey(String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      final wasPersisted = _apiKeyPersisted;
      final removed = await SecureStorageService.instance.remove(_secureKeyName);
      if (removed || !wasPersisted) {
        _apiKey = '';
        _apiKeyPersisted = false;
      }
      _apiKeyLoaded = true;
      notifyListeners();
      return removed;
    }

    _apiKey = trimmed;
    _apiKeyLoaded = true;
    final stored = await SecureStorageService.instance.save(_secureKeyName, trimmed);
    if (!stored) {
      debugPrint(
        '[SettingsService] API key was not persisted to secure storage: '
        '${SecureStorageService.instance.lastError}',
      );
    }
    _apiKeyPersisted = stored;
    notifyListeners();
    return stored;
  }

  Future<bool> clearApiKey() => setApiKey('');

  /// Defaults to 2048 so reasoning models still have budget left for the reply.
  int get maxTokens => _prefs?.getInt('ai_max_tokens') ?? 2048;
  Future<void> setMaxTokens(int value) async {
    await _prefs?.setInt('ai_max_tokens', value.clamp(128, 16384));
    notifyListeners();
  }

  double get temperature => _prefs?.getDouble('ai_temperature') ?? 0.2;
  Future<void> setTemperature(double value) async {
    await _prefs?.setDouble('ai_temperature', value.clamp(0.0, 2.0));
    notifyListeners();
  }

  bool get useSystemPrompt => _prefs?.getBool('ai_use_system_prompt') ?? true;
  Future<void> setUseSystemPrompt(bool value) async {
    await _prefs?.setBool('ai_use_system_prompt', value);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Agent loop
  // ------------------------------------------------------------------

  int get maxSteps => _prefs?.getInt('agent_max_steps') ?? 15;
  Future<void> setMaxSteps(int value) async {
    await _prefs?.setInt('agent_max_steps', value.clamp(3, 40));
    notifyListeners();
  }

  /// Delay between loop iterations, lets the UI settle after each action.
  int get stepDelayMs => _prefs?.getInt('agent_step_delay_ms') ?? 1200;
  Future<void> setStepDelayMs(int value) async {
    await _prefs?.setInt('agent_step_delay_ms', value.clamp(200, 10000));
    notifyListeners();
  }

  bool get skillsEnabled => _prefs?.getBool('agent_skills_enabled') ?? true;
  Future<void> setSkillsEnabled(bool value) async {
    await _prefs?.setBool('agent_skills_enabled', value);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Telegram
  // ------------------------------------------------------------------

  bool get telegramEnabled => _prefs?.getBool('telegram_enabled') ?? false;
  Future<void> setTelegramEnabled(bool value) async {
    await _prefs?.setBool('telegram_enabled', value);
    notifyListeners();
  }

  String get telegramToken => _prefs?.getString('telegram_token') ?? '';
  Future<void> setTelegramToken(String value) async {
    await _prefs?.setString('telegram_token', value.trim());
    notifyListeners();
  }

  /// Chat ids allowed to control the device. Empty = the first chat that
  /// messages the bot becomes the owner (and is remembered).
  List<String> get telegramAllowedChats =>
      _prefs?.getStringList('telegram_allowed_chats') ?? const [];
  Future<void> setTelegramAllowedChats(List<String> value) async {
    await _prefs?.setStringList('telegram_allowed_chats', value);
    notifyListeners();
  }

  String get telegramOwnerChatId =>
      _prefs?.getString('telegram_owner_chat') ?? '';
  Future<void> setTelegramOwnerChatId(String value) async {
    await _prefs?.setString('telegram_owner_chat', value.trim());
    notifyListeners();
  }

  int get telegramUpdateOffset => _prefs?.getInt('telegram_offset') ?? 0;
  Future<void> setTelegramUpdateOffset(int value) async {
    await _prefs?.setInt('telegram_offset', value);
  }

  // ------------------------------------------------------------------
  // Interaction mode
  // ------------------------------------------------------------------

  /// Whether the home screen sends messages to the agent loop
  /// ([AppMode.agent]), treats them as plain conversation
  /// ([AppMode.chat]), or enters voice-first hands-free ([AppMode.jarvis]).
  AppMode get appMode {
    final raw = _prefs?.getString('ui_app_mode') ?? 'agent';
    if (raw == 'genie') return AppMode.agent;
    return AppMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => AppMode.agent,
    );
  }

  Future<void> setAppMode(AppMode mode) async {
    await _prefs?.setString('ui_app_mode', mode.name);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Appearance, voice & onboarding
  // ------------------------------------------------------------------

  /// Visual HUD display style for JARVIS mode.
  JarvisScreenStyle get jarvisScreenStyle {
    final raw = _prefs?.getString('jarvis_screen_style') ?? 'arcReactor';
    return JarvisScreenStyle.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => JarvisScreenStyle.arcReactor,
    );
  }

  Future<void> setJarvisScreenStyle(JarvisScreenStyle value) async {
    await _prefs?.setString('jarvis_screen_style', value.name);
    notifyListeners();
  }

  /// Whether JARVIS listens continuously like Google Home without tapping.
  // Explicit opt-in: microphone listening must never arm itself on first launch.
  bool get jarvisAlwaysOn => _prefs?.getBool('jarvis_always_on') ?? false;
  Future<void> setJarvisAlwaysOn(bool value) async {
    await _prefs?.setBool('jarvis_always_on', value);
    notifyListeners();
  }

  /// Voice profile key. Kept for compatibility; Bangla voices are default.
  String get jarvisVoice => _prefs?.getString('jarvis_voice') ?? 'nabanita';
  Future<void> setJarvisVoice(String value) async {
    await _prefs?.setString('jarvis_voice', value);
    notifyListeners();
  }

  /// Studio Neural Voice (Edge-TTS). Defaults to Bangla (bn-BD-NabanitaNeural).
  String get jarvisNeuralVoice =>
      _prefs?.getString('jarvis_neural_voice') ?? 'bn-BD-NabanitaNeural';
  Future<void> setJarvisNeuralVoice(String value) async {
    await _prefs?.setString('jarvis_neural_voice', value);
    notifyListeners();
  }

  /// Whether to prioritize ultra-realistic neural voices over offline TTS.
  bool get useNeuralVoice =>
      _prefs?.getBool('jarvis_use_neural_voice') ?? true;
  Future<void> setUseNeuralVoice(bool value) async {
    await _prefs?.setBool('jarvis_use_neural_voice', value);
    notifyListeners();
  }

  /// Self-evolving skills & workflows like Hermes Agent.
  bool get jarvisWorkflowsEnabled =>
      _prefs?.getBool('jarvis_workflows_enabled') ?? true;
  Future<void> setJarvisWorkflowsEnabled(bool value) async {
    await _prefs?.setBool('jarvis_workflows_enabled', value);
    notifyListeners();
  }

  /// Permission system: prompts for explicit confirmation before high-risk operations
  /// (e.g. sending messages, placing calls, deleting data, purchases).
  bool get confirmRiskyActions =>
      _prefs?.getBool('confirm_risky_actions') ?? true;
  Future<void> setConfirmRiskyActions(bool value) async {
    await _prefs?.setBool('confirm_risky_actions', value);
    notifyListeners();
  }

  ThemeMode get themeMode {
    final raw = _prefs?.getString('ui_theme_mode') ?? 'system';
    return ThemeMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => ThemeMode.system,
    );
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await _prefs?.setString('ui_theme_mode', mode.name);
    notifyListeners();
  }

  bool get onboardingComplete =>
      _prefs?.getBool('onboarding_complete') ?? false;
  Future<void> setOnboardingComplete(bool value) async {
    await _prefs?.setBool('onboarding_complete', value);
    notifyListeners();
  }

  /// Whether the assistant should speak results aloud via TTS.
  bool get voiceFeedback => _prefs?.getBool('voice_feedback') ?? false;
  Future<void> setVoiceFeedback(bool value) async {
    await _prefs?.setBool('voice_feedback', value);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Advanced Features: Smart Home, Commute, Jarvis Eye, Macro Recorder
  // ------------------------------------------------------------------

  String get homeAssistantUrl =>
      _prefs?.getString('smart_home_ha_url') ?? 'http://homeassistant.local:8123';
  Future<void> setHomeAssistantUrl(String value) async {
    await _prefs?.setString('smart_home_ha_url', value.trim());
    notifyListeners();
  }

  String get homeAssistantToken =>
      _prefs?.getString('smart_home_ha_token') ?? '';
  Future<void> setHomeAssistantToken(String value) async {
    await _prefs?.setString('smart_home_ha_token', value.trim());
    notifyListeners();
  }

  bool get smartHomeEnabled =>
      _prefs?.getBool('smart_home_enabled') ?? true;
  Future<void> setSmartHomeEnabled(bool value) async {
    await _prefs?.setBool('smart_home_enabled', value);
    notifyListeners();
  }

  String get smartHomeDefaultEntity =>
      _prefs?.getString('smart_home_default_entity') ?? 'light.living_room';
  Future<void> setSmartHomeDefaultEntity(String value) async {
    await _prefs?.setString('smart_home_default_entity', value.trim());
    notifyListeners();
  }

  String get commuteHomeAddress =>
      _prefs?.getString('commute_home_address') ?? 'Downtown';
  Future<void> setCommuteHomeAddress(String value) async {
    await _prefs?.setString('commute_home_address', value.trim());
    notifyListeners();
  }

  String get commuteWorkAddress =>
      _prefs?.getString('commute_work_address') ?? 'Tech Park';
  Future<void> setCommuteWorkAddress(String value) async {
    await _prefs?.setString('commute_work_address', value.trim());
    notifyListeners();
  }

  String get commuteMode =>
      _prefs?.getString('commute_mode') ?? 'driving';
  Future<void> setCommuteMode(String value) async {
    await _prefs?.setString('commute_mode', value);
    notifyListeners();
  }

  bool get proactiveCommuteEnabled =>
      _prefs?.getBool('proactive_commute_enabled') ?? true;
  Future<void> setProactiveCommuteEnabled(bool value) async {
    await _prefs?.setBool('proactive_commute_enabled', value);
    notifyListeners();
  }

  bool get jarvisEyeEnabled =>
      _prefs?.getBool('jarvis_eye_enabled') ?? true;
  Future<void> setJarvisEyeEnabled(bool value) async {
    await _prefs?.setBool('jarvis_eye_enabled', value);
    notifyListeners();
  }

  /// Autonomous Macro Recorder — interactive recording is disabled without
  /// an Accessibility Service; the toggle is kept for settings compatibility
  /// and defaults to false.
  bool get macroRecorderEnabled =>
      _prefs?.getBool('macro_recorder_enabled') ?? false;
  Future<void> setMacroRecorderEnabled(bool value) async {
    await _prefs?.setBool('macro_recorder_enabled', value);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Autonomous Proactive Vocalization & Scheduled Nudges
  // ------------------------------------------------------------------

  bool get jarvisAutoSpeakEnabled =>
      _prefs?.getBool('jarvis_auto_speak_enabled') ?? true;
  Future<void> setJarvisAutoSpeakEnabled(bool value) async {
    await _prefs?.setBool('jarvis_auto_speak_enabled', value);
    notifyListeners();
  }

  bool get proactiveVoiceConfirmationEnabled =>
      _prefs?.getBool('proactive_voice_confirmation_enabled') ?? true;
  Future<void> setProactiveVoiceConfirmationEnabled(bool value) async {
    await _prefs?.setBool('proactive_voice_confirmation_enabled', value);
    notifyListeners();
  }

  bool get proactiveNightModePrompt =>
      _prefs?.getBool('proactive_night_mode_prompt') ?? true;
  Future<void> setProactiveNightModePrompt(bool value) async {
    await _prefs?.setBool('proactive_night_mode_prompt', value);
    notifyListeners();
  }

  bool get proactiveMorningBriefingPrompt =>
      _prefs?.getBool('proactive_morning_briefing_prompt') ?? true;
  Future<void> setProactiveMorningBriefingPrompt(bool value) async {
    await _prefs?.setBool('proactive_morning_briefing_prompt', value);
    notifyListeners();
  }

  bool get proactiveStudyPrompt =>
      _prefs?.getBool('proactive_study_prompt') ?? true;
  Future<void> setProactiveStudyPrompt(bool value) async {
    await _prefs?.setBool('proactive_study_prompt', value);
    notifyListeners();
  }

  bool get proactiveTaskReminderPrompt =>
      _prefs?.getBool('proactive_task_reminder_prompt') ?? true;
  Future<void> setProactiveTaskReminderPrompt(bool value) async {
    await _prefs?.setBool('proactive_task_reminder_prompt', value);
    notifyListeners();
  }

  bool get proactiveMeetingReminders =>
      _prefs?.getBool('proactive_meeting_reminders') ?? true;
  Future<void> setProactiveMeetingReminders(bool value) async {
    await _prefs?.setBool('proactive_meeting_reminders', value);
    notifyListeners();
  }

  bool get proactiveBatteryAlert =>
      _prefs?.getBool('proactive_battery_alert') ?? true;
  Future<void> setProactiveBatteryAlert(bool value) async {
    await _prefs?.setBool('proactive_battery_alert', value);
    notifyListeners();
  }
}
