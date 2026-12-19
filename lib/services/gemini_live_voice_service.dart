import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/task_history_entry.dart';
import 'app_launcher_service.dart';
import 'app_localization.dart';
import 'device_control_service.dart';
import 'jarvis_tools_service.dart';
import 'root_service.dart';
import 'screen_automation_service.dart';
import 'system_control_service.dart';
import 'task_executor.dart';
import 'settings_service.dart';
import 'voice_service.dart';

enum GeminiLiveStatus { idle, connecting, listening, speaking, error }

/// Dart-side controller for the native Gemini Live audio-to-audio session.
///
/// The native engine owns the WebSocket, continuous PCM microphone capture,
/// AudioTrack playback and reconnection. This service only coordinates
/// permissions/settings, exposes reactive state to the UI and guarantees the
/// legacy SpeechRecognizer/TTS paths stay quiet while Live is active.
class GeminiLiveVoiceService {
  GeminiLiveVoiceService._() {
    _events.receiveBroadcastStream().listen(
      _onNativeEvent,
      onError: (Object error, StackTrace stack) {
        _sessionOpen = false;
        _setStatus(GeminiLiveStatus.error);
        errorMessage.value = AppText.t(
          'Gemini Live ইভেন্ট চ্যানেল সংযোগ বিচ্ছিন্ন হয়েছে।',
          'Gemini Live event channel was disconnected.',
        );
        unawaited(VoiceService.instance.setLiveVoiceActive(false));
      },
    );
  }

  static final GeminiLiveVoiceService instance = GeminiLiveVoiceService._();

  static const MethodChannel _channel =
      MethodChannel('com.privateagent/live_voice');
  static const EventChannel _events =
      EventChannel('com.privateagent/live_voice/events');

  final ValueNotifier<GeminiLiveStatus> status =
      ValueNotifier<GeminiLiveStatus>(GeminiLiveStatus.idle);
  final ValueNotifier<String> userTranscript = ValueNotifier<String>('');
  final ValueNotifier<String> assistantTranscript = ValueNotifier<String>('');
  final ValueNotifier<String?> errorMessage = ValueNotifier<String?>(null);
  final ValueNotifier<String?> statusDetail = ValueNotifier<String?>(null);

  bool _starting = false;
  bool _sessionOpen = false;
  int _startEpoch = 0;

  /// True while the native session exists (including reconnect attempts).
  bool get isActive => _starting || _sessionOpen;
  bool get isStarting => _starting;

  bool get isListening => status.value == GeminiLiveStatus.listening;
  bool get isSpeaking => status.value == GeminiLiveStatus.speaking;

  Future<bool> _ensureMicPermission() async {
    try {
      if (await Permission.microphone.isGranted) return true;
      final result = await Permission.microphone.request();
      return result.isGranted;
    } catch (_) {
      return false;
    }
  }

  String _systemInstruction() {
    final activeLanguage = AppText.isEnglish
        ? 'English'
        : 'Bangla (Bengali)';
    return '''
You are JARVIS, the user's personal AI assistant on Android.
You are speaking live by voice. Be concise, natural, warm and useful.
Prefer short spoken replies unless the user explicitly asks for depth.
Understand both Bangla and English, including mixed Bangla-English speech.
Primary reply language: $activeLanguage.
Do not read out markdown, code fences, URLs or bullet symbols unless needed.
You have device-control tools. When the user asks for a phone action, call the right tool first, then speak the result based on the tool response.
If a tool fails, say so honestly; never claim success.
Risky tools (send_sms, close_app) need the user's spoken confirmation first. Ask, then call again with confirmed=true.
Bangla app names: ইউটিউব=YouTube, হোয়াটসঅ্যাপ=WhatsApp, ক্রোম=Chrome, সেটিংস=Settings, ফেসবুক=Facebook, ম্যাপস=Maps, জিমেইল=Gmail, প্লে স্টোর=Play Store.
${AppText.responseLanguageRule}''';
  }

