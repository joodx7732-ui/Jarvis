import 'package:android_intent_plus/android_intent.dart';
import 'package:installed_apps/app_info.dart';
import 'package:installed_apps/installed_apps.dart';
import 'package:url_launcher/url_launcher.dart';

import 'root_service.dart';

/// Queries installed apps and launches them by fuzzy name / package match.
class AppLauncherService {
  AppLauncherService._();
  static final AppLauncherService instance = AppLauncherService._();

  List<AppInfo>? _cache;

  static const Map<String, String> _aliasPackages = {
    'play store': 'com.android.vending',
    'playstore': 'com.android.vending',
    'google play': 'com.android.vending',
    'google play store': 'com.android.vending',
    'app store': 'com.android.vending',
    'store': 'com.android.vending',
    'youtube': 'com.google.android.youtube',
    'yt': 'com.google.android.youtube',
    'whatsapp': 'com.whatsapp',
    'instagram': 'com.instagram.android',
    'insta': 'com.instagram.android',
    'chrome': 'com.android.chrome',
    'browser': 'com.android.chrome',
    'settings': 'com.android.settings',
    'maps': 'com.google.android.apps.maps',
    'google maps': 'com.google.android.apps.maps',
    'gmail': 'com.google.android.gm',
    'email': 'com.google.android.gm',
    'photos': 'com.google.android.apps.photos',
    'gallery': 'com.google.android.apps.photos',
    'contacts': 'com.google.android.contacts',
    'messages': 'com.google.android.apps.messaging',
    'sms': 'com.google.android.apps.messaging',
    'facebook': 'com.facebook.katana',
    'camera': 'com.android.camera2',
    'ইউটিউব': 'com.google.android.youtube',
    'হোয়াটসঅ্যাপ': 'com.whatsapp',
    'ক্রোম': 'com.android.chrome',
    'সেটিংস': 'com.android.settings',
    'ফেসবুক': 'com.facebook.katana',
    'ম্যাপস': 'com.google.android.apps.maps',
    'জিমেইল': 'com.google.android.gm',
    'প্লে স্টোর': 'com.android.vending',
    'ক্যামেরা': 'com.android.camera2',
  };

  /// All launchable, non-system apps (cached for the process lifetime).
  Future<List<AppInfo>> installedApps({bool forceRefresh = false}) async {
    if (_cache != null && !forceRefresh) return _cache!;
    try {
      _cache = await InstalledApps.getInstalledApps(
        excludeSystemApps: false,
        excludeNonLaunchableApps: true,
        withIcon: false,
      );
    } catch (_) {
      _cache = const [];
    }
    return _cache!;
  }

  /// Best-matching app for a free-text [query]: exact package id, exact
  /// name, "starts with", "contains", then word-overlap scoring.
  Future<AppInfo?> findApp(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return null;
    final apps = await installedApps();
    if (apps.isEmpty) return null;

    for (final app in apps) {
      if (app.packageName.toLowerCase() == q) return app;
    }
    for (final app in apps) {
      if (app.name.toLowerCase() == q) return app;
    }
    for (final app in apps) {
      if (app.name.toLowerCase().startsWith(q)) return app;
    }
    for (final app in apps) {
      if (app.name.toLowerCase().contains(q) ||
          app.packageName.toLowerCase().contains(q)) {
        return app;
      }
    }

    // Token overlap fallback (handles "google maps" vs "Maps").
    final tokens =
        q.split(RegExp(r'[^a-z0-9]+')).where((t) => t.length > 2).toSet();
    if (tokens.isEmpty) return null;
    AppInfo? best;
    var bestScore = 0;
    for (final app in apps) {
      final name = app.name.toLowerCase();
      var score = 0;
      for (final t in tokens) {
        if (name.contains(t)) score++;
      }
      if (score > bestScore) {
        bestScore = score;
        best = app;
      }
    }
    return best;
  }

  /// Launches [query] (name or package). Returns a human-readable outcome
  /// message: the app name on success, null on failure.
  static bool _isPackageId(String value) =>
      RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$').hasMatch(value);

