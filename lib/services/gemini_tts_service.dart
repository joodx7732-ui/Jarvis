import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'settings_service.dart';

/// Gemini-only speech synthesis. There is deliberately no platform/Edge TTS fallback.
class GeminiTtsService {
  GeminiTtsService._();
  static final GeminiTtsService instance = GeminiTtsService._();

  static const String _model = 'gemini-3.8-flash-lite-tts';
  final AudioPlayer _player = AudioPlayer();
  bool _ready = false;

  Future<bool> speak(String text, {String? languageCode}) async {
    final clean = text.trim();
    if (clean.isEmpty) return false;

    final key = SettingsService.instance.geminiTtsApiKey.trim();
    if (key.isEmpty) {
      debugPrint('[GeminiTts] Add a Gemini TTS API key in Settings.');
      return false;
    }

    try {
      await stop();
      final lang = languageCode ?? SettingsService.instance.appLanguageTtsCode;
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$_model:generateContent',
      );
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': key,
        },
        body: jsonEncode({
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': clean}
              ]
            }
          ],
          'generationConfig': {
            'responseModalities': ['AUDIO'],
            'speechConfig': {
              'languageCode': lang,
              'voiceConfig': {
                'prebuiltVoiceConfig': {'voiceName': 'Kore'}
              }
            }
          }
        }),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint('[GeminiTts] HTTP ${response.statusCode}: ${response.body}');
        return false;
      }

      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final candidates = decoded['candidates'] as List<dynamic>? ?? const [];
      if (candidates.isEmpty) return false;
      final content = candidates.first['content'] as Map<String, dynamic>?;
      final parts = content?['parts'] as List<dynamic>? ?? const [];
      String? audioBase64;
      for (final part in parts) {
        if (part is Map && part['inlineData'] is Map) {
          final data = (part['inlineData'] as Map)['data'];
          if (data is String && data.isNotEmpty) {
            audioBase64 = data;
            break;
          }
        }
      }
      if (audioBase64 == null) {
        debugPrint('[GeminiTts] Response contained no audio data.');
        return false;
      }

      final audioBytes = base64Decode(audioBase64);
      final completed = _player.onPlayerComplete.first;
      await _player.play(BytesSource(audioBytes), volume: 1.0);
      _ready = true;
      await completed.timeout(
        const Duration(minutes: 3),
        onTimeout: () {},
      );
      return true;
    } catch (e, stack) {
      debugPrint('[GeminiTts] Synthesis/playback failed: $e\n$stack');
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _player.dispose();
    _ready = false;
  }
}
