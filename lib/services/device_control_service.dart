import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'root_service.dart';

/// One file-system entry returned by the root file manager.
class DeviceFileEntry {
  final String name;
  final String path;
  final String type;
  final bool isDirectory;
  final int size;
  final int modified;

  const DeviceFileEntry({
    required this.name,
    required this.path,
    required this.type,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });

  factory DeviceFileEntry.fromMap(Map<dynamic, dynamic> map) {
    final type = (map['type'] ?? 'file').toString();
    return DeviceFileEntry(
      name: (map['name'] ?? '').toString(),
      path: (map['path'] ?? '').toString(),
      type: type,
      isDirectory: map['isDirectory'] == true || type == 'directory',
      size: (map['size'] as num?)?.toInt() ?? 0,
      modified: (map['modified'] as num?)?.toInt() ?? 0,
    );
  }

  String get formattedSize {
    if (isDirectory) return '<dir>';
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    if (size < 1024 * 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// Installed package record with its APK path when available.
class RemotePackageInfo {
  final String packageName;
  final String apkPath;
  final String label;

  const RemotePackageInfo({
    required this.packageName,
    this.apkPath = '',
    this.label = '',
  });

  factory RemotePackageInfo.fromMap(Map<dynamic, dynamic> map) {
    return RemotePackageInfo(
      packageName: (map['package'] ?? '').toString(),
      apkPath: (map['apkPath'] ?? '').toString(),
      label: (map['name'] ?? map['label'] ?? '').toString(),
    );
  }
}

/// High-level bridge for device-wide file management, APK lifecycle,
/// SMS/notification replies and foreground-app discovery.
///
/// All privileged operations go through the native [RootActions] allowlist;
/// SMS and notification replies go through `com.privateagent/native`.
class DeviceControlService {
  DeviceControlService._();
  static final DeviceControlService instance = DeviceControlService._();

  static const String internalStorage = '/storage/emulated/0';
  static const MethodChannel _native =
      MethodChannel('com.privateagent/native');

  String? _lastError;
  String? get lastError => _lastError;

  // ------------------------------------------------------------------
  // Minimal PDF helpers (text PDFs created or edited by JARVIS)
  // ------------------------------------------------------------------

  static String _pdfSafeText(String text) {
    return text.replaceAll(RegExp(r'[^\x20-\x7E\n\r\t]'), '?');
  }

  static String _pdfEscape(String text) => text
      .replaceAll('\\', '\\\\')
      .replaceAll('(', r'\(')
      .replaceAll(')', r'\)');

  static List<String> _wrapPdfLines(String text, {int width = 92}) {
    final safe = _pdfSafeText(text).replaceAll('\r', '');
    final lines = <String>[];
    for (final raw in safe.split('\n')) {
      var line = raw;
      if (line.isEmpty) {
        lines.add('');
        continue;
      }
      while (line.length > width) {
        var cut = line.lastIndexOf(' ', width);
        if (cut <= 0) cut = width;
        lines.add(line.substring(0, cut));
        line = line.substring(cut).trimLeft();
      }
      lines.add(line);
    }
    if (lines.isEmpty) lines.add('');
    return lines;
  }

  /// Builds a small standards-compliant PDF containing [text] using the
  /// built-in Courier font. Used when the user asks JARVIS to create or edit
  /// a `.pdf` file directly.
  static String _buildSimplePdf(String text) {
    final allLines = _wrapPdfLines(text);
    const linesPerPage = 38;
    final pages = <List<String>>[];
    for (var i = 0; i < allLines.length; i += linesPerPage) {
      pages.add(allLines.skip(i).take(linesPerPage).toList());
    }

    final pageIds = <int>[];
    final contentIds = <int>[];
    for (var i = 0; i < pages.length; i++) {
      pageIds.add(4 + (i * 2));
      contentIds.add(5 + (i * 2));
    }
    final objectCount = 3 + (pages.length * 2);

    final objects = <String>[
      '<< /Type /Catalog /Pages 2 0 R >>',
      "<< /Type /Pages /Kids [${pageIds.map((id) => '$id 0 R').join(' ')}] /Count ${pages.length} >>",
      '<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>',
    ];
    for (var i = 0; i < pages.length; i++) {
      final content = StringBuffer('BT /F1 11 Tf 50 742 Td 14 TL\n');
      for (final line in pages[i]) {
        content.writeln('(${_pdfEscape(line)}) Tj T*');
      }
      content.write('ET');
      objects.add(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
        '/Resources << /Font << /F1 3 0 R >> >> /Contents ${contentIds[i]} 0 R >>',
      );
      objects.add(
        '<< /Length ${content.length} >>\nstream\n$content\nendstream',
      );
    }

    final buffer = StringBuffer('%PDF-1.4\n');
    final offsets = <int>[];
    for (var i = 0; i < objects.length; i++) {
      offsets.add(buffer.length);
      buffer.writeln('${i + 1} 0 obj');
      buffer.writeln(objects[i]);
      buffer.writeln('endobj');
    }
    final xrefOffset = buffer.length;
    buffer.writeln('xref');
    buffer.writeln('0 ${objectCount + 1}');
    buffer.writeln('0000000000 65535 f ');
    for (final offset in offsets) {
      buffer.writeln("${offset.toString().padLeft(10, '0')} 00000 n ");
    }
    buffer.writeln('trailer');
    buffer.writeln('<< /Size ${objectCount + 1} /Root 1 0 R >>');
    buffer.writeln('startxref');
    buffer.writeln(xrefOffset);
    buffer.writeln('%%EOF');
    return buffer.toString();
  }

  /// Best-effort text extraction from uncompressed PDF content streams.
  /// Returns an empty string when streams are compressed or no text is found.
  static String extractPdfText(String base64Payload) {
    try {
      final bytes = base64Decode(base64Payload);
      final raw = String.fromCharCodes(bytes);
      final buffer = StringBuffer();
      final tj = RegExp(r'\((?:\\.|[^\\)])*\)\s*Tj');
      for (final match in tj.allMatches(raw)) {
        final token = match.group(0) ?? '';
        final start = token.indexOf('(');
        final end = token.lastIndexOf(')');
        if (start < 0 || end <= start) continue;
        buffer.writeln(_unescapePdfString(token.substring(start + 1, end)));
      }
      final array = RegExp(r'\[(.*?)\]\s*TJ', dotAll: true);
      for (final match in array.allMatches(raw)) {
        final body = match.group(1) ?? '';
        final parts = <String>[];
        for (final p in RegExp(r'\((?:\\.|[^\\)])*\)').allMatches(body)) {
          final token = p.group(0) ?? '';
          parts.add(_unescapePdfString(token.substring(1, token.length - 1)));
        }
        if (parts.isNotEmpty) buffer.writeln(parts.join());
      }
      return buffer
          .toString()
          .replaceAll(RegExp(r'\n{3,}'), '\n\n')
          .trim();
    } catch (_) {
      return '';
    }
  }

  static String _unescapePdfString(String value) => value
      .replaceAllMapped(RegExp(r'\\([()\\])'), (m) => m.group(1) ?? '')
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\r', '\r')
      .replaceAll(r'\t', '\t');

  // ------------------------------------------------------------------
  // Path normalization
  // ------------------------------------------------------------------

  String normalizePath(String raw) {
    var p = raw.trim();
    if (p.isEmpty) return internalStorage;
    p = p.replaceAll(RegExp(r'^["\x27`]+|["\x27`]+$'), '').trim();
    if (p.startsWith('file://')) p = p.substring('file://'.length);
    if (p == '~') return internalStorage;
    if (p.startsWith('~/')) p = '$internalStorage/${p.substring(2)}';

    final lower = p.toLowerCase();
    if (lower == 'internal storage' ||
        lower == 'internal' ||
        lower == 'sdcard' ||
        lower == 'storage') {
      return internalStorage;
    }
    if (lower.startsWith('internal storage/')) {
      p = '$internalStorage/${p.substring('internal storage/'.length)}';
    } else if (lower.startsWith('sdcard/')) {
      p = '/$p';
    } else if (lower.startsWith('storage/')) {
      p = '/$p';
    } else if (!p.startsWith('/')) {
      final first = p.split('/').first;
      final folders = {
        'download',
        'downloads',
        'documents',
        'dcim',
        'pictures',
        'music',
        'movies',
        'whatsapp',
        'android',
        'alarms',
        'notifications',
        'podcasts',
        'recordings',
        'ringtones',
      };
      if (folders.contains(first.toLowerCase())) {
        final normalized = first.toLowerCase() == 'downloads'
            ? 'Download'
            : first;
        p = '$internalStorage/$normalized${p.substring(first.length)}';
      } else if (!p.contains('/') && p.contains('.')) {
        // Bare filename with an extension defaults to the Download folder.
        p = '$internalStorage/Download/$p';
      } else {
        p = '$internalStorage/$p';
      }
    }
    p = p.replaceAll(RegExp(r'/{2,}'), '/');
    return p;
  }

  Map<String, dynamic> _map(dynamic value) {
    if (value is Map) {
      return value.map((k, v) => MapEntry('$k', v));
    }
    return <String, dynamic>{};
  }

  List<Map<String, dynamic>> _mapList(dynamic value) {
    if (value is! List) return const [];
    return value.whereType<Map>().map(_map).toList(growable: false);
  }

  // ------------------------------------------------------------------
  // Files
  // ------------------------------------------------------------------

  Future<List<DeviceFileEntry>> listFiles(
    String path, {
    int limit = 200,
  }) async {
    final res = await RootService.instance.runAction(
      'list_files',
      params: {
        'path': normalizePath(path),
        'limit': limit,
      },
    );
    if (!res.success) {
      _lastError = res.message;
      return const [];
    }
    _lastError = null;
    final data = _map(res.data);
    return _mapList(data['entries'])
        .map(DeviceFileEntry.fromMap)
        .toList(growable: false);
  }

  Future<List<DeviceFileEntry>> searchFiles(
    String query, {
    String path = internalStorage,
    int limit = 100,
  }) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];
    final res = await RootService.instance.runAction(
      'search_files',
      params: {
        'query': clean,
        'path': normalizePath(path),
        'limit': limit,
      },
    );
    if (!res.success) {
      _lastError = res.message;
      return const [];
    }
    _lastError = null;
    final data = _map(res.data);
    return _mapList(data['entries'])
        .map(DeviceFileEntry.fromMap)
        .toList(growable: false);
  }

  /// Returns `{success, path, size, isText, text?, base64?, error?}`.
  Future<Map<String, dynamic>> readFile(
    String path, {
    bool includeBase64 = false,
  }) async {
    final normalized = normalizePath(path);
    final res = await RootService.instance.runAction(
      'read_file',
      params: {
        'path': normalized,
        'includeBase64':
            includeBase64 || normalized.toLowerCase().endsWith('.pdf'),
      },
    );
    if (!res.success) {
      _lastError = res.message;
      return {
        'success': false,
        'path': normalized,
        'error': res.error ?? 'read_failed',
        'message': res.message,
      };
    }
    _lastError = null;
    final data = _map(res.data);
    final isPdf = normalized.toLowerCase().endsWith('.pdf');
    final result = <String, dynamic>{
      'success': true,
      'path': normalized,
      ...data,
    };
    if (isPdf) {
      final encoded = (data['base64'] ?? '').toString();
      if (encoded.isNotEmpty) {
        final pdfText = extractPdfText(encoded);
        if (pdfText.isNotEmpty) {
          result['pdfText'] = pdfText;
          result['text'] ??= pdfText;
        }
      }
    }
    return result;
  }

  Future<bool> writeFile(
    String path, {
    required String content,
    bool append = false,
    bool base64 = false,
    bool mkdirs = true,
  }) async {
    final normalized = normalizePath(path);
    final isPdfWrite = normalized.toLowerCase().endsWith('.pdf') &&
        !base64 &&
        !append;
    final payload = isPdfWrite ? _buildSimplePdf(content) : content;
    final payloadBase64 = isPdfWrite || base64;
    final res = await RootService.instance.runAction(
      'write_file',
      params: {
        'path': normalized,
        'content': payload,
        'append': append,
        'base64': payloadBase64,
        'mkdirs': mkdirs,
      },
    );
    _lastError = res.success ? null : res.message;
    return res.success;
  }

  Future<bool> deleteFile(String path, {bool recursive = false}) async {
    final normalized = normalizePath(path);
    final res = await RootService.instance.runAction(
      'delete_file',
      params: {
        'path': normalized,
        'recursive': recursive,
      },
    );
    _lastError = res.success ? null : res.message;
    return res.success;
  }

  Future<bool> makeDir(String path) async {
    final res = await RootService.instance.runAction(
      'make_dir',
      params: {'path': normalizePath(path)},
    );
    _lastError = res.success ? null : res.message;
    return res.success;
  }

  Future<bool> copyPath(
    String source,
    String destination, {
    bool recursive = true,
  }) async {
    final res = await RootService.instance.runAction(
      'copy_file',
      params: {
        'source': normalizePath(source),
        'destination': normalizePath(destination),
        'recursive': recursive,
      },
    );
    _lastError = res.success ? null : res.message;
    return res.success;
  }

  Future<bool> movePath(
    String source,
    String destination, {
    bool recursive = true,
  }) async {
    final res = await RootService.instance.runAction(
      'move_file',
      params: {
        'source': normalizePath(source),
        'destination': normalizePath(destination),
        'recursive': recursive,
      },
    );
    _lastError = res.success ? null : res.message;
    return res.success;
  }

  Future<List<String>> storageRoots() async {
    final res =
        await RootService.instance.runAction('storage_roots', params: const {});
    if (!res.success) return const [];
    final data = _map(res.data);
    final paths = data['paths'];
    if (paths is List) {
      return paths.map((e) => e.toString()).toList(growable: false);
    }
    return const [];
  }

  // ------------------------------------------------------------------
  // Packages / APK install & uninstall
  // ------------------------------------------------------------------

  Future<bool> installApk(String path) async {
    final normalized = normalizePath(path);
    final res = await RootService.instance.runAction(
      'install_apk',
      params: {'path': normalized},
    );
    _lastError = res.success
        ? null
        : (res.stderr.isNotEmpty ? res.stderr : res.message);
    return res.success;
  }

  Future<bool> uninstallPackage(
    String packageName, {
    bool keepData = false,
  }) async {
    final res = await RootService.instance.runAction(
      'uninstall_package',
      params: {
        'package': packageName.trim(),
        'keepData': keepData,
      },
    );
    _lastError = res.success
        ? null
        : (res.stderr.isNotEmpty ? res.stderr : res.message);
    return res.success;
  }

  Future<List<RemotePackageInfo>> listPackages({
    bool thirdPartyOnly = true,
  }) async {
    final res = await RootService.instance.runAction(
      'list_packages',
      params: {'thirdPartyOnly': thirdPartyOnly},
    );
    if (!res.success) {
      _lastError = res.message;
      return const [];
    }
    final data = _map(res.data);
    return _mapList(data['packages'])
        .map(RemotePackageInfo.fromMap)
        .where((p) => p.packageName.isNotEmpty)
        .toList(growable: false);
  }

  /// Loads installed launcher apps from PackageManager with labels.
  Future<List<RemotePackageInfo>> installedApps({int limit = 1000}) async {
    try {
      final raw = await _native.invokeListMethod<dynamic>(
        'getInstalledApps',
        {'limit': limit},
      );
      return _mapList(raw)
          .map(RemotePackageInfo.fromMap)
          .where((p) => p.packageName.isNotEmpty)
          .toList(growable: false);
    } catch (e) {
      debugPrint('[DeviceControlService] installedApps failed: $e');
      return const [];
    }
  }

  /// Resolves a human app name (or package name) to a package id.
  Future<RemotePackageInfo?> resolveInstalledApp(String query) async {
    final q = query.trim();
    if (q.isEmpty) return null;
    final lower = q.toLowerCase();
    final apps = await installedApps();
    for (final app in apps) {
      if (app.packageName.toLowerCase() == lower) return app;
    }
    RemotePackageInfo? partial;
    for (final app in apps) {
      final label = app.label.toLowerCase();
      if (label == lower) return app;
      if (partial == null &&
          (label.contains(lower) || lower.contains(label))) {
        partial = app;
      }
    }
    if (partial != null) return partial;
    if (RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$').hasMatch(q)) {
      return RemotePackageInfo(packageName: q);
    }
    return null;
  }

  Future<Map<String, dynamic>> foregroundApp() async {
    final res =
        await RootService.instance.runAction('foreground_app', params: const {});
    if (!res.success) {
      _lastError = res.message;
      return {
        'success': false,
        'package': '',
        'error': res.error ?? 'foreground_failed',
        'message': res.message,
      };
    }
    final data = _map(res.data);
    final pkg = (data['package'] ?? '').toString();
    var label = pkg;
    if (pkg.isNotEmpty) {
      final app = await resolveInstalledApp(pkg);
      if (app != null && app.label.isNotEmpty) label = app.label;
    }
    return {
      'success': true,
      'package': pkg,
      'label': label,
      ...data,
    };
  }

  // ------------------------------------------------------------------
  // SMS / notifications
  // ------------------------------------------------------------------

  Future<Map<String, dynamic>> sendSms({
    required String address,
    required String body,
  }) async {
    try {
      final res = await _native.invokeMethod<dynamic>('sendSms', {
        'address': address,
        'body': body,
      });
      final mapped = _map(res);
      if (mapped.isNotEmpty) return {'success': true, ...mapped};
      return {'success': false, 'message': 'SMS bridge returned no data'};
    } on PlatformException catch (e) {
      return {
        'success': false,
        'error': e.code,
        'message': e.message ?? e.code,
      };
    } catch (e) {
      return {'success': false, 'error': 'sms_failed', 'message': '$e'};
    }
  }

  Future<List<Map<String, dynamic>>> recentSms({int limit = 20}) async {
    try {
      final raw = await _native.invokeListMethod<dynamic>(
        'getSmsMessages',
        {'limit': limit},
      );
      return _mapList(raw);
    } catch (e) {
      debugPrint('[DeviceControlService] recentSms failed: $e');
      return const [];
    }
  }

  Future<Map<String, dynamic>> replyToLastSms(String text) async {
    final body = text.trim();
    if (body.isEmpty) {
      return {'success': false, 'message': 'Reply text is empty'};
    }
    final messages = await recentSms(limit: 10);
    for (final msg in messages) {
      final sender = (msg['sender'] ?? msg['address'] ?? '').toString().trim();
      if (sender.isEmpty) continue;
      final result = await sendSms(address: sender, body: body);
      if (result['success'] == true) {
        return {
          'success': true,
          'address': sender,
          'sender': sender,
          'message': 'Reply sent to $sender',
        };
      }
      return result;
    }
    return {'success': false, 'message': 'No recent SMS found to reply to'};
  }

  Future<Map<String, dynamic>> replyNotification(
    String text, {
    String? packageHint,
  }) async {
    try {
      final res = await _native.invokeMethod<dynamic>('replyNotification', {
        'text': text,
        if (packageHint != null && packageHint.trim().isNotEmpty)
          'package': packageHint.trim(),
      });
      final mapped = _map(res);
      if (mapped.isEmpty) {
        return {
          'success': false,
          'message': 'Notification reply bridge returned no data',
        };
      }
      return mapped;
    } on PlatformException catch (e) {
      return {
        'success': false,
        'error': e.code,
        'message': e.message ?? e.code,
      };
    } catch (e) {
      return {
        'success': false,
        'error': 'reply_failed',
        'message': '$e',
      };
    }
  }

  Future<Map<String, dynamic>> sendSmsToContact({
    required String target,
    required String body,
  }) async {
    final clean = target.trim();
    final digits = clean.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.replaceAll('+', '').length >= 7) {
      return sendSms(address: clean, body: body);
    }
    return {
      'success': false,
      'error': 'contact_resolution_required',
      'message': 'Target "$clean" is not a phone number',
    };
  }
}