  static String _normalizeAppQuery(String query) {
    var q = query.trim().toLowerCase();
    q = q.replaceFirst(
      RegExp(r'^(?:open|launch|start|খোলো|খুলে\s+দাও|ওপেন\s+করো|চালু\s+করো|চালাও)\s+', caseSensitive: false),
      '',
    );
    q = q.replaceAll(RegExp(r'\s+(?:app|অ্যাপ)$'), '').trim();
    return q;
  }

  Future<String?> _resolveRootPackage(String query) async {
    final q = _normalizeAppQuery(query);
    if (q.isEmpty) return null;
    if (_isPackageId(q)) return q;
    final exact = _aliasPackages[q];
    if (exact != null) return exact;
    for (final entry in _aliasPackages.entries) {
      if (q.contains(entry.key) || entry.key.contains(q)) return entry.value;
    }

    final res = await RootService.instance.runAction(
      'list_packages',
      params: {'thirdPartyOnly': false},
    );
    if (res.success) {
      final data = res.data;
      if (data is Map) {
        final packages = data['packages'];
        if (packages is List) {
          for (final item in packages) {
            if (item is! Map) continue;
            final pkg = item['package']?.toString().toLowerCase() ?? '';
            if (pkg == q || pkg.contains(q)) return pkg;
          }
        }
      }
    }

    final app = await findApp(query);
    return app?.packageName;
  }

  Future<bool> _openRoot(String packageName) async {
    final res = await RootService.instance.runAction(
      'app_open',
      params: {'package': packageName},
    );
    if (!res.success) return false;
    final data = res.data;
    if (data is Map && data['verified'] == true) return true;
    return false;
  }

  /// Root-first launch: resolve package, open with `am start -n`, and verify
  /// the app actually came to the foreground. Falls back to the original
  /// intent/plugin paths when root is unavailable or verification fails.
  Future<String?> launch(String query) async {
    final q = _normalizeAppQuery(query);
    if (q.isEmpty) return null;

    final pkg = await _resolveRootPackage(q);
    if (pkg != null && await _openRoot(pkg)) {
      return q.isNotEmpty ? q : pkg;
    }

    // Original fallback path (unchanged behavior when root is unavailable).
    final knownPkg = _aliasPackages[q];
    if (knownPkg != null) {
      try {
        final ok = await InstalledApps.startApp(knownPkg) ?? false;
        if (ok) return q;
      } catch (_) {}
      try {
        final intent = AndroidIntent(
          action: 'android.intent.action.MAIN',
          category: 'android.intent.category.LAUNCHER',
          package: knownPkg,
        );
        await intent.launch();
        return q;
      } catch (_) {}
    }

    for (final entry in _aliasPackages.entries) {
      if (q.contains(entry.key)) {
        try {
          final ok = await InstalledApps.startApp(entry.value) ?? false;
          if (ok) return entry.key;
        } catch (_) {}
        try {
          final intent = AndroidIntent(
            action: 'android.intent.action.MAIN',
            category: 'android.intent.category.LAUNCHER',
            package: entry.value,
          );
          await intent.launch();
          return entry.key;
        } catch (_) {}
      }
    }

    if (q.contains('play store') || q.contains('playstore') || q.contains('google play')) {
      try {
        final ok = await launchUrl(
          Uri.parse('market://search?q=apps'),
          mode: LaunchMode.externalApplication,
        );
        if (ok) return 'Play Store';
      } catch (_) {}
    }

    if (q.contains('youtube') || q.contains('yt')) {
      try {
        final ok = await launchUrl(
          Uri.parse('https://www.youtube.com'),
          mode: LaunchMode.externalApplication,
        );
        if (ok) return 'YouTube';
      } catch (_) {}
    }

    final app = await findApp(query);
    if (app == null) return null;
    try {
      final ok = await InstalledApps.startApp(app.packageName) ?? false;
      return ok ? app.name : null;
    } catch (_) {
      try {
        final intent = AndroidIntent(
          action: 'android.intent.action.MAIN',
          category: 'android.intent.category.LAUNCHER',
          package: app.packageName,
        );
        await intent.launch();
        return app.name;
      } catch (_) {
        return null;
      }
    }
  }
}

