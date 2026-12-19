import 'package:flutter/foundation.dart';

/// One compact, masked diagnostic record shown in Settings → Debug log.
class JarvisDebugEntry {
  final DateTime time;
  final String kind;
  final String summary;

  const JarvisDebugEntry({
    required this.time,
    required this.kind,
    required this.summary,
  });

  String get formattedTime =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}:'
      '${time.second.toString().padLeft(2, '0')}';
}

/// In-app debug log required by the root-only master prompt (section 9).
///
/// Stores only short summaries. API keys and similar secrets are masked before
/// anything is kept in memory.
class JarvisDebugLogService extends ChangeNotifier {
  JarvisDebugLogService._();
  static final JarvisDebugLogService instance = JarvisDebugLogService._();

  static const int _maxEntries = 200;
  final List<JarvisDebugEntry> _entries = [];

  List<JarvisDebugEntry> get entries => List.unmodifiable(_entries);

  static String mask(String value) {
    var out = value;
    out = out.replaceAll(
      RegExp(r'AIza[0-9A-Za-z_\-]{10,}'),
      'AIza***MASKED***',
    );
    out = out.replaceAll(RegExp(r'ghp_[0-9A-Za-z]{10,}'), 'ghp_***MASKED***');
    out = out.replaceAll(RegExp(r'xox[baprs]-[0-9A-Za-z\-]{10,}'), 'xox***MASKED***');
    out = out.replaceAll(RegExp(r'(api[_-]?key\s*[:=]\s*)[^\s,}]+', caseSensitive: false), r'$1***MASKED***');
    if (out.length > 300) return '${out.substring(0, 300)}…';
    return out;
  }

  void _add(String kind, String summary) {
    _entries.insert(
      0,
      JarvisDebugEntry(time: DateTime.now(), kind: kind, summary: mask(summary)),
    );
    if (_entries.length > _maxEntries) {
      _entries.removeRange(_maxEntries, _entries.length);
    }
    notifyListeners();
  }

  void logGemini({
    String? finishReason,
    int? totalTokens,
    String? intentType,
    String? error,
  }) {
    final bits = <String>[
      if (intentType != null) 'intent=$intentType',
      if (finishReason != null && finishReason.isNotEmpty)
        'finishReason=$finishReason',
      if (totalTokens != null) 'tokens=$totalTokens',
      if (error != null) 'error=$error',
    ];
    _add('GEMINI', bits.join(' | ').isEmpty ? 'call completed' : bits.join(' | '));
  }

  void logRoot({
    required String action,
    int? exitCode,
    String? stdout,
    String? stderr,
    int? elapsedMs,
  }) {
    final output = (stderr != null && stderr.trim().isNotEmpty)
        ? stderr.trim()
        : (stdout ?? '').trim();
    final summary = <String>[
      'action=$action',
      'exit=${exitCode ?? -1}',
      if (elapsedMs != null) '${elapsedMs}ms',
      if (output.isNotEmpty) 'output=${output.replaceAll(RegExp(r'\s+'), ' ')}',
    ].join(' | ');
    _add('ROOT', summary);
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }
}
