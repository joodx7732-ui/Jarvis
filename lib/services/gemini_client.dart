import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_localization.dart';
import 'jarvis_debug_log_service.dart';
import 'settings_service.dart';

/// Error thrown for any Gemini API failure. [message] is always a
/// user-readable Bangla sentence safe to show in the UI.
class GeminiException implements Exception {
  final String message;
  final int? statusCode;
  const GeminiException(this.message, {this.statusCode});

  @override
  String toString() =>
      statusCode == null ? message : 'HTTP $statusCode: $message';
}

/// Result of a connection test from the Gemini settings screen.
class GeminiTestResult {
  final bool ok;
  final String message;
  const GeminiTestResult(this.ok, this.message);
}

/// Thin REST client for the Google Gemini API (`generativelanguage.googleapis.com`).
///
/// The API key is sent in the `x-goog-api-key` header and is never logged,
/// echoed in error messages, or written to exception text.
class GeminiClient {
  GeminiClient._();
  static final GeminiClient instance = GeminiClient._();

  static const String _host = 'https://generativelanguage.googleapis.com';
  static const String _apiVersion = 'v1beta';

  final http.Client _client = http.Client();

  // ------------------------------------------------------------------
  // Message conversion (OpenAI-style messages -> Gemini contents)
  // ------------------------------------------------------------------

  /// Splits a list of `{role, content}` messages into Gemini's
  /// `systemInstruction` text and `contents` array.
  ///
  /// Roles: `system` -> systemInstruction, `assistant` -> `model`,
  /// `user` -> `user`. Consecutive turns of the same role are merged, which
  /// Gemini requires.
  static Map<String, dynamic> _buildPayload(
    List<Map<String, dynamic>> messages, {
    required int maxTokens,
    required double temperature,
    required bool stream,
    bool jsonMode = false,
    bool noThinking = false,
  }) {
    final systemParts = <String>[];
    final contents = <Map<String, dynamic>>[];

    void addContent(String role, Map<String, dynamic> part) {
      if (contents.isNotEmpty && contents.last['role'] == role) {
        (contents.last['parts'] as List).add(part);
      } else {
        contents.add({
          'role': role,
          'parts': [part],
        });
      }
    }

    for (final msg in messages) {
      final role = (msg['role'] ?? 'user').toString();
      final content = msg['content'];

      if (role == 'system') {
        final text = _contentToText(content);
        if (text.trim().isNotEmpty) systemParts.add(text.trim());
        continue;
      }

      final geminiRole = role == 'assistant' ? 'model' : 'user';

      if (content is String) {
        if (content.isNotEmpty) {
          addContent(geminiRole, {'text': content});
        }
      } else if (content is List) {
        for (final item in content) {
          if (item is! Map) continue;
          final type = item['type']?.toString();
          if (type == 'text') {
            addContent(geminiRole, {'text': '${item['text'] ?? ''}'});
          } else if (type == 'image_url') {
            final inline = _toInlineData(item['image_url']);
            if (inline != null) addContent(geminiRole, {'inline_data': inline});
          }
        }
      }
    }

    // Gemini requires the first content turn to be `user`.
    if (contents.isNotEmpty && contents.first['role'] != 'user') {
      contents.insert(0, {
        'role': 'user',
        'parts': [
          {'text': '(শুরু)'}
        ]
      });
    }

    final payload = <String, dynamic>{
      'contents': contents,
      'generationConfig': <String, dynamic>{
        'temperature': temperature,
        'maxOutputTokens': maxTokens,
        if (jsonMode) 'responseMimeType': 'application/json',
        if (noThinking) 'thinkingConfig': {'thinkingBudget': 0},
      },
    };
    if (systemParts.isNotEmpty) {
      payload['systemInstruction'] = {
        'parts': [
          {'text': systemParts.join('\n\n')}
        ]
      };
    }
    return payload;
  }

  static String _contentToText(dynamic content) {
    if (content is String) return content;
    if (content is List) {
      return content
          .map((e) => e is Map ? '${e['text'] ?? ''}' : '$e')
          .join('\n');
    }
    return content?.toString() ?? '';
  }

  /// Converts an OpenAI-style `image_url` entry into Gemini `inline_data`.
  static Map<String, String>? _toInlineData(dynamic imageUrl) {
    String? url;
    if (imageUrl is String) {
      url = imageUrl;
    } else if (imageUrl is Map) {
      url = imageUrl['url']?.toString();
    }
    if (url == null || url.isEmpty) return null;

    String mime = 'image/jpeg';
    String data = url;
    final comma = url.indexOf(',');
    if (url.startsWith('data:') && comma != -1) {
      final header = url.substring(5, comma); // image/png;base64
      mime = header.split(';').first;
      data = url.substring(comma + 1);
    }
    return {'mime_type': mime, 'data': data};
  }

