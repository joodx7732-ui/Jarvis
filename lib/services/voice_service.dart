import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';

import 'edge_tts_service.dart';
import 'gemini_tts_service.dart';
import 'settings_service.dart';

/// Voice interaction: native continuous speech-to-text for commands,
/// and high-quality studio text-to-speech for vocal responses.
class VoiceService {
  VoiceService._() {
    _initNativeSpeechChannel();
  }
  static final VoiceService instance = VoiceService._();

  static const MethodChannel _nativeSpeechChannel =
      MethodChannel('com.privateagent/speech');
  final FlutterTts _tts = FlutterTts();

  bool _speechReady = false;
  bool _ttsReady = false;
  bool _listening = false;
  bool _backgroundListeningActive = false;
  bool _liveVoiceActive = false;
  Completer<void>? _speakCompleter;
  /// Invalidates in-flight start operations and stale native callbacks.
  int _session = 0;

  final ValueNotifier<bool> isSpeaking = ValueNotifier<bool>(false);
  final ValueNotifier<double> soundLevel = ValueNotifier<double>(0.0);
  final ValueNotifier<bool> listeningNotifier = ValueNotifier<bool>(false);

  void Function(bool isListening)? onListeningChanged;
  void Function(String status)? onSpeechStatus;
  void Function(String words, bool isFinal, List<String> candidates)? onSpeechResult;

  bool get isListening => _listening;
  bool get isAvailable => _speechReady;
  bool get backgroundListeningActive => _backgroundListeningActive;
  bool get isLiveVoiceActive => _liveVoiceActive;