  /// Starts the real Gemini Live audio-to-audio session.
  Future<bool> startLiveVoice() async {
    if (_starting || _sessionOpen) return false;
    _starting = true;
    final epoch = ++_startEpoch;
    try {
      final settings = SettingsService.instance;
      final key = settings.apiKey.trim();
      if (key.isEmpty) {
        _sessionOpen = false;
        _setError(
          AppText.t(
            'Settings-এ একটি Gemini API key যোগ করুন।',
            'Add a Gemini API key in Settings.',
          ),
        );
        return false;
      }

      if (!await _ensureMicPermission()) {
        _sessionOpen = false;
        if (epoch == _startEpoch) {
          _setError(
            AppText.t(
              'Live Voice-এর জন্য মাইক্রোফোন অনুমতি প্রয়োজন।',
              'Microphone permission is required for Live Voice.',
            ),
          );
        }
        return false;
      }
      // Backgrounding / stop during the permission dialog cancels this start.
      if (epoch != _startEpoch) return false;

      // Stop legacy SpeechRecognizer + any active TTS before opening the mic.
      await VoiceService.instance.setLiveVoiceActive(true);
      if (epoch != _startEpoch) {
        await VoiceService.instance.setLiveVoiceActive(false);
        return false;
      }

      _userClear();
      errorMessage.value = null;
      statusDetail.value = null;
      _sessionOpen = true;
      _setStatus(GeminiLiveStatus.connecting);
      statusDetail.value = AppText.t(
        'Gemini Live-এর সাথে সংযোগ হচ্ছে…',
        'Connecting to Gemini Live…',
      );

      final languages = <String>[];
      final primary = settings.speechLocale.trim();
      if (primary.isNotEmpty) languages.add(primary);
      if (!languages.contains('en-IN')) languages.add('en-IN');

      final started = await _channel.invokeMethod<bool>(
            'startLiveSession',
            {
              'apiKey': key,
              'voice': settings.geminiTtsVoice,
              'languageCodes': languages,
              'systemInstruction': _systemInstruction(),
            },
          ) ??
          false;

      if (epoch != _startEpoch) {
        _sessionOpen = false;
        try {
          await _channel.invokeMethod('stopLiveSession', {
            'reason': 'start cancelled',
          });
        } catch (_) {}
        await VoiceService.instance.setLiveVoiceActive(false);
        return false;
      }
      if (!started) {
        _sessionOpen = false;
        if (status.value != GeminiLiveStatus.error) {
          _setStatus(GeminiLiveStatus.idle);
        }
        statusDetail.value = null;
        await VoiceService.instance.setLiveVoiceActive(false);
        return false;
      }
      return true;
    } on PlatformException catch (e) {
      _sessionOpen = false;
      if (epoch == _startEpoch) {
        _setError(
          AppText.t(
            'Gemini Live চালু করা যায়নি: ${e.message ?? e.code}',
            'Could not start Gemini Live: ${e.message ?? e.code}',
          ),
        );
      }
      await VoiceService.instance.setLiveVoiceActive(false);
      return false;
    } catch (e) {
      _sessionOpen = false;
      if (epoch == _startEpoch) {
        _setError(
          AppText.t(
            'Gemini Live চালু করা যায়নি। আবার চেষ্টা করুন।',
            'Could not start Gemini Live. Please try again.',
          ),
        );
      }
      await VoiceService.instance.setLiveVoiceActive(false);
      return false;
    } finally {
      _starting = false;
    }
  }

  Future<void> stopLiveVoice({String reason = 'user stopped'}) async {
    _startEpoch++;
    try {
      await _channel.invokeMethod('stopLiveSession', {'reason': reason});
    } catch (_) {
      // Native side may already be gone after activity/lifecycle teardown.
    }
    _sessionOpen = false;
    errorMessage.value = null;
    statusDetail.value = null;
    _setStatus(GeminiLiveStatus.idle);
    await VoiceService.instance.setLiveVoiceActive(false);
  }

  /// Called by the app lifecycle observer on pause/stop/detached.
  Future<void> handleAppBackgrounded() async {
    if (!isActive) return;
    await stopLiveVoice(reason: 'app backgrounded');
  }