  // ------------------------------------------------------------------
  // Public API
  // ------------------------------------------------------------------

  /// One-shot generation. Returns the model's text reply.
  Future<String> generate({
    required List<Map<String, dynamic>> messages,
    String? model,
    int? maxTokens,
    bool jsonMode = false,
    bool noThinking = false,
  }) async {
    final settings = SettingsService.instance;
    final key = settings.apiKey.trim();
    if (key.isEmpty) {
      throw GeminiException(AppText.t(
        'Gemini API কী সেট করা নেই। সেটিংস → Gemini থেকে কী যোগ করুন।',
        'Gemini API key is not set. Add one in Settings → Gemini.',
      ));
    }
    final selectedModel = (model ?? settings.geminiModel).trim();
    if (selectedModel.isEmpty) {
      throw GeminiException(AppText.t(
        'Gemini মডেল নির্বাচন করা হয়নি।',
        'No Gemini model is selected.',
      ));
    }
    final effectiveMax = maxTokens ?? settings.maxTokens;
    final uri = Uri.parse(
      '$_host/$_apiVersion/models/$selectedModel:generateContent',
    );

    Future<String> postOnce({
      required int tokenLimit,
      required bool retryPass,
      required bool skipThinking,
    }) async {
      final payload = _buildPayload(
        messages,
        maxTokens: tokenLimit,
        temperature: settings.temperature,
        stream: false,
        jsonMode: jsonMode,
        noThinking: noThinking && !skipThinking && (retryPass || selectedModel.contains('2.5')),
      );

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
            .timeout(const Duration(seconds: 90));
      } on TimeoutException {
        throw GeminiException(AppText.t(
            'Gemini অনুরোধ সময়সীমা (৯০ সেকেন্ড) ছাড়িয়ে গেছে। আবার চেষ্টা করুন।',
            'The Gemini request timed out after 90 seconds. Try again.'));
      } catch (e) {
        throw GeminiException(AppText.t(
          'নেটওয়ার্ক সমস্যা: ইন্টারনেট সংযোগ যাচাই করুন। ($e)',
          'Network error: check your internet connection. ($e)',
        ));
      }

      if (res.statusCode != 200) {
        throw _mapHttpError(res.statusCode, res.body);
      }

      try {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is! Map) {
          throw GeminiException(AppText.t(
            'Gemini থেকে অপ্রত্যাশিত উত্তর এসেছে।',
            'Gemini returned an unexpected response.',
          ));
        }
        final candidates = decoded['candidates'];
        String? finishReason;
        int? totalTokens;
        if (candidates is List && candidates.isNotEmpty && candidates.first is Map) {
          finishReason = candidates.first['finishReason']?.toString();
        }
        final usage = decoded['usageMetadata'];
        if (usage is Map) {
          totalTokens = (usage['totalTokenCount'] as num?)?.toInt();
        }
        JarvisDebugLogService.instance.logGemini(
          finishReason: finishReason,
          totalTokens: totalTokens,
        );
        final text = _extractText(decoded);
        if (text != null && text.trim().isNotEmpty) return text;
        throw _emptyResponseError(decoded);
      } on GeminiException catch (e) {
        JarvisDebugLogService.instance.logGemini(error: e.message);
        rethrow;
      } catch (e) {
        JarvisDebugLogService.instance.logGemini(error: '$e');
        throw GeminiException(AppText.t(
          'Gemini উত্তর বিশ্লেষণ করা যায়নি: $e',
          'Could not parse the Gemini response: $e',
        ));
      }
    }

    try {
      return await postOnce(
        tokenLimit: effectiveMax,
        retryPass: false,
        skipThinking: false,
      );
    } on GeminiException catch (first) {
      final msg = first.message.toLowerCase();
      if (msg.contains('thinkingconfig')) {
        return postOnce(
          tokenLimit: effectiveMax,
          retryPass: false,
          skipThinking: true,
        );
      }
      final retryable = jsonMode ||
          noThinking ||
          msg.contains('max_tokens') ||
          msg.contains('ran out of tokens') ||
          msg.contains('empty reply');
      if (!retryable) rethrow;
      return postOnce(
        tokenLimit: effectiveMax < 1024 ? 2048 : effectiveMax + 1024,
        retryPass: true,
        skipThinking: false,
      );
    }
  }

  /// Streaming generation (SSE). Yields text chunks as they arrive.
  Stream<String> stream({
    required List<Map<String, dynamic>> messages,
    String? model,
  }) async* {
    final settings = SettingsService.instance;
    final key = settings.apiKey.trim();
    if (key.isEmpty) {
      throw GeminiException(AppText.t(
        'Gemini API কী সেট করা নেই। সেটিংস → Gemini থেকে কী যোগ করুন।',
        'Gemini API key is not set. Add one in Settings → Gemini.',
      ));
    }
    final selectedModel = (model ?? settings.geminiModel).trim();
    final uri = Uri.parse(
      '$_host/$_apiVersion/models/$selectedModel:streamGenerateContent?alt=sse',
    );
    final payload = _buildPayload(
      messages,
      maxTokens: settings.maxTokens,
      temperature: settings.temperature,
      stream: true,
    );

    final request = http.Request('POST', uri)
      ..headers.addAll({
        'Content-Type': 'application/json',
        'x-goog-api-key': key,
      })
      ..body = jsonEncode(payload);

    http.StreamedResponse res;
    try {
      res = await _client.send(request).timeout(const Duration(seconds: 45));
    } on TimeoutException {
      throw GeminiException(AppText.t(
        'Gemini স্ট্রিম সংযোগ সময়সীমা ছাড়িয়ে গেছে।',
        'The Gemini streaming connection timed out.',
      ));
    } catch (e) {
      throw GeminiException(AppText.t(
        'নেটওয়ার্ক সমস্যা: ইন্টারনেট সংযোগ যাচাই করুন। ($e)',
        'Network error: check your internet connection. ($e)',
      ));
    }

    if (res.statusCode != 200) {
      final body = await res.stream.bytesToString();
      throw _mapHttpError(res.statusCode, body);
    }

    var buffer = '';
    await for (final chunk in res.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (buffer.contains('\n')) {
        final nl = buffer.indexOf('\n');
        final line = buffer.substring(0, nl).trim();
        buffer = buffer.substring(nl + 1);
        if (line.isEmpty || line.startsWith(':')) continue;
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data.isEmpty || data == '[DONE]') continue;
        try {
          final json = jsonDecode(data);
          if (json is Map) {
            final text = _extractText(json);
            if (text != null && text.isNotEmpty) yield text;
          }
        } catch (_) {
          // Ignore malformed/partial SSE fragments.
        }
      }
    }
  }

  /// Verifies the API key and model with a tiny request.
  Future<GeminiTestResult> testConnection({
    required String apiKey,
    required String model,
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) {
      return GeminiTestResult(
        false,
        AppText.t('API কী খালি। কী যোগ করুন।', 'API key is empty. Add a key.'),
      );
    }
    final uri = Uri.parse(
      '$_host/$_apiVersion/models/${model.trim()}:generateContent',
    );
    try {
      final res = await _client
          .post(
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
                    {'text': 'Reply with the single word: OK'}
                  ]
                }
              ],
              'generationConfig': {'maxOutputTokens': 8, 'temperature': 0},
            }),
          )
          .timeout(const Duration(seconds: 30));

      if (res.statusCode != 200) {
        final err = _mapHttpError(res.statusCode, res.body);
        return GeminiTestResult(false, err.message);
      }
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      final text = decoded is Map ? _extractText(decoded) : null;
      if (text != null && text.trim().isNotEmpty) {
        return GeminiTestResult(
            true,
            AppText.t('সংযোগ সফল হয়েছে। Gemini উত্তর দিচ্ছে।',
                'Connection succeeded. Gemini is responding.'));
      }
      return GeminiTestResult(
        false,
        AppText.t('উত্তর খালি এসেছে। মডেল নাম যাচাই করুন।',
            'The reply was empty. Check the model name.'),
      );
    } on TimeoutException {
      return GeminiTestResult(
        false,
        AppText.t('সংযোগ পরীক্ষা সময়সীমা ছাড়িয়ে গেছে।',
            'The connection test timed out.'),
      );
    } catch (e) {
      return GeminiTestResult(
        false,
        AppText.t('নেটওয়ার্ক সমস্যা: সংযোগ যাচাই করুন। ($e)',
            'Network error: check the connection. ($e)'),
      );
    }
  }

  // ------------------------------------------------------------------
  // Response parsing
  // ------------------------------------------------------------------

  static String? _extractText(Map decoded) {
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final first = candidates.first;
    if (first is! Map) return null;
    final content = first['content'];
    if (content is! Map) return null;
    final parts = content['parts'];
    if (parts is! List) return null;
    final buffer = StringBuffer();
    for (final part in parts) {
      if (part is Map && part['text'] is String) {
        buffer.write(part['text']);
      }
    }
    final text = buffer.toString();
    return text.isEmpty ? null : text;
  }

  static GeminiException _emptyResponseError(Map decoded) {
    final candidates = decoded['candidates'];
    String? finishReason;
    if (candidates is List && candidates.isNotEmpty && candidates.first is Map) {
      finishReason = candidates.first['finishReason']?.toString();
    }
    if (finishReason == 'MAX_TOKENS') {
      return GeminiException(AppText.t(
        'মডেল সম্পূর্ণ উত্তর দেওয়ার আগেই টোকেন সীমা শেষ হয়ে গেছে। '
        'সেটিংসে Max tokens বাড়ান।',
        'The model ran out of tokens before finishing. '
        'Increase Max tokens in Settings.',
      ));
    }
    if (finishReason == 'SAFETY' || finishReason == 'BLOCKLIST') {
      return GeminiException(AppText.t(
          'নিরাপত্তা ফিল্টারের কারণে Gemini উত্তর দেয়নি। প্রশ্নটি অন্যভাবে করুন।',
          'Gemini did not answer because of a safety filter. Rephrase the prompt.'));
    }
    final feedback = decoded['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] != null) {
      return GeminiException(AppText.t(
          'Gemini অনুরোধটি ব্লক করেছে (blockReason)। প্রশ্নটি অন্যভাবে করুন।',
          'Gemini blocked the request (blockReason). Rephrase the prompt.'));
    }
    if (finishReason != null && finishReason.isNotEmpty) {
      return GeminiException(AppText.t(
        'Gemini খালি উত্তর দিয়েছে ($finishReason)।',
        'Gemini returned an empty reply ($finishReason).',
      ));
    }
    return GeminiException(AppText.t(
      'Gemini খালি উত্তর দিয়েছে।',
      'Gemini returned an empty reply.',
    ));
  }

  /// Maps HTTP status codes to user-safe, localized messages. The API key is
  /// never included; only a short trimmed error detail is appended.
  static GeminiException _mapHttpError(int status, String body) {
    final detail = _shortErrorDetail(body);
    String message;
    switch (status) {
      case 400:
        message = AppText.t(
          'অনুরোধ সঠিক নয় (400)। মডেল নাম ও প্যারামিটার যাচাই করুন।',
          'The request is invalid (400). Check the model name and parameters.',
        );
        break;
      case 401:
        message = AppText.t(
          'API কী সঠিক নয় বা মেয়াদোত্তীর্ণ (401)। সেটিংসে কী পুনরায় যাচাই করুন।',
          'The API key is invalid or expired (401). Recheck it in Settings.',
        );
        break;
      case 403:
        message = AppText.t(
          'এই API কী দিয়ে অনুমতি নেই (403)। কী ও বিলিং অবস্থা যাচাই করুন।',
          'This API key is not authorized (403). Check the key and billing status.',
        );
        break;
      case 404:
        message = AppText.t(
          'নির্বাচিত মডেল পাওয়া যায়নি (404)। অন্য Gemini মডেল বেছে নিন।',
          'The selected model was not found (404). Choose another Gemini model.',
        );
        break;
      case 429:
        message = AppText.t(
          'Too many requests (429)। একটু পর আবার চেষ্টা করুন, অথবা '
              'অন্য মডেল বেছে নিন।',
          'Too many requests (429). Try again shortly or choose another model.',
        );
        break;
      default:
        if (status >= 500) {
          message = AppText.t(
            'Gemini সার্ভারে সমস্যা হয়েছে ($status)। কিছুক্ষণ পর আবার চেষ্টা করুন।',
            'Gemini server error ($status). Try again in a moment.',
          );
        } else {
          message = AppText.t(
            'Gemini অনুরোধ ব্যর্থ হয়েছে (HTTP $status)।',
            'The Gemini request failed (HTTP $status).',
          );
        }
    }
    if (detail.isNotEmpty) {
      return GeminiException('$message [$detail]', statusCode: status);
    }
    return GeminiException(message, statusCode: status);
  }

  static String _shortErrorDetail(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final msg = decoded['error']['message']?.toString() ?? '';
        final clean = msg.replaceAll(RegExp(r'\s+'), ' ').trim();
        return clean.length > 160 ? '${clean.substring(0, 160)}…' : clean;
      }
    } catch (_) {}
    final clean = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean.length > 160 ? '${clean.substring(0, 160)}…' : clean;
  }
}
