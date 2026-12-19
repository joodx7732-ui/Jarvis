import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:permission_handler/permission_handler.dart';

import 'app_localization.dart';
import 'inbox_service.dart';
import 'screen_automation_service.dart';

enum AppPermissionType {
  microphone,
  sms,
  contacts,
  notifications,
  accessibility,
  root,
  overlay,
  notificationListener,
  batteryOptimization,
}

class AppPermissionInfo {
  final AppPermissionType type;
  final String title;
  final String description;
  final IconData icon;
  final bool isGranted;
  final bool isSystemSettingsOnly;

  const AppPermissionInfo({
    required this.type,
    required this.title,
    required this.description,
    required this.icon,
    required this.isGranted,
    this.isSystemSettingsOnly = false,
  });
}

/// Centralized permissions manager that audits and requests Android permissions
/// for voice, SMS, notifications and root-based device control.
class PermissionManagerService extends ChangeNotifier {
  PermissionManagerService._();
  static final PermissionManagerService instance = PermissionManagerService._();

  List<AppPermissionInfo> _permissions = [];
  bool _isLoading = false;

  List<AppPermissionInfo> get permissions => List.unmodifiable(_permissions);
  bool get isLoading => _isLoading;

  int get grantedCount => _permissions.where((p) => p.isGranted).length;
  int get totalCount => _permissions.length;

  Future<void> refresh() async {
    _isLoading = true;
    notifyListeners();

    final micStatus = await Permission.microphone.isGranted;
    final smsStatus = await Permission.sms.isGranted;
    final contactsStatus = await Permission.contacts.isGranted;
    final notifStatus = await Permission.notification.isGranted;
    final batteryStatus = await Permission.ignoreBatteryOptimizations.isGranted;

    final rootStatus = await ScreenAutomationService.instance.isRootReady();
    final accessibilityStatus = await ScreenAutomationService.instance
            .isAccessibilityEnabled() ||
        await ScreenAutomationService.instance.isAccessibilityConnected();
    final overlayStatus = await FlutterOverlayWindow.isPermissionGranted();
    final notifListenerStatus =
        await InboxService.instance.isNotificationListenerEnabled();

    _permissions = [
      AppPermissionInfo(
        type: AppPermissionType.microphone,
        title: AppText.t('মাইক্রোফোন ও ভয়েস ইনপুট', 'Microphone & voice input'),
        description: AppText.t('“হেই জার্ভিস” ওয়েক ওয়ার্ড ও হ্যান্ডস-ফ্রি শোনার জন্য প্রয়োজন।',
            'Needed for the “Hey Jarvis” wake word and hands-free listening.'),
        icon: Icons.mic_rounded,
        isGranted: micStatus,
      ),
      AppPermissionInfo(
        type: AppPermissionType.sms,
        title: AppText.t('এসএমএস ইনবক্স ও মেসেজিং', 'SMS inbox & messaging'),
        description: AppText.t('ইনকামিং এসএমএস, ওটিপি কোড পড়া এবং টেক্সট রিপ্লাই খসড়া করতে দেয়।',
            'Allows reading incoming SMS, OTP codes and drafting text replies.'),
        icon: Icons.sms_outlined,
        isGranted: smsStatus,
      ),
      AppPermissionInfo(
        type: AppPermissionType.contacts,
        title: AppText.t('কনট্যাক্ট অ্যাক্সেস', 'Contacts access'),
        description: AppText.t('“জনকে মেসেজ করো” বা “মাকে কল করো” কমান্ডের জন্য নাম মেলাতে দেয়।',
            'Matches names for commands like “message John” or “call Mum”.'),
        icon: Icons.contacts_outlined,
        isGranted: contactsStatus,
      ),
      AppPermissionInfo(
        type: AppPermissionType.notificationListener,
        title: AppText.t('ইমেইল ও নোটিফিকেশন অ্যাক্সেস', 'Email & notification access'),
        description: AppText.t('জিমেইল ও আউটলুকের নতুন ইমেইল ও নোটিফিকেশনের সারমর্ম পড়তে দেয়।',
            'Summarizes new Gmail/Outlook email and notifications.'),
        icon: Icons.mark_email_unread_outlined,
        isGranted: notifListenerStatus,
        isSystemSettingsOnly: true,
      ),
      AppPermissionInfo(
        type: AppPermissionType.accessibility,
        title: AppText.t(
          'অ্যাক্সেসিবিলিটি স্ক্রিন কন্ট্রোল',
          'Accessibility screen control',
        ),
        description: AppText.t(
          'স্ক্রিন পড়া, ট্যাপ, টাইপ, স্ক্রল, স্ক্রিনশট ও ম্যাক্রো রেকর্ডিং দ্রুত ও নির্ভরযোগ্য করে। '
          'অ্যাক্সেসিবিলিটি বা রুট — যেকোনো একটি সক্রিয় থাকলেই অটোমেশন চলে।',
          'Provides fast, reliable screen reading, taps, typing, scrolling, screenshots and macro recording. '
          'Either accessibility or root is enough for automation.',
        ),
        icon: Icons.accessibility_new_rounded,
        isGranted: accessibilityStatus,
        isSystemSettingsOnly: true,
      ),
      AppPermissionInfo(
        type: AppPermissionType.root,
        title: AppText.t('রুট অ্যাক্সেস (su)', 'Root access (su)'),
        description: AppText.t(
          'ফাইল ম্যানেজার, APK ইনস্টল/আনইনস্টল, অ্যাপ কন্ট্রোল, স্ক্রিনশট ও অ্যাক্সেসিবিলিটি না থাকলে '
          'ব্যাকআপ ইনপুট নিয়ন্ত্রণ সক্রিয় করে। শুধুমাত্র অনুমোদিত অ্যাকশন চলে।',
          'Enables the file manager, APK install/uninstall, app control, screenshots and backup input control '
          'when accessibility is unavailable. Only allowlisted actions run.',
        ),
        icon: Icons.developer_mode_rounded,
        isGranted: rootStatus,
      ),
      AppPermissionInfo(
        type: AppPermissionType.overlay,
        title: AppText.t('অন্যান্য অ্যাপের ওপর প্রদর্শন', 'Display over other apps'),
        description: AppText.t('ভাসমান হলোগ্রামিক বাবল ও ট্রান্সক্রিপ্ট প্যানেল অন্য অ্যাপের ওপর দেখাতে দেয়।',
            'Shows the floating holographic bubble and transcript panel over other apps.'),
        icon: Icons.layers_outlined,
        isGranted: overlayStatus,
        isSystemSettingsOnly: true,
      ),
      AppPermissionInfo(
        type: AppPermissionType.notifications,
        title: AppText.t('সিস্টেম নোটিফিকেশন', 'System notifications'),
        description: AppText.t('ক্যালেন্ডার অ্যালার্ট, সকালের ব্রিফিং ও ব্যাকগ্রাউন্ড স্টেটাস আপডেট পাঠায়।',
            'Sends calendar alerts, morning briefings and background status updates.'),
        icon: Icons.notifications_active_outlined,
        isGranted: notifStatus,
      ),
      AppPermissionInfo(
        type: AppPermissionType.batteryOptimization,
        title: AppText.t('আনরেস্ট্রিক্টেড ব্যাকগ্রাউন্ড ব্যাটারি',
            'Unrestricted background battery'),
        description: AppText.t('ডেস্ক মোডে অবিরাম শোনা ও ব্যাকগ্রাউন্ড কাজ বন্ধ হওয়া থেকে আন্ড্রয়েডকে বিরত রাখে।',
            'Prevents Android from stopping continuous desk-mode listening and background work.'),
        icon: Icons.battery_charging_full_rounded,
        isGranted: batteryStatus,
        isSystemSettingsOnly: true,
      ),
    ];

    _isLoading = false;
    notifyListeners();
  }