  static String _strArg(Map<String, dynamic> args, String key) =>
      (args[key] ?? '').toString();

  static double _numArg(Map<String, dynamic> args, String key, {double fallback = 0}) {
    final value = args[key];
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? fallback;
  }

  /// Sends a small event to the floating overlay (no-op when it is not shown).
  Future<void> _pushOverlay(Map<String, dynamic> data) async {
    try {
      if (!await FlutterOverlayWindow.isActive()) return;
      await FlutterOverlayWindow.shareData(jsonEncode(data));
    } catch (_) {}
  }

  Future<void> _handleToolCalls(List<dynamic> calls) async {
    final responses = <Map<String, dynamic>>[];
    for (final raw in calls) {
      if (raw is! Map) continue;
      final call = Map<String, dynamic>.from(raw);
      final id = (call['id'] ?? '').toString();
      final name = (call['name'] ?? '').toString();
      final rawArgs = call['args'];
      final args = rawArgs is Map
          ? Map<String, dynamic>.from(rawArgs)
          : <String, dynamic>{};
      unawaited(_pushOverlay({'type': 'live_status', 'text': name}));
      final result = await _executeLiveTool(name, args);
      responses.add({'id': id, 'name': name, 'response': result});
    }
    if (responses.isEmpty) return;
    try {
      await _channel.invokeMethod<bool>('sendToolResponse', {'responses': responses});
    } catch (e) {
      debugPrint('[LiveVoice] sendToolResponse failed: $e');
    }
  }