  void _initNativeSpeechChannel() {
    _nativeSpeechChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onSpeechResult':
          final args = call.arguments as Map?;
          final text = (args?['text'] ?? '').toString();
          final isFinal = args?['isFinal'] == true;
          final candidates = (args?['candidates'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              (text.isNotEmpty ? [text] : <String>[]);
          if (text.isNotEmpty || candidates.isNotEmpty) {
            onSpeechResult?.call(text, isFinal, candidates);
          }
          break;
        case 'onSpeechStatus':
          final status = call.arguments.toString();
          onSpeechStatus?.call(status);
          if (status == 'listening') {
            // Ignore a late native callback that arrives after we already
            // stopped listening; otherwise the mic indicator re-arms itself.
            if (!_listening) return;
            _listening = true;
            listeningNotifier.value = true;
            onListeningChanged?.call(true);
          } else if (status == 'notListening') {
            _listening = false;
            listeningNotifier.value = false;
            onListeningChanged?.call(false);
          }
          break;
        case 'onSoundLevel':
          final level = (call.arguments as num?)?.toDouble() ?? 0.0;
          soundLevel.value = level;
          break;
      }
    });
  }

  Future<bool> _ensureMicPermission() async {
    try {
      // Avoid even issuing a permission request when access already exists,
      // so auto-armed Always-On paths stay silent unless the user opts in.
      if (await Permission.microphone.isGranted) return true;
      final status = await Permission.microphone.request();
      return status.isGranted;
    } catch (_) {
      // Gracefully allow mock/headless testing environments where permission channel is unmocked
      return true;
    }
  }

  Future<bool> initSpeech() async {
    if (_speechReady) return true;
    if (!await _ensureMicPermission()) return false;
    try {
      final available =
          await _nativeSpeechChannel.invokeMethod<bool>('isAvailable') ?? true;
      _speechReady = available;
    } catch (_) {
      _speechReady = true;
    }
    return _speechReady;
  }

  Future<void> initTts({String? voiceProfile}) async {
    final settings = SettingsService.instance;
    final profile = voiceProfile ?? settings.jarvisVoice;
    final english = settings.language == AppLanguage.english;
    try {
      var locale = english ? 'en-US' : 'bn-BD';
      var pitch = 1.0;
      var rate = english ? 0.52 : 0.5;

      if (english) {
        switch (profile) {
          case 'friday':
            locale = 'en-IE';
            pitch = 1.05;
            rate = 0.52;
            break;
          case 'stark':
            locale = 'en-US';
            pitch = 0.95;
            rate = 0.55;
            break;
          case 'kip':
            locale = 'en-GB';
            pitch = 0.78;
            rate = 0.48;
            break;
          case 'cortana':
            locale = 'en-US';
            pitch = 1.10;
            rate = 0.52;
            break;
          case 'paul':
            locale = 'en-GB';
            pitch = 0.86;
            rate = 0.48;
            break;
          default:
            locale = 'en-US';
            pitch = 1.0;
            rate = 0.52;
            break;
        }
      }

      await _tts.setLanguage(locale);
      await _tts.setPitch(pitch);
      await _tts.setSpeechRate(rate);

      try {
        final dynamic voices = await _tts.getVoices;
        if (voices is List && voices.isNotEmpty) {
          final target = locale.toLowerCase().replaceAll('_', '-');
          final prefix = target.split('-').first;
          Map? exact;
          Map? family;
          for (final v in voices) {
            if (v is! Map) continue;
            final loc =
                (v['locale'] ?? '').toString().toLowerCase().replaceAll('_', '-');
            if (loc == target) {
              exact = v;
              break;
            }
            if (family == null &&
                (loc.startsWith('$prefix-') || loc == prefix)) {
              family = v;
            }
          }
          final chosen = exact ?? family;
          if (chosen != null) {
            await _tts.setVoice({
              'name': chosen['name'].toString(),
              'locale': chosen['locale'].toString(),
            });
          }
        }
      } catch (_) {}

      await _tts.awaitSpeakCompletion(true);

      _tts.setStartHandler(() {
        isSpeaking.value = true;
      });
      _tts.setCompletionHandler(() {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });
      _tts.setErrorHandler((_) {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });
      _tts.setCancelHandler(() {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });

      _ttsReady = true;
    } catch (_) {
      try {
        await _tts.setLanguage(english ? 'en-US' : 'bn-BD');
        _ttsReady = true;
      } catch (_) {
        _ttsReady = false;
      }
    }
  }

  /// Forces re-initialization of TTS with a new voice profile.
  Future<void> reconfigureVoice([String? profile]) async {
    _ttsReady = false;
    await initTts(voiceProfile: profile);
  }

  /// Suspends the legacy SpeechRecognizer/TTS stack while Gemini Live owns
  /// the microphone and audio output. No automatic re-arm happens here; the
  /// normal foreground/Always-On flow resumes after Live ends.
  Future<void> setLiveVoiceActive(bool active) async {
    if (!active) {
      _liveVoiceActive = false;
      return;
    }
    _liveVoiceActive = true;
    _session++;
    _listening = false;
    onSpeechResult = null;
    listeningNotifier.value = false;
    onListeningChanged?.call(false);
    try {
      await _nativeSpeechChannel.invokeMethod('stopListening');
    } catch (_) {}
    await setBackgroundListeningEnabled(false);
    await stopSpeaking();
  }

  /// Starts native continuous speech recognition.
  /// [onResult] receives primary recognized words, isFinal, and N-best candidates.
  Future<bool> startListening({
    required void Function(String words, bool isFinal, List<String> candidates) onResult,
    bool continuous = true,
    bool manual = false,
  }) async {
    if (_liveVoiceActive) {
      debugPrint('[VoiceService] startListening ignored: Gemini Live is active');
      return false;
    }
    if (!await initSpeech()) return false;
    final session = ++_session;
    onSpeechResult = onResult;
    if (_listening && continuous && !manual) {
      // Already running continuous listening loop
      return true;
    }
    try {
      await _nativeSpeechChannel.invokeMethod('startListening', {
        'continuous': continuous,
        'manual': manual,
        'language': SettingsService.instance.speechLocale,
      });
      if (session != _session) {
        // stopListening() won the race while the platform call was in flight.
        try {
          await _nativeSpeechChannel.invokeMethod('stopListening');
        } catch (_) {}
        return false;
      }
      _listening = true;
      listeningNotifier.value = true;
      onListeningChanged?.call(true);
      return true;
    } catch (e) {
      debugPrint('[VoiceService] startListening error: $e');
      _listening = false;
      listeningNotifier.value = false;
      onListeningChanged?.call(false);
      return false;
    }
  }

  /// Notifies the native audio engine that media/music playback has started
  /// so that speech recognition yields audio focus to YouTube/Spotify.
  Future<void> notifyMediaPlaybackStarted({Duration duration = const Duration(seconds: 45)}) async {
    try {
      await _nativeSpeechChannel.invokeMethod('notifyMediaStarted', {
        'durationMs': duration.inMilliseconds,
      });
    } catch (_) {}
  }

  /// Starts/stops the native microphone foreground service used by
  /// Always-On listening. The existing SpeechRecognizer path stays unchanged.
  Future<bool> setBackgroundListeningEnabled(bool enabled) async {
    if (!enabled) {
      _backgroundListeningActive = false;
    }
    try {
      final ok = await _nativeSpeechChannel.invokeMethod<bool>(
            'setBackgroundListening',
            {'enabled': enabled},
          ) ??
          false;
      _backgroundListeningActive = enabled && ok;
      return _backgroundListeningActive;
    } catch (e) {
      debugPrint('[VoiceService] setBackgroundListening error: $e');
      _backgroundListeningActive = false;
      return false;
    }
  }

  /// Stops speech recognition immediately.
  Future<void> stopListening() async {
    _session++;
    _listening = false;
    onSpeechResult = null;
    listeningNotifier.value = false;
    onListeningChanged?.call(false);
    try {
      await _nativeSpeechChannel.invokeMethod('stopListening');
    } catch (_) {}
  }

  /// Sanitizes text so speech synthesizers pronounce acronyms like Jarvis naturally
  /// instead of spelling out letters like "J dot A dot R dot V dot I dot S".
  String sanitizeForSpeech(String text) {
    return text
        .replaceAll(RegExp(r'J\.A\.R\.V\.I\.S\.?', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'\bJ\.A\.R\.V\.I\.S\b', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'J\s*\.\s*A\s*\.\s*R\s*\.\s*V\s*\.\s*I\s*\.\s*S\.?', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'\bJARVIS\b'), 'Jarvis')
        .replaceAll('*', '')
        .replaceAll('#', '')
        .replaceAll('`', '')
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
  }

  Future<void> speak(String text) async {
    if (_liveVoiceActive) {
      debugPrint('[VoiceService] speak ignored: Gemini Live is active');
      return;
    }
    final clean = sanitizeForSpeech(text);
    if (clean.isEmpty) return;

    // Temporarily pause microphone while speaking to eliminate echo and feedback
    final wasListening = _listening;
    if (wasListening) {
      await stopListening();
    }

    await stopSpeaking();
    isSpeaking.value = true;

    try {
      final settings = SettingsService.instance;

      // 1. Prefer Gemini native speech when enabled and an API key exists.
      if (settings.useGeminiTts && settings.hasApiKey) {
        try {
          final played = await GeminiTtsService.instance.speak(clean);
          if (played) return;
        } catch (e) {
          debugPrint('[VoiceService] Gemini TTS error, falling back: $e');
        }
      }

      // 2. Try Ultra-Realistic Studio Neural Voice if enabled
      if (settings.useNeuralVoice) {
        try {
          final configured = settings.jarvisNeuralVoice;
          final edgeVoice = settings.language == AppLanguage.english
              ? (configured.startsWith('en-')
                  ? configured
                  : 'en-US-GuyNeural')
              : (configured.startsWith('bn-')
                  ? configured
                  : 'bn-BD-NabanitaNeural');
          final played = await EdgeTtsService.instance.speak(
            clean,
            voice: edgeVoice,
          );
          if (played) {
            return;
          }
        } catch (e) {
          debugPrint('[VoiceService] Neural voice error, falling back to local TTS: $e');
        }
      }

      // 3. Fall back to local FlutterTts (offline safe)
      await initTts();
      if (!_ttsReady) {
        return;
      }
      try {
        _speakCompleter = Completer<void>();
        await _tts.speak(clean);
        // Wait for audio synthesis and speaker playback to finish completely
        await _speakCompleter?.future;
      } catch (_) {
      } finally {
        _speakCompleter = null;
      }
    } finally {
      isSpeaking.value = false;
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await GeminiTtsService.instance.stop();
      await EdgeTtsService.instance.stop();
      await _tts.stop();
      isSpeaking.value = false;
      if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
        _speakCompleter!.complete();
      }
    } catch (_) {}
  }
}