  /// Requests or navigates to the setting for a specific permission.
  Future<bool> requestPermission(AppPermissionType type) async {
    switch (type) {
      case AppPermissionType.microphone:
        final status = await Permission.microphone.request();
        await refresh();
        return status.isGranted;

      case AppPermissionType.sms:
        final status = await Permission.sms.request();
        await refresh();
        return status.isGranted;

      case AppPermissionType.contacts:
        final status = await Permission.contacts.request();
        await refresh();
        return status.isGranted;

      case AppPermissionType.notifications:
        final status = await Permission.notification.request();
        await refresh();
        return status.isGranted;

      case AppPermissionType.accessibility:
        await ScreenAutomationService.instance.openAccessibilitySettings();
        return false;

      case AppPermissionType.root:
        final ok = await ScreenAutomationService.instance.requestRootAccess();
        if (ok) await refresh();
        return ok;

      case AppPermissionType.overlay:
        await InboxService.instance.openOverlaySettings();
        return false;

      case AppPermissionType.notificationListener:
        await InboxService.instance.openNotificationListenerSettings();
        return false;

      case AppPermissionType.batteryOptimization:
        await InboxService.instance.openBatteryOptimizationSettings();
        return false;
    }
  }

  /// Requests all standard runtime dialog permissions in one batch.
  Future<void> requestAllCorePermissions() async {
    await [
      Permission.microphone,
      Permission.sms,
      Permission.contacts,
      Permission.notification,
    ].request();
    await refresh();
  }

  /// Opens the Android App Info page where all permissions can be managed.
  Future<void> openAppInfo() async {
    await openAppSettings();
  }
}