  Future<Map<String, dynamic>> _executeLiveTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    try {
      switch (name) {
        case 'open_app':
          final query = _strArg(args, 'app');
          final opened = await AppLauncherService.instance.launch(query);
          return {
            'ok': opened != null,
            'message': opened != null ? 'Opened $opened' : 'App not found'
          };
        case 'close_app':
          if (args['confirmed'] != true) {
            return {
              'ok': false,
              'message': 'Close app needs spoken confirmation first.'
            };
          }
          final query = _strArg(args, 'app');
          final app = await RootService.instance.runAction(
            'list_packages',
            params: const {'thirdPartyOnly': false},
          );
          final packages = (app.data is Map) ? (app.data as Map)['packages'] : null;
          String? pkg;
          if (packages is List) {
            for (final item in packages) {
              if (item is! Map) continue;
              final candidate = item['package']?.toString() ?? '';
              if (candidate.toLowerCase().contains(query.toLowerCase())) {
                pkg = candidate;
                break;
              }
            }
          }
          if (pkg == null) {
            return {'ok': false, 'message': 'App not found'};
          }
          final res = await RootService.instance.runAction(
            'app_force_stop',
            params: {'package': pkg},
          );
          return {'ok': res.success, 'message': res.message};
        case 'run_task':
          final goal = _strArg(args, 'goal');
          if (goal.isEmpty) return {'ok': false, 'message': 'Goal is empty'};
          final status = await TaskExecutor.instance.executeTask(goal);
          return {'ok': status == TaskStatus.success, 'message': status.name};
        case 'tap_text':
          final text = _strArg(args, 'text');
          final nodes = await ScreenAutomationService.instance.dumpScreen();
          final ok = await ScreenAutomationService.instance.clickText(text, nodes: nodes);
          return {'ok': ok, 'message': ok ? 'Tapped' : 'Label not found'};
        case 'type_text':
          final ok = await ScreenAutomationService.instance.typeText(_strArg(args, 'text'));
          return {'ok': ok, 'message': ok ? 'Typed' : 'No focused field'};
        case 'press_key':
          final ok = await ScreenAutomationService.instance.pressKey(_strArg(args, 'key'));
          return {'ok': ok, 'message': ok ? 'Key pressed' : 'Key failed'};
        case 'take_screenshot':
          final shot = await ScreenAutomationService.instance.takeScreenshotBase64();
          return {
            'ok': shot != null,
            'message': shot != null ? 'Screenshot captured' : 'Screenshot failed'
          };
        case 'call_contact':
          final target = _strArg(args, 'name');
          final contacts = await SystemControlService.instance.searchContacts(target);
          String? phone;
          for (final c in contacts) {
            if (c.phone != null && c.phone!.isNotEmpty) {
              phone = c.phone;
              break;
            }
          }
          if (phone == null) return {'ok': false, 'message': 'Contact not found'};
          final ok = await SystemControlService.instance.dial(phone);
          return {'ok': ok, 'message': ok ? 'Dialing $phone' : 'Dial failed'};
        case 'send_sms':
          if (args['confirmed'] != true) {
            return {
              'ok': false,
              'message': 'Sending SMS needs spoken confirmation first.'
            };
          }
          final res = await DeviceControlService.instance.sendSms(
            address: _strArg(args, 'to'),
            body: _strArg(args, 'body'),
          );
          return {
            'ok': res['success'] == true,
            'message': (res['message'] ?? 'SMS attempted').toString()
          };
        case 'set_brightness':
          final raw = _numArg(args, 'level').clamp(0.0, 100.0) / 100.0;
          final ok = await SystemControlService.instance.setBrightness(raw);
          return {'ok': ok, 'message': ok ? 'Brightness set' : 'Brightness failed'};
        case 'set_volume':
          final raw = _numArg(args, 'level').clamp(0.0, 100.0) / 100.0;
          await SystemControlService.instance.setVolume(raw);
          return {'ok': true, 'message': 'Volume set'};
        case 'get_battery':
          final status = await JarvisToolsService.instance.getBatteryStatus();
          return {
            'ok': true,
            'message': 'Battery ${status['level']}%'
          };
        case 'get_time':
          return {
            'ok': true,
            'message': JarvisToolsService.instance.getCurrentDateTime()
          };
        default:
          return {'ok': false, 'message': 'Unknown tool: $name'};
      }
    } catch (e) {
      return {'ok': false, 'message': '$e'};
    }
  }

  void _onNativeEvent(dynamic raw) {
    if (raw is! Map) return;
    final event = Map<String, dynamic>.from(raw);
    final type = (event['type'] ?? '').toString();
    switch (type) {
      case 'toolCall':
        final calls = event['calls'];
        if (calls is List) unawaited(_handleToolCalls(calls));
        break;
      case 'toolCancellation':
        debugPrint('[LiveVoice] tool cancellation received');
        break;
      case 'connecting':
        if (!_sessionOpen) break;
        errorMessage.value = null;
        _setStatus(GeminiLiveStatus.connecting);
        final attempt = (event['attempt'] as num?)?.toInt() ?? 1;
        final retry = (event['retry'] as num?)?.toInt() ?? 0;
        statusDetail.value = attempt > 1 || retry > 0
            ? AppText.t(
                'পুনরায় সংযোগ হচ্ছে… ($attempt)',
                'Reconnecting… ($attempt)',
              )
            : AppText.t(
                'Gemini Live-এর সাথে সংযোগ হচ্ছে…',
                'Connecting to Gemini Live…',
              );
        break;
      case 'connected':
        if (!_sessionOpen) break;
        errorMessage.value = null;
        statusDetail.value = null;
        _setStatus(GeminiLiveStatus.listening);
        break;
      case 'listening':
        if (_sessionOpen && (event['active'] == null || event['active'] == true)) {
          _setStatus(GeminiLiveStatus.listening);
        }
        break;
      case 'audioStarted':
        if (_sessionOpen) _setStatus(GeminiLiveStatus.speaking);
        break;
      case 'userTranscript':
        final text = (event['text'] ?? '').toString();
        if (text.isNotEmpty) userTranscript.value = text;
        break;
      case 'assistantTranscript':
        final text = (event['text'] ?? '').toString();
        if (text.isNotEmpty) {
          assistantTranscript.value = text;
          unawaited(_pushOverlay({'type': 'live_say', 'text': text}));
        }
        break;
      case 'turnComplete':
        // Final transcript chunks already arrived via userTranscript/
        // assistantTranscript; do not overwrite a newer turn's partial text.
        if (_sessionOpen) _setStatus(GeminiLiveStatus.listening);
        break;
      case 'disconnected':
        final willReconnect = event['willReconnect'] == true;
        final reason = (event['reason'] ?? '').toString();
        if (willReconnect) {
          if (!_sessionOpen) break;
          _setStatus(GeminiLiveStatus.connecting);
          final retry = (event['retry'] as num?)?.toInt() ?? 0;
          statusDetail.value = retry > 0
              ? AppText.t(
                  'পুনরায় সংযোগ হচ্ছে… ($retry)',
                  'Reconnecting… ($retry)',
                )
              : AppText.t(
                  'সংযোগ পুনঃস্থাপন হচ্ছে…',
                  'Restoring connection…',
                );
          if (reason.isNotEmpty) {
            debugPrint('[GeminiLive] reconnect: $reason');
          }
        } else {
          if (!_sessionOpen) break;
          _sessionOpen = false;
          statusDetail.value = null;
          if (status.value != GeminiLiveStatus.error) {
            _setStatus(GeminiLiveStatus.idle);
          }
          unawaited(VoiceService.instance.setLiveVoiceActive(false));
        }
        break;
      case 'error':
        if (!_sessionOpen) break;
        _sessionOpen = false;
        final code = (event['code'] ?? '').toString();
        final message = (event['message'] ?? '').toString();
        _setError(_localizedError(code, message));
        unawaited(VoiceService.instance.setLiveVoiceActive(false));
        break;
    }
  }

  void _setStatus(GeminiLiveStatus next) {
    if (status.value != next) status.value = next;
  }

  void _setError(String message) {
    errorMessage.value = message;
    _setStatus(GeminiLiveStatus.error);
  }

  void _userClear() {
    userTranscript.value = '';
    assistantTranscript.value = '';
  }

  String _localizedError(String code, String raw) {
    final message = raw.trim();
    if (AppText.isEnglish) {
      if (message.isNotEmpty) return message;
      return 'Gemini Live disconnected. Please try again.';
    }
    final lower = message.toLowerCase();
    switch (code) {
      case 'AUTH':
        return 'Settings-এ একটি বৈধ Gemini API key যোগ করুন।';
      case 'PERMISSION':
        return 'Live Voice-এর জন্য মাইক্রোফোন অনুমতি প্রয়োজন।';
      case 'AUDIO':
        return 'মাইক্রোফোন ব্যবহার করা যাচ্ছে না। অন্য অ্যাপ মাইক ব্যবহার করছে কি না দেখুন।';
      case 'NETWORK':
      case 'CONNECTION':
        if (lower.contains('rate limit') || lower.contains('quota')) {
          return 'Gemini Live অনুরোধের সীমা পূর্ণ হয়েছে। কিছুক্ষণ পরে চেষ্টা করুন।';
        }
        if (lower.contains('api key') || lower.contains('permission')) {
          return 'Gemini API key গ্রহণ করা হয়নি। Settings-এ key পরীক্ষা করুন।';
        }
        return 'Gemini Live-এর সাথে সংযোগ ব্যর্থ হয়েছে। নেটওয়ার্ক ও API key পরীক্ষা করুন।';
      case 'SERVER':
        if (lower.contains('rate limit') || lower.contains('quota')) {
          return 'Gemini Live অনুরোধের সীমা পূর্ণ হয়েছে। কিছুক্ষণ পরে চেষ্টা করুন।';
        }
        if (lower.contains('rejected') || lower.contains('invalid')) {
          return 'Gemini Live অনুরোধ গ্রহণ করেনি। API key ও মডেল সেটিং পরীক্ষা করুন।';
        }
        return 'Gemini Live সার্ভারে ত্রুটি হয়েছে। আবার চেষ্টা করুন।';
      default:
        return 'Gemini Live সংযোগ বিচ্ছিন্ন হয়েছে। আবার চেষ্টা করুন।';
    }
  }
}
