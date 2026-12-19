import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'app_localization.dart';
import 'settings_service.dart';

class GeminiTtsException implements Exception {
  final String message;
  const GeminiTtsException(this.message);

  @override
  String toString() => message;
}

/// Gemini native speech synthesis (audio response) over the REST API.
///
/// Uses the existing Flutter `MethodChannel('com.privateagent/native')`
/// audio player; only the synthesis source is new.
class GeminiTtsService {
  GeminiTtsService._();
  static final GeminiTtsService instance = GeminiTtsService._();

  static const String _host = 'https://generativelanguage.googleapis.com';
  static const String _apiVersion = 'v1beta';
  static const MethodChannel _channel =
      MethodChannel('com.privateagent/native');

  final http.Client _client = http.Client();

  /// Synthesizes [text] and writes a playable WAV file into cache.
  ///
  /// Returns null only when no API key is configured. API/network failures
  /// throw [GeminiTtsException] so callers can fall back to Edge/local TTS.
  Future<File?> synthesize(
    String text, {
    String? model,
    String? voice,
    String? languageCode,
  }) async {
    final settings = SettingsService.instance;
    final key = settings.apiKey.trim();
    if (key.isEmpty) return null;

    final clean = text.trim();
    if (clean.isEmpty) return null;

    final selectedModel = model ?? settings.geminiTtsModel;
    final selectedVoice = voice ?? settings.geminiTtsVoice;
    final language = languageCode ?? settings.speechLocale;

    final digest = md5
        .convert(utf8.encode('$selectedModel|$selectedVoice|$language|$clean'))
        .toString();
    final cacheDir = await getTemporaryDirectory();
    final dir = Directory('${cacheDir.path}/jarvis_audio/gemini');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final cached = File('${dir.path}/$digest.wav');
    if (cached.existsSync() && cached.lengthSync() > 1024) {
      return cached;
    }

    final uri = Uri.parse(
      '$_host/$_apiVersion/models/$selectedModel:generateContent',
    );
    final payload = {
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'text': clean,
            }
          ],
        }
      ],
      'generationConfig': {
        'responseModalities': ['AUDIO'],
        'speechConfig': {
          'languageCode': language,
          'voiceConfig': {
            'prebuiltVoiceConfig': {'voiceName': selectedVoice},
          },
        },
      },
    };

    http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': key,
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 75));
    } on TimeoutException {
      throw GeminiTtsException(AppText.t(
        'Gemini TTS অনুরোধের সময়সীমা শেষ হয়েছে।',
        'Gemini TTS request timed out.',
      ));
    } catch (_) {
      throw GeminiTtsException(AppText.t(
        'Gemini TTS-এ নেটওয়ার্ক সমস্যা হয়েছে।',
        'Network error while contacting Gemini TTS.',
      ));
    }

    if (res.statusCode != 200) {
      final detail = _shortDetail(res.body);
      throw GeminiTtsException(AppText.t(
        'Gemini TTS ব্যর্থ হয়েছে (HTTP ${res.statusCode})${detail.isEmpty ? '' : ': $detail'}',
        'Gemini TTS failed (HTTP ${res.statusCode})${detail.isEmpty ? '' : ': $detail'}',
      ));
    }

    final audio = _extractAudio(res.bodyBytes);
    if (audio == null) {
      throw GeminiTtsException(AppText.t(
        'Gemini TTS কোনো অডিও ফেরত দেনি।',
        'Gemini TTS returned no audio.',
      ));
    }

    var bytes = audio.bytes;
    final mime = audio.mimeType.toLowerCase();
    if (mime.contains('l16') || mime.contains('pcm')) {
      final rate = RegExp(r'rate=(\d+)', caseSensitive: false)
              .firstMatch(mime)
              ?.group(1) ??
          '24000';
      final channels = RegExp(r'channels=(\d+)', caseSensitive: false)
              .firstMatch(mime)
              ?.group(1) ??
          '1';
      bytes = _pcm16ToWav(
        bytes,
        sampleRate: int.tryParse(rate) ?? 24000,
        channels: int.tryParse(channels) ?? 1,
      );
    } else if (!mime.contains('wav') && !mime.contains('wave')) {
      throw GeminiTtsException(AppText.t(
        'অসমর্থিত Gemini TTS অডিও ফরম্যাট: $mime',
        'Unsupported Gemini TTS audio format: $mime',
      ));
    }

    if (bytes.length <= 44) {
      throw GeminiTtsException(AppText.t(
        'Gemini TTS অডিও খালি এসেছে।',
        'Gemini TTS returned empty audio.',
      ));
    }

    await cached.writeAsBytes(bytes, flush: true);
    return cached;
  }

  Future<bool> speak(
    String text, {
    String? model,
    String? voice,
    String? languageCode,
  }) async {
    final file = await synthesize(
      text,
      model: model,
      voice: voice,
      languageCode: languageCode,
    );
    if (file == null) return false;
    final played = await _channel.invokeMethod<bool>(
      'playAudioFile',
      {'path': file.path},
    );
    return played == true;
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stopAudio');
    } catch (_) {}
  }

  static _InlineAudio? _extractAudio(Uint8List bodyBytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bodyBytes));
      if (decoded is! Map) return null;
      final candidates = decoded['candidates'];
      if (candidates is! List || candidates.isEmpty) return null;
      final first = candidates.first;
      if (first is! Map) return null;
      final content = first['content'];
      if (content is! Map) return null;
      final parts = content['parts'];
      if (parts is! List) return null;
      for (final part in parts) {
        if (part is! Map) continue;
        final inline = part['inlineData'] ?? part['inline_data'];
        if (inline is! Map) continue;
        final data = inline['data']?.toString();
        if (data == null || data.isEmpty) continue;
        final mime =
            (inline['mimeType'] ?? inline['mime_type'] ?? 'audio/wav').toString();
        try {
          return _InlineAudio(base64Decode(data), mime);
        } catch (_) {
          return null;
        }
      }
    } catch (_) {}
    return null;
  }

  static String _shortDetail(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final message = decoded['error']['message']?.toString() ?? '';
        final clean = message.replaceAll(RegExp(r'\s+'), ' ').trim();
        return clean.length > 160 ? '${clean.substring(0, 160)}…' : clean;
      }
    } catch (_) {}
    return '';
  }

  static Uint8List _pcm16ToWav(
    Uint8List pcm, {
    int sampleRate = 24000,
    int channels = 1,
  }) {
    const bitsPerSample = 16;
    final blockAlign = channels * bitsPerSample ~/ 8;
    final byteRate = sampleRate * blockAlign;
    final out = Uint8List(44 + pcm.length);
    final bd = ByteData.sublistView(out);
    void ascii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        out[offset + i] = value.codeUnitAt(i);
      }
    }

    ascii(0, 'RIFF');
    bd.setUint32(4, 36 + pcm.length, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, 1, Endian.little);
    bd.setUint16(22, channels, Endian.little);
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, byteRate, Endian.little);
    bd.setUint16(32, blockAlign, Endian.little);
    bd.setUint16(34, bitsPerSample, Endian.little);
    ascii(36, 'data');
    bd.setUint32(40, pcm.length, Endian.little);
    out.setRange(44, out.length, pcm);
    return out;
  }
}

class _InlineAudio {
  final Uint8List bytes;
  final String mimeType;
  const _InlineAudio(this.bytes, this.mimeType);
}
