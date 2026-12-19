import 'dart:async';
import 'dart:convert';

import 'package:flutter_overlay_window/flutter_overlay_window.dart';

import 'app_localization.dart';
import 'calendar_reminder_service.dart';
import 'floating_copilot_service.dart';
import 'gemini_live_voice_service.dart';
import 'hermes_evolution_service.dart';
import 'jarvis_service.dart';
import 'screen_automation_service.dart';
import 'settings_service.dart';
import 'task_executor.dart';
import 'telegram_service.dart';
import 'todo_service.dart';

/// Initializes the core agent stack once accessibility or root access is verified.
class AppBootstrap {
  AppBootstrap._();

  static bool _coreReady = false;
  static bool _overlayWired = false;

  static bool get isCoreReady => _coreReady;

  static Future<void> initializeCore() async {
    if (_coreReady) return;

    final executor = TaskExecutor.instance;
    await executor.init();
    await HermesEvolutionService.instance.init();
    await CalendarReminderService.instance.init();
    await TodoService.instance.init();

    _wireTelegram(executor, SettingsService.instance);
    _wireOverlayCommands(executor);
    _coreReady = true;
  }

  /// Stops every core background path when root is revoked.
  static Future<void> shutdownForRootLoss() async {
    TelegramService.instance.stop();
    try {
      await GeminiLiveVoiceService.instance.stopLiveVoice(
        reason: 'root access lost',
      );
    } catch (_) {}
    try {
      if (TaskExecutor.instance.isBusy) TaskExecutor.instance.cancel();
    } catch (_) {}
    try {
      await JarvisService.instance.onRootLost();
    } catch (_) {}
    try {
      await FlutterOverlayWindow.closeOverlay();
    } catch (_) {}
    try {
      FloatingCopilotService.instance.resetActiveState();
    } catch (_) {}
  }

  static void _wireTelegram(
    TaskExecutor executor,
    SettingsService settings,
  ) {
    final telegram = TelegramService.instance;

    telegram.onCommand = (chatId, text) async {
      final lower = text.toLowerCase();
      if (lower == '/status') {
        final running = executor.isBusy
            ? AppText.t(
                'চলছে "${executor.currentGoal}" (ধাপ ${executor.step})',
                'Running "${executor.currentGoal}" (step ${executor.step})',
              )
            : AppText.t('নিষ্ক্রিয়', 'Idle');
        final serviceOn =
            await ScreenAutomationService.instance.isAutomationReady();
        await telegram.sendMessage(
          chatId,
          AppText.t(
            '📱 $running\nঅটোমেশন অ্যাক্সেস: ${serviceOn ? 'চালু ✅' : 'বন্ধ ❌'}',
            '📱 $running\nAutomation access: ${serviceOn ? 'active ✅' : 'unavailable ❌'}',
          ),
        );
        return;
      }
      if (lower == '/screenshot') {
        final shot =
            await ScreenAutomationService.instance.takeScreenshotBase64();
        if (shot == null) {
          await telegram.sendMessage(
            chatId,
            AppText.t('⚠️ স্ক্রিনশট ব্যর্থ হয়েছে।', '⚠️ Screenshot failed.'),
          );
        } else {
          await telegram.sendScreenshot(chatId, shot);
        }
        return;
      }
      if (lower == '/cancel' || lower == '/stop') {
        if (executor.isBusy) {
          executor.cancel();
          await telegram.sendMessage(
            chatId,
            AppText.t('⏹️ বর্তমান কাজ বাতিল হচ্ছে…', '⏹️ Cancelling current task…'),
          );
        } else {
          await telegram.sendMessage(
            chatId,
            AppText.t('এখন কোনো কাজ চলছে না।', 'Nothing is running.'),
          );
        }
        return;
      }
      if (executor.isBusy) {
        await telegram.sendMessage(
          chatId,
          AppText.t(
            '⏳ অন্য কাজ চলছে। বাতিল করতে /cancel পাঠান।',
            '⏳ Busy with another task. Send /cancel to stop it.',
          ),
        );
        return;
      }
      await telegram.sendMessage(
        chatId,
        AppText.t('🚀 কাজ শুরু হচ্ছে: $text', '🚀 Starting task: $text'),
      );
      unawaited(executor.executeTask(text, telegramChatId: chatId));
    };

    executor.onTaskFinished = (chatId, entry) async {
      await telegram.sendMessage(chatId, telegram.formatTaskResult(entry));
      final shot =
          await ScreenAutomationService.instance.takeScreenshotBase64();
      if (shot != null) {
        await telegram.sendScreenshot(
          chatId,
          shot,
          caption: AppText.t('চূড়ান্ত স্ক্রিন অবস্থা', 'Final screen state'),
        );
      }
    };

    if (settings.telegramEnabled) {
      unawaited(telegram.start());
    }
  }

  static void _wireOverlayCommands(TaskExecutor executor) {
    if (_overlayWired) return;
    _overlayWired = true;

    FlutterOverlayWindow.overlayListener.listen((event) async {
      if (event is! String) return;
      Map<String, dynamic> decoded;
      try {
        final d = jsonDecode(event);
        if (d is! Map) return;
        decoded = d.map((k, v) => MapEntry('$k', v));
      } catch (_) {
        return;
      }
      if (decoded['type'] != 'command') return;
      switch (decoded['command']) {
        case 'start':
          final goal = decoded['goal']?.toString().trim() ?? '';
          if (goal.isNotEmpty && !executor.isBusy) {
            unawaited(executor.executeTask(goal));
          }
          break;
        case 'pause':
          executor.pause();
          break;
        case 'resume':
          executor.resume();
          break;
        case 'cancel':
          executor.cancel();
          break;
        case 'summarize_screen':
          unawaited(
            JarvisService.instance.processCommand('summarize this screen article'),
          );
          break;
        case 'jarvis_command':
          final goal = decoded['goal']?.toString().trim() ?? '';
          if (goal.isNotEmpty) {
            unawaited(JarvisService.instance.processCommand(goal));
          }
          break;
      }
    });
  }
}
