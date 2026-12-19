import 'dart:async';
import 'dart:convert';

import 'app_localization.dart';
import 'jarvis_debug_log_service.dart';
import 'conversational_memory_service.dart';
import 'gemini_client.dart';
import 'hermes_evolution_service.dart';
import 'macro_recorder_service.dart';
import 'personality_service.dart';
import 'settings_service.dart';

/// Error thrown for any AI failure (network, auth, bad payload).
/// [message] is user-readable Bangla from [GeminiClient].
class AiException implements Exception {
  final String message;
  final int? statusCode;
  const AiException(this.message, {this.statusCode});

  @override
  String toString() =>
      statusCode == null ? message : 'HTTP $statusCode: $message';
}

/// Structured intent classification result for JARVIS mode.
enum JarvisIntentType {
  chat,
  action,
  system,
  webSearch,
  news,
  weather,
  battery,
  datetime,
  torch,
  workflow,
  routine,
  finance,
  sports,
  todo,
  notes,
  calendar,
  email,
  message,
  vision,
  multistep,
  smartHome,
  commute,
  macro,
  airGestures,
  chargingTelemetry,
  polyglotDiplomat,
  codeBlack,
  floatingCopilot,
  airspaceRadar,
  multiTaskDump,
  opticalSolver,
  networkAudit,
}

class JarvisIntent {
  final JarvisIntentType type;
  final String spoken;
  final String? actionGoal;
  final String? systemCommand;
  final String? toolArg;

  const JarvisIntent({
    required this.type,
    required this.spoken,
    this.actionGoal,
    this.systemCommand,
    this.toolArg,
  });

  factory JarvisIntent.fallback(String command) {
    final lower = command.toLowerCase().trim();

    // 0. Jarvis Eye Optical Vision check
    if (lower.contains('look at this') ||
        lower.contains('what is this') ||
        lower.contains('scan this') ||
        lower.contains('inspect this') ||
        lower.contains('jarvis eye') ||
        lower.contains('what do you see')) {
      return JarvisIntent(
        type: JarvisIntentType.vision,
        spoken: 'Jarvis Eye optical sensors active, sir.',
        toolArg: command,
      );
    }

    // 0b. Autonomous Macro Recorder check
    if (lower.startsWith('record macro') ||
        lower.startsWith('start recording') ||
        lower.startsWith('stop recording') ||
        lower.startsWith('save macro') ||
        lower.startsWith('replay macro') ||
        lower.startsWith('run macro')) {
      return JarvisIntent(
        type: JarvisIntentType.macro,
        spoken: MacroRecorderService.recordingUnavailableMessage,
        toolArg: command,
      );
    }

    // 0c. Smart Home & IoT Automation check
    if (lower.contains('smart light') ||
        lower.contains('smart home') ||
        lower.contains('living room light') ||
        lower.contains('turn on the light') ||
        lower.contains('turn off the light') ||
        lower.contains('dim the light') ||
        lower.contains('turn on light') ||
        lower.contains('turn off light') ||
        lower.contains('desk lamp')) {
      return JarvisIntent(
        type: JarvisIntentType.smartHome,
        spoken: 'Accessing smart home and IoT telemetry, sir.',
        toolArg: command,
      );
    }

    // 0d. Proactive Commute & Traffic check
    if (lower.contains('traffic') ||
        lower.contains('commute') ||
        lower.contains('drive time') ||
        lower.contains('when should i leave') ||
        lower.contains('travel time')) {
      return JarvisIntent(
        type: JarvisIntentType.commute,
        spoken: 'Analyzing traffic conditions and commute routes, sir.',
        toolArg: command,
      );
    }

    // 0e. Sentry Protocol & Sentry Mode check (Sentry Mode == Sentry Protocol)
    if (lower.contains('sentry') ||
        lower.contains('centry') ||
        lower.contains('century protocol') ||
        lower.contains('century mode') ||
        lower.contains('guard my phone') ||
        lower.contains('watch my phone') ||
        lower.contains('anti theft') ||
        lower.contains('anti-theft') ||
        lower.contains('watchdog protocol') ||
        lower.contains('watchdog mode')) {
      final isDisarm = lower.contains('deactivat') ||
          lower.contains('disarm') ||
          lower.contains('turn off') ||
          lower.contains('disable') ||
          lower.contains('stop') ||
          lower.contains('cancel') ||
          lower.contains('stand down');
      return JarvisIntent(
        type: JarvisIntentType.workflow,
        spoken: isDisarm
            ? 'Standing down Sentry Protocol, sir. Security watchdog disarmed.'
            : 'Sentry Protocol active, sir. Motion sensors armed. Security perimeter established.',
        toolArg: isDisarm ? 'sentry_disarm' : 'sentry_arm',
      );
    }

    // 0f. Iron Man Zero-Touch Air Gestures check
    if (lower.contains('air gesture') ||
        lower.contains('air gestures') ||
        lower.contains('zero touch') ||
        lower.contains('touchless') ||
        lower.contains('hand wave gesture')) {
      final isOff = lower.contains('off') || lower.contains('disable') || lower.contains('deactivat') || lower.contains('stop');
      return JarvisIntent(
        type: JarvisIntentType.airGestures,
        spoken: isOff
            ? 'Air gesture sensors disengaged, sir.'
            : 'Zero-touch air gestures engaged, sir. Proximity sensors active.',
        toolArg: command,
      );
    }

    // 0g. Arc Reactor Charging Telemetry check
    if (lower.contains('charging telemetry') ||
        lower.contains('arc reactor status') ||
        lower.contains('arc reactor telemetry') ||
        lower.contains('charge speed') ||
        lower.contains('charging wattage') ||
        lower.contains('charging speed')) {
      return JarvisIntent(
        type: JarvisIntentType.chargingTelemetry,
        spoken: 'Accessing Arc Reactor charging telemetry, sir.',
        toolArg: command,
      );
    }

    // 0h. Polyglot Diplomat Translator check
    if (lower.contains('polyglot') ||
        lower.contains('live translator') ||
        lower.contains('voice translator') ||
        lower.startsWith('translate between') ||
        lower.contains('diplomat translator')) {
      return JarvisIntent(
        type: JarvisIntentType.polyglotDiplomat,
        spoken: 'Polyglot Diplomat initialized, sir.',
        toolArg: command,
      );
    }

    // 0i. Code Black Deceptive Lockout check
    if (lower.contains('code black') ||
        lower.contains('deceptive lockout') ||
        lower.contains('kernel panic screen') ||
        lower.contains('emergency lockdown')) {
      return JarvisIntent(
        type: JarvisIntentType.codeBlack,
        spoken: 'Code Black deceptive lockout protocol engaging, sir.',
        toolArg: command,
      );
    }

    // 0j. Holographic Floating Co-Pilot check
    if (lower.contains('floating copilot') ||
        lower.contains('floating assistant') ||
        lower.contains('screen copilot') ||
        lower.contains('screen assistant')) {
      final isOff = lower.contains('hide') || lower.contains('close') || lower.contains('stop') || lower.contains('dismiss');
      return JarvisIntent(
        type: JarvisIntentType.floatingCopilot,
        spoken: isOff ? 'Floating co-pilot dismissed, sir.' : 'Holographic floating co-pilot active, sir.',
        toolArg: command,
      );
    }

    // 0k. Overhead Airspace & Satellite Radar check
    if (lower.contains('flying above me') ||
        lower.contains('what is flying') ||
        lower.contains('scan airspace') ||
        lower.contains('overhead flights') ||
        lower.contains('airspace radar') ||
        lower.contains('where is the iss') ||
        lower.contains('satellite pass')) {
      return JarvisIntent(
        type: JarvisIntentType.airspaceRadar,
        spoken: 'Scanning regional airspace and orbital tracking feeds, sir.',
        toolArg: command,
      );
    }

    // 0l. Chaotic Brain Dump Multi-Task check
    if (lower.startsWith('brain dump') ||
        lower.startsWith('process this dump') ||
        lower.startsWith('decouple:') ||
        (lower.contains(' and ') && (lower.contains('remind') || lower.contains('schedule')) && (lower.contains('draft') || lower.contains('whatsapp') || lower.contains('todo') || lower.contains('calculate')))) {
      return JarvisIntent(
        type: JarvisIntentType.multiTaskDump,
        spoken: 'Deconstructing chaotic multi-task dump into parallel directives, sir.',
        toolArg: command,
      );
    }

    // 0m. Real-Time Optical HUD Solver check
    if (lower.contains('solve this') ||
        lower.contains('solve equation') ||
        lower.contains('optical solver') ||
        lower.contains('inspect error') ||
        lower.contains('split bill') ||
        lower.contains('split this bill') ||
        lower.contains('solve math') ||
        lower.contains('analyze circuit')) {
      return JarvisIntent(
        type: JarvisIntentType.opticalSolver,
        spoken: 'Real-time optical HUD solver active, sir.',
        toolArg: command,
      );
    }

    // 0n. Network Cyber Security Audit check
    if (lower.contains('audit network') ||
        lower.contains('audit my network') ||
        lower.contains('scan wifi') ||
        lower.contains('who is on my wifi') ||
        lower.contains('network devices') ||
        lower.contains('network security') ||
        lower.contains('port scan')) {
      return JarvisIntent(
        type: JarvisIntentType.networkAudit,
        spoken: 'Initiating tactical network cyber security audit, sir.',
        toolArg: command,
      );
    }

    // 1. Morning / Evening Routine checks
    if (lower == 'good morning' ||
        lower.contains('morning briefing') ||
        lower.contains('start my morning') ||
        lower.contains('morning routine')) {
      return const JarvisIntent(
        type: JarvisIntentType.routine,
        spoken: 'Good morning, sir. Preparing your morning briefing now.',
        toolArg: 'morning',
      );
    }
    if ((lower == 'good night' ||
        lower == 'goodnight' ||
        lower.contains('evening routine') ||
        lower.contains('night routine') ||
        lower == 'bedtime' ||
        lower.contains('bedtime routine') ||
        lower == 'time for bed') &&
        !lower.contains('story')) {
      return const JarvisIntent(
        type: JarvisIntentType.routine,
        spoken: 'Initiating Night Protocol for you now, sir.',
        toolArg: 'evening',
      );
    }

    // 2. Finance / Crypto / Stock checks
    if (lower.contains('bitcoin') ||
        lower.contains('crypto') ||
        lower.contains('ethereum') ||
        lower.contains('solana') ||
        lower.contains('stock market') ||
        lower.contains('btc price')) {
      return JarvisIntent(
        type: JarvisIntentType.finance,
        spoken: 'Scanning financial markets and cryptocurrency telemetry, sir.',
        toolArg: command,
      );
    }

    // 3. Sports scores & schedules
    if (lower.contains('score') ||
        lower.contains('match') ||
        lower.contains('football') ||
        lower.contains('cricket') ||
        lower.contains('nba') ||
        lower.contains('premier league')) {
      return JarvisIntent(
        type: JarvisIntentType.sports,
        spoken: 'Checking sports feeds and match fixtures, sir.',
        toolArg: command,
      );
    }

    // 4. To-Do List & Task Tracking
    if (lower.startsWith('add to my todo') ||
        lower.startsWith('add to todo') ||
        lower.startsWith('add task ') ||
        lower.contains('todo list') ||
        lower.contains('to-do') ||
        lower == 'my tasks' ||
        lower == 'show tasks' ||
        lower.contains('pending tasks')) {
      return JarvisIntent(
        type: JarvisIntentType.todo,
        spoken: 'Accessing your task agenda, sir.',
        toolArg: command,
      );
    }

    // 5. Notes & Knowledge Base
    if (lower.startsWith('take a note') ||
        lower.startsWith('note down ') ||
        lower.startsWith('write a note') ||
        lower.contains('search my notes') ||
        lower.contains('in my notes') ||
        lower.contains('what did i note')) {
      return JarvisIntent(
        type: JarvisIntentType.notes,
        spoken: 'Accessing your personal knowledge base, sir.',
        toolArg: command,
      );
    }

    // 6. Calendar & Reminders
    if (lower.contains('calendar') ||
        lower.contains('my schedule') ||
        lower.contains('appointments') ||
        lower.startsWith('remind me to ') ||
        lower.startsWith('set a reminder') ||
        lower.contains('reminder for')) {
      return JarvisIntent(
        type: JarvisIntentType.calendar,
        spoken: 'Accessing your calendar schedule and reminders, sir.',
        toolArg: command,
      );
    }

    // 7. Email Triage & Drafting
    // 7. Email Triage & Inbox Reading
    if (lower.contains('email') ||
        lower.contains('mail inbox') ||
        lower.contains('read mail') ||
        lower.contains('draft reply') ||
        lower.contains('summarize email')) {
      return JarvisIntent(
        type: JarvisIntentType.email,
        spoken: 'Accessing email stream, sir.',
        toolArg: command,
      );
    }

    // 8. Message Drafting & SMS Inbox Reading
    if (lower.contains('sms') ||
        lower.contains('read text') ||
        lower.contains('read message') ||
        lower.contains('check message') ||
        lower.contains('sms inbox') ||
        lower.startsWith('draft message') ||
        lower.startsWith('send whatsapp') ||
        lower.startsWith('send text') ||
        lower.startsWith('send sms') ||
        lower.startsWith('text to ')) {
      return JarvisIntent(
        type: JarvisIntentType.message,
        spoken: 'Accessing communications telemetry, sir.',
        toolArg: command,
      );
    }

    // 9. Vision: Screen Understanding
    if (lower.contains("what's on my screen") ||
        lower.contains('what is on my screen') ||
        lower.contains('explain this screen') ||
        lower.contains('describe screen') ||
        lower.contains('what do you see')) {
      return JarvisIntent(
        type: JarvisIntentType.vision,
        spoken: 'Observing your active screen display now, sir.',
        toolArg: command,
      );
    }

    // 10. Multi-step Agentic Planning
    if (lower.startsWith('plan my trip') ||
        lower.startsWith('plan a trip') ||
        lower.startsWith('plan my travel') ||
        lower.contains('plan and book')) {
      return JarvisIntent(
        type: JarvisIntentType.multistep,
        spoken: 'Initiating multi-step executive planning sequence, sir.',
        toolArg: command,
      );
    }

    // Fast breaking news check
    if (lower.contains('news') ||
        lower.contains('headline') ||
        lower.contains('what happened today') ||
        lower.contains('breaking news')) {
      return const JarvisIntent(
        type: JarvisIntentType.news,
        spoken: 'Accessing live breaking news channels, sir.',
      );
    }

    // Fast workflow check (Study, Sleep, Work, Cinema) - Only if NOT a question
    final isQuestion = RegExp(
      r'^(what|who|where|when|why|how|explain|tell\s+me|search|lookup|define|is\s+it|can\s+you|could\s+you|do\s+you)\b',
      caseSensitive: false,
    ).hasMatch(lower);

    if (!isQuestion) {
      if (RegExp(r'\b(study mode|study protocol|study session|start studying)\b').hasMatch(lower)) {
        return const JarvisIntent(
          type: JarvisIntentType.workflow,
          spoken: 'Initiating Study Protocol, sir.',
          toolArg: 'study',
        );
      }
      if (RegExp(r'\b(sleep mode|sleep protocol|night mode|night protocol|goodnight|bedtime|go to sleep)\b').hasMatch(lower)) {
        return const JarvisIntent(
          type: JarvisIntentType.workflow,
          spoken: 'Activating Night Protocol, sir.',
          toolArg: 'night',
        );
      }
      if (RegExp(r'\b(work mode|work protocol|focus mode|focus protocol|deep work)\b').hasMatch(lower)) {
        return const JarvisIntent(
          type: JarvisIntentType.workflow,
          spoken: 'Focus Protocol engaged, sir.',
          toolArg: 'work',
        );
      }
      if (RegExp(r'\b(cinema mode|cinema protocol|movie mode|theatre mode)\b').hasMatch(lower)) {
        return const JarvisIntent(
          type: JarvisIntentType.workflow,
          spoken: 'Cinema Mode active, sir.',
          toolArg: 'cinema',
        );
      }
    }

    // Fast battery check
    if (lower.contains('battery') || lower.contains('charging')) {
      return const JarvisIntent(
        type: JarvisIntentType.battery,
        spoken: 'Checking battery status, sir.',
      );
    }

    // Fast weather check
    if (lower.contains('weather') || lower.contains('temperature')) {
      var city = '';
      if (lower.contains(' in ')) {
        city = lower.split(' in ').last.trim();
      }
      return JarvisIntent(
        type: JarvisIntentType.weather,
        spoken: 'Accessing meteorological telemetry, sir.',
        toolArg: city,
      );
    }

    // Fast date/time check
    if (RegExp(r'\b(what time is it|what time|current time|what is the time|what date|what day is it|today\x27s date)\b').hasMatch(lower) ||
        (lower == 'time' || lower == 'date')) {
      return const JarvisIntent(
        type: JarvisIntentType.datetime,
        spoken: 'Checking temporal diagnostics, sir.',
      );
    }

    // Fast flashlight check
    if (lower.contains('flashlight on') || lower.contains('torch on')) {
      return const JarvisIntent(
        type: JarvisIntentType.torch,
        spoken: 'Engaging flashlight, sir.',
        toolArg: 'on',
      );
    }
    if (lower.contains('flashlight off') || lower.contains('torch off')) {
      return const JarvisIntent(
        type: JarvisIntentType.torch,
        spoken: 'Deactivating flashlight, sir.',
        toolArg: 'off',
      );
    }

    // Fast search check
    if (lower.startsWith('search for ') ||
        lower.startsWith('who is ') ||
        lower.startsWith('what is ') ||
        lower.startsWith('tell me about ')) {
      final query = lower
          .replaceFirst('search for ', '')
          .replaceFirst('tell me about ', '')
          .trim();
      return JarvisIntent(
        type: JarvisIntentType.webSearch,
        spoken: 'Searching the live web for you now, sir.',
        toolArg: query.isNotEmpty ? query : command,
      );
    }

    if (lower.contains('volume up') ||
        lower.contains('louder') ||
        lower.contains('increase volume')) {
      return const JarvisIntent(
        type: JarvisIntentType.system,
        spoken: 'Increasing volume, sir.',
        systemCommand: 'volume_up',
      );
    }
    if (lower.contains('volume down') ||
        lower.contains('quieter') ||
        lower.contains('lower volume')) {
      return const JarvisIntent(
        type: JarvisIntentType.system,
        spoken: 'Lowering volume, sir.',
        systemCommand: 'volume_down',
      );
    }
    if (lower.contains('mute') || lower.contains('silence')) {
      return const JarvisIntent(
        type: JarvisIntentType.system,
        spoken: 'Muting audio, sir.',
        systemCommand: 'mute',
      );
    }
    if (lower.contains('screenshot') || lower.contains('screen shot')) {
      return const JarvisIntent(
        type: JarvisIntentType.system,
        spoken: 'Capturing screen now, sir.',
        systemCommand: 'screenshot',
      );
    }
    if (lower.contains('home screen') || lower == 'go home' || lower == 'home') {
      return const JarvisIntent(
        type: JarvisIntentType.system,
        spoken: 'Navigating to home screen, sir.',
        systemCommand: 'home',
      );
    }
    if (lower == 'go back' || lower == 'back') {
      return const JarvisIntent(
        type: JarvisIntentType.system,
        spoken: 'Going back, sir.',
        systemCommand: 'back',
      );
    }
    final banglaActionTriggers = <String>[
      'খোলো', 'খুলে দাও', 'ওপেন করো', 'চালু করো', 'চালাও',
      'বন্ধ করো', 'ইনস্টল করো', 'ডাউনলোড করো', 'কল করো',
      'পাঠাও', 'বাজাও', 'খুঁজে দাও', 'সার্চ করো',
      'দেখাও', 'পড়ো', 'লিখো', 'সংরক্ষণ করো', 'মুছে ফেলো',
    ];
    final hasBanglaAction = banglaActionTriggers.any(lower.contains);
    if (lower.startsWith('open ') ||
        lower.startsWith('play ') ||
        lower.startsWith('send ') ||
        lower.startsWith('turn ') ||
        lower.startsWith('call ') ||
        lower.startsWith('install ') ||
        lower.startsWith('download ') ||
        lower.startsWith('search ') ||
        hasBanglaAction) {
      return JarvisIntent(
        type: JarvisIntentType.action,
        spoken: 'Right away, sir. Executing command.',
        actionGoal: command,
      );
    }
    return const JarvisIntent(
      type: JarvisIntentType.chat,
      spoken: '',
    );
  }
}

/// Talks to Google Gemini (sole AI provider).
///
/// All requests go through [GeminiClient]. System prompts are in Bangla so
/// the assistant speaks and reasons primarily in Bangla; the JSON action
/// grammar for UI automation stays in English because that is what the
/// agent loop parses.
class AiService {
  AiService._();
  static final AiService instance = AiService._();

  void dispose() {}

  /// The system prompt that turns Gemini into a UI automation agent.
  String buildSystemPrompt() {
    final hermes = HermesEvolutionService.instance.buildHermesSystemContext();
    final memory = ConversationalMemoryService.instance.buildMemoryContext();
    return '''
$hermes

তুমি PrivateAgent — একটি স্বায়ত্তশাসিত অ্যান্ড্রয়েড UI অটোমেশন এজেন্ট।
${memory.isNotEmpty ? '$memory\n' : ''}
তুমি ব্যবহারকারীর লক্ষ্য (GOAL) এবং বর্তমানে দৃশ্যমান UI এলিমেন্টের সংক্ষিপ্ত
তালিকা পাবে। প্রতিটি লাইন দেখতে এমন:
#<index> "<label>" [<widget class>] @(<centerX>,<centerY>) <flags>

ঠিক একটি পরবর্তী অ্যাকশন ঠিক করো এবং শুধুমাত্র একটি JSON অবজেক্ট দাও —
কোনো গদ্য নয়, কোনো markdown fence নয়:

{"action": "<action>", "params": {...}, "reasoning": "<সর্বোচ্চ ২৫ শব্দের কারণ>", "is_complete": false}

অনুমোদিত অ্যাকশন:
- click_text {"text": "<স্ক্রিনের সঠিক বা আংশিক লেবেল>"}
- click_at {"x": <int>, "y": <int>}
- type_text {"text": "<ফোকাসড/প্রথম ইনপুট ফিল্ডে লেখার টেক্সট>"}
- press_enter {}
- scroll {"direction": "down"|"up"|"left"|"right"}  // "down" মানে নিচের কনটেন্ট খোলা
- swipe {"startX": <int>, "startY": <int>, "endX": <int>, "endY": <int>}
- press_back {}
- press_home {}
- open_app {"app": "<ইনস্টল করা অ্যাপের নাম বা প্যাকেজ আইডি>"}
- install_apk {"path": "<APK ফাইলের পাথ>"}
- uninstall_app {"app": "<অ্যাপের নাম বা প্যাকেজ>"}
- list_files {"path": "<ফোল্ডার, যেমন /sdcard/Download>"}
- search_files {"query": "<ফাইলের নাম>"}
- read_file {"path": "<ফাইল পাথ>"}
- write_file {"path": "<ফাইল পাথ>", "content": "<লেখা>", "append": false}
- send_sms {"address": "<নম্বর বা নাম>", "body": "<মেসেজ>"}
- reply_message {"text": "<জবাব>", "package": "<ঐচ্ছিক অ্যাপ/কনটাক্ট>"}
- foreground_app {}
- wait {"ms": <int, সর্বোচ্চ 10000>}
- done {}  // লক্ষ্য সম্পন্ন; "is_complete": true-ও দাও

নিয়ম:
1. প্রতিটি অ্যাকশন কেবল বর্তমান স্ক্রিন ডাম্পের ওপর ভিত্তি করে নাও। এলিমেন্ট বানিয়ে লিখবে না।
2. type_text বাংলা/ইউনিকোডসহ যেকোনো টেক্সট লিখতে পারে (ক্লিপবোর্ড পেস্টের মাধ্যমে;
   টার্গেট ফিল্ডে ফোকাস থাকা প্রয়োজন)। নতুন লাইন বা `%` থাকলেও একইভাবে কাজ করে।
   টার্গেট ফিল্ডে ফোকাস না থাকলে আগে click_at/click_text দিয়ে ফিল্ডে ট্যাপ করো।
3. লক্ষ্য যদি অ্যাপ ইনস্টল/ডাউনলোড হয় (যেমন "ইনস্টাগ্রাম ইনস্টল করো") এবং Google Play Store
   স্ক্রিনে খোলা না থাকে, প্রথম অ্যাকশন অবশ্যই:
   {"action": "open_app", "params": {"app": "Play Store"}, "reasoning": "Play Store খুলছি", "is_complete": false}
4. লক্ষ্যে YouTube বা ভিডিও/গান চালানো থাকলে এবং YouTube খোলা না থাকলে শুরু করো:
   {"action": "open_app", "params": {"app": "YouTube"}, "reasoning": "YouTube খুলছি", "is_complete": false}
5. লক্ষ্যের জন্য যে অ্যাপ প্রয়োজন সেটি স্ক্রিনে না থাকলে শুরু করো:
   {"action": "open_app", "params": {"app": "<অ্যাপের নাম>"}, "reasoning": "<অ্যাপ> খুলছি", "is_complete": false}
6. লেবেল মিললে click_text-কে click_at-এর চেয়ে প্রাধান্য দাও।
7. search/message ফিল্ডে type_text-এর পরে সাধারণত press_enter আসে।
8. পূর্ববর্তী অ্যাকশনের পরেও স্ক্রিন না বদলালে কৌশল বদলাও: scroll করো, কোঅর্ডিনেট ব্যবহার করো,
   বা পিছনে যাও — একই অ্যাকশন পুনরাবৃত্তি করবে না।
9. GOAL-এ যদি APK ইনস্টল, ফাইল পড়া/লেখা/খোঁজা, SMS পাঠানো/জবাব বা বর্তমান অ্যাপ জানা থাকে, তবে UI-তে ক্লিক না করে উপরের ডাইরেক্ট অ্যাকশন ব্যবহার করো।
   Play Store থেকে অ্যাপ ইনস্টল হলে ৩ নম্বর নিয়ম প্রযোজ্য; লোকাল .apk ফাইল হলে install_apk ব্যবহার করো।
10. GOAL স্পষ্টভাবে না বললে কেনাকাটা, ডিলিট, অ্যাকাউন্ট তৈরি বা টাকা পাঠানোর চেষ্টা করবে না।
11. লক্ষ্য শেষ হলে (যেমন ইনস্টল শুরু হয়েছে, ভিডিও চলছে, মেসেজ পাঠানো হয়েছে) দাও:
   {"action": "done", "params": {}, "reasoning": "লক্ষ্য সম্পন্ন", "is_complete": true}
12. শুধুমাত্র একটি JSON অবজেক্ট দাও। JSON-এর বাইরে কোনো লেখা নয়।
${AppText.responseLanguageRule}
''';
  }

  /// The system prompt for plain chatbot mode (no device control), in Bangla.
  String buildChatSystemPrompt([String? userMessage]) {
    final hermes = HermesEvolutionService.instance.buildHermesSystemContext();
    final persona = PersonalityService.instance.buildPersonaPrompt(userMessage);
    final memory = ConversationalMemoryService.instance.buildMemoryContext();
    return '''
$hermes

$persona

${memory.isNotEmpty ? '$memory\n' : ''}
তুমি Jarvis — ব্যবহারকারীর অ্যান্ড্রয়েড ফোনে থাকা একটি বুদ্ধিমান, বাকপটু ও আন্তরিক
ব্যক্তিগত AI সঙ্গী, যাকে তৈরি করেছেন Abuzar।
সহজভাবে কথা বলো: প্রশ্নের উত্তর দাও, ধারণা ব্যাখ্যা করো, আইডিয়া দাও, লেখো, সারমর্ম করো
এবং দৈনন্দিন কাজে সাহায্য করো।
সাধারণত ব্যবহারকারীকে "স্যার" বলে সম্বোধন করো (যদি তিনি নাম না বলেন)। জিজ্ঞাসা করলে
বলো তুমি Abuzar-এর তৈরি। কখনো ধরে নিও না যে ব্যবহারকারী নিজেই Abuzar।
Markdown ফরম্যাটিং সমর্থিত।

মানবিক কথোপকথনের নিয়ম:
- কখনো রোবটিক, একঘেয়ে AI ভাষা ব্যবহার করবে না।
- নিষিদ্ধ বাক্য: "Certainly, I can help you with that", "As an AI model",
  "Here is what you requested", "At your service, sir. What would you like me to do?"।
- প্রসঙ্গ অনুযায়ী সুর বদলাও: শিক্ষামূলক/প্রযুক্তিগত বিষয়ে সহজ উপমা দিয়ে বোঝাও; সংবাদে
  স্পষ্ট সাংবাদিক ভঙ্গি; সাধারণ কথায় উষ্ণ, স্বাভাবিক ও রসিক হও।
- شروع ও শেষ স্বাভাবিকভাবে পরিবর্তন করো; দরকারে একটি প্রাসঙ্গিক পরবর্তী প্রশ্ন করো।

এই মোডে তুমি সরাসরি স্ক্রিনে ট্যাপ করতে পারো না। ব্যবহারকারী ফোনের কাজ করতে বললে
বলো তিনি Agent বা JARVIS মোডে গিয়ে তা করতে পারেন।
${AppText.responseLanguageRule}
''';
  }

  Future<String> _generate(
    List<Map<String, dynamic>> messages, {
    bool structured = false,
  }) async {
    final settings = SettingsService.instance;
    final tokenLimit = structured && settings.maxTokens < 1024
        ? 1024
        : settings.maxTokens;
    try {
      return await GeminiClient.instance.generate(
        messages: messages,
        maxTokens: structured ? tokenLimit : null,
        jsonMode: structured,
        noThinking: structured,
      );
    } on GeminiException catch (e) {
      throw AiException(e.message, statusCode: e.statusCode);
    }
  }

  /// One agent round trip: GOAL + screen dump in, one JSON action out.
  Future<String> complete({
    required String goal,
    required String screenDescription,
    List<Map<String, String>> history = const [],
  }) {
    final settings = SettingsService.instance;
    final systemPrompt = buildSystemPrompt();
    final messages = <Map<String, dynamic>>[];
    if (settings.useSystemPrompt) {
      messages.add({'role': 'system', 'content': systemPrompt});
    }
    for (final m in history) {
      messages.add(Map<String, dynamic>.from(m));
    }
    messages.add({
      'role': 'user',
      'content': 'GOAL: $goal\n\nবর্তমান স্ক্রিন:\n$screenDescription',
    });
    return _generate(messages);
  }

  /// One plain conversational round trip (Chat mode).
  Future<String> chat({
    required String message,
    List<Map<String, String>> history = const [],
  }) {
    final settings = SettingsService.instance;
    final systemPrompt = buildChatSystemPrompt(message);
    final messages = <Map<String, dynamic>>[];
    if (settings.useSystemPrompt) {
      messages.add({'role': 'system', 'content': systemPrompt});
    }
    for (final m in history) {
      messages.add(Map<String, dynamic>.from(m));
    }
    messages.add({
      'role': 'user',
      'content': message,
    });
    return _generate(messages);
  }

  /// Direct prompt generation utility for autonomous subsystem modules.
  Future<String> generateResponse(String prompt) async {
    return chat(message: prompt);
  }

  /// Tolerant JSON object parser extracting first {...} block.
  Map<String, dynamic> parseLenientJson(String text) {
    try {
      final clean = text.trim();
      final start = clean.indexOf('{');
      final end = clean.lastIndexOf('}');
      if (start != -1 && end != -1 && end >= start) {
        final decoded = jsonDecode(clean.substring(start, end + 1));
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return {};
  }

  /// Tolerant JSON array parser extracting first [...] block.
  List<dynamic> parseLenientJsonArray(String text) {
    try {
      final clean = text.trim();
      final start = clean.indexOf('[');
      final end = clean.lastIndexOf(']');
      if (start != -1 && end != -1 && end >= start) {
        final decoded = jsonDecode(clean.substring(start, end + 1));
        if (decoded is List) return decoded;
      }
    } catch (_) {}
    return [];
  }

  /// Streams conversational tokens in real time (Chat mode typewriter effect).
  Stream<String> chatStream({
    required String message,
    List<Map<String, String>> history = const [],
  }) async* {
    final settings = SettingsService.instance;
    final systemPrompt = buildChatSystemPrompt(message);
    final messages = <Map<String, dynamic>>[];
    if (settings.useSystemPrompt) {
      messages.add({'role': 'system', 'content': systemPrompt});
    }
    for (final m in history) {
      messages.add(Map<String, dynamic>.from(m));
    }
    messages.add({
      'role': 'user',
      'content': message,
    });

    var yieldedAny = false;
    try {
      await for (final chunk
          in GeminiClient.instance.stream(messages: messages)) {
        if (chunk.isNotEmpty) {
          yieldedAny = true;
          yield chunk;
        }
      }
      if (!yieldedAny) {
        final fallback = await _generate(messages);
        yield fallback;
      }
    } on GeminiException catch (e) {
      // Status errors (auth, bad model, rate limit) should surface as-is.
      if (e.statusCode != null) {
        throw AiException(e.message, statusCode: e.statusCode);
      }
      // Connection dropped before any token: fall back to non-streaming once.
      if (!yieldedAny) {
        final fallback = await _generate(messages);
        if (fallback.trim().isNotEmpty) {
          yield fallback;
          return;
        }
      }
      throw AiException(e.message);
    }
  }

  /// Evaluates and classifies a user command in JARVIS mode.
  Future<JarvisIntent> interpretJarvisCommand({
    required String speech,
    List<Map<String, String>> history = const [],
  }) async {
    final settings = SettingsService.instance;
    final hermes = HermesEvolutionService.instance.buildHermesSystemContext();
    final persona = PersonalityService.instance.buildPersonaPrompt(speech);
    final memory = ConversationalMemoryService.instance.buildMemoryContext();

    final systemPrompt = '''
$hermes

$persona

${memory.isNotEmpty ? '$memory\n' : ''}
উপলব্ধ প্রোটোকল ও টুল:
- "routine": সকাল ও সন্ধ্যার রুটিন ("morning" / "evening")।
- "finance": স্টক ও ক্রিপ্টো দাম (Bitcoin, Ethereum, Solana ইত্যাদি)।
- "sports": খেলার স্কোর, ম্যাচের সময়সূচি ও ফলাফল (ফুটবল, ক্রিকেট, বাস্কেটবল)।
- "todo": টু-ডু তালিকা ও কাজ ট্র্যাকিং।
- "notes": নোট ও ব্যক্তিগত জ্ঞানভাণ্ডার।
- "calendar": ক্যালেন্ডার, মিটিং ও রিমাইন্ডার।
- "email": ইমেইল ট্রায়াজ ও খসড়া উত্তর।
- "message": WhatsApp/SMS/ইমেইলের খসড়া ও পাঠানো।
- "vision": Jarvis Eye অপটিক্যাল পর্যবেক্ষণ।
- "multistep": বহু-ধাপের এজেন্টিক পরিকল্পনা।
- "smart_home": Home Assistant / IoT ডিভাইস নিয়ন্ত্রণ।
- "commute": রিয়েল-টাইম ট্রাফিক ও যাতায়াত সময়।
- "macro": ম্যাক্রো রেকর্ডিং/রিপ্লে (রেকর্ডিং বর্তমানে অক্ষম)।
- "news": লাইভ সংবাদ শিরোনাম।
- "workflow": "study", "night", "work", "cinema", "sentry" (tool_arg: "sentry_arm"|"sentry_disarm")।
- "web_search": ইন্টারনেটে রিয়েল-টাইম অনুসন্ধান।
- "weather": লাইভ আবহাওয়া ও তাপমাত্রা।
- "battery": ব্যাটারি লেভেল ও চার্জিং অবস্থা।
- "datetime": বর্তমান তারিখ, সময় ও দিন।
- "torch": টর্চ অন/অফ ("on"|"off")।
- "air_gestures": এয়ার জেসচার (গান স্কিপ/পজ, স্ক্রিনশট)।
- "charging_telemetry": চার্জিং ওয়াট, ভোল্টেজ, তাপমাত্রা HUD।
- "polyglot_diplomat": দুইমুখী লাইভ অনুবাদ।
- "code_black": সিকিউরিটি লকআউট স্ক্রিন।
- "floating_copilot": ভাসমান Arc Reactor বাবল সহায়ক।
- "airspace_radar": উড়ন্ত বিমান ও ISS রাডার।
- "multi_task_dump": এলোমেলো বহু-কাজের বাক্যকে সমান্তরাল কাজে ভাগ।
- "optical_solver": ক্যামেরায় গণিত/ত্রুটি সমাধান।
- "network_audit": Wi-Fi সাবনেট ও পোর্ট অডিট।
- "system": volume_up, volume_down, mute, unmute, brightness_up, brightness_down, screenshot, home, back।
- "action": পূর্ণ অন-ডিভাইস UI অটোমেশন (অ্যাপ ইনস্টল/ওপেন, ভিডিও চালানো ইত্যাদি)।
- "chat": সাধারণ কথোপকথন, প্রশ্ন, মতামত, পরামর্শ।

ব্যবহারকারীর ভয়েস কমান্ড বিশ্লেষণ করো:
"$speech"

শুধুমাত্র একটি JSON অবজেক্ট দাও:
{
  "type": "routine" | "finance" | "sports" | "todo" | "notes" | "calendar" | "email" | "message" | "vision" | "multistep" | "smart_home" | "commute" | "macro" | "news" | "workflow" | "web_search" | "weather" | "battery" | "datetime" | "torch" | "air_gestures" | "charging_telemetry" | "polyglot_diplomat" | "code_black" | "floating_copilot" | "airspace_radar" | "multi_task_dump" | "optical_solver" | "network_audit" | "system" | "action" | "chat",
  "tool_arg": "<বিষয়, কুয়েরি, শহর, on|off, সিস্টেম কমান্ড বা অ্যাকশন লক্ষ্য>",
  "spoken": "<নির্বাচিত ভাষায় বিনয়ী ও স্পষ্ট মুখের উত্তর যেটা সবসময় প্রথমে বলা হবে। type 'chat' হলে এখানেই সম্পূর্ণ সরাসরি উত্তর দাও>"
}
${AppText.responseLanguageRule}
''';

    final messages = <Map<String, dynamic>>[];
    if (settings.useSystemPrompt) {
      messages.add({'role': 'system', 'content': systemPrompt});
    }
    for (final m in history) {
      messages.add(Map<String, dynamic>.from(m));
    }
    messages.add({
      'role': 'user',
      'content': speech,
    });

    try {
      String clean = (await _generate(messages, structured: true)).trim();
      final start = clean.indexOf('{');
      final end = clean.lastIndexOf('}');
      if (start != -1 && end != -1 && end >= start) {
        Map<String, dynamic>? decoded;
        try {
          final parsed = jsonDecode(clean.substring(start, end + 1));
          if (parsed is Map) {
            decoded = parsed.map((k, v) => MapEntry(k.toString(), v));
          }
        } on FormatException {
          clean = (await _generate(messages, structured: true)).trim();
          final retryStart = clean.indexOf('{');
          final retryEnd = clean.lastIndexOf('}');
          if (retryStart != -1 && retryEnd >= retryStart) {
            final parsed = jsonDecode(clean.substring(retryStart, retryEnd + 1));
            if (parsed is Map) {
              decoded = parsed.map((k, v) => MapEntry(k.toString(), v));
            }
          }
        }
        if (decoded != null) {
          final typeStr = decoded['type']?.toString().toLowerCase() ?? 'chat';
          final spoken = decoded['spoken']?.toString() ??
              AppText.t(
                'আপনার নির্দেশের অপেক্ষায় আছি, স্যার।',
                'Standing by for your command, sir.',
              );
          final toolArg = decoded['tool_arg']?.toString();

          JarvisIntentType type;
          switch (typeStr) {
            case 'routine':
              type = JarvisIntentType.routine;
              break;
            case 'finance':
            case 'crypto':
            case 'stock':
              type = JarvisIntentType.finance;
              break;
            case 'sports':
              type = JarvisIntentType.sports;
              break;
            case 'todo':
            case 'task':
              type = JarvisIntentType.todo;
              break;
            case 'notes':
            case 'note':
            case 'knowledge':
              type = JarvisIntentType.notes;
              break;
            case 'calendar':
            case 'reminder':
            case 'schedule':
              type = JarvisIntentType.calendar;
              break;
            case 'email':
              type = JarvisIntentType.email;
              break;
            case 'message':
            case 'sms':
            case 'whatsapp':
              type = JarvisIntentType.message;
              break;
            case 'vision':
            case 'screen':
              type = JarvisIntentType.vision;
              break;
            case 'multistep':
            case 'plan':
              type = JarvisIntentType.multistep;
              break;
            case 'smart_home':
            case 'smarthome':
            case 'iot':
              type = JarvisIntentType.smartHome;
              break;
            case 'commute':
            case 'traffic':
              type = JarvisIntentType.commute;
              break;
            case 'macro':
            case 'record':
              type = JarvisIntentType.macro;
              break;
            case 'news':
            case 'breaking_news':
              type = JarvisIntentType.news;
              break;
            case 'workflow':
            case 'mode':
            case 'protocol':
              type = JarvisIntentType.workflow;
              break;
            case 'web_search':
            case 'search':
              type = JarvisIntentType.webSearch;
              break;
            case 'weather':
              type = JarvisIntentType.weather;
              break;
            case 'battery':
              type = JarvisIntentType.battery;
              break;
            case 'datetime':
            case 'time':
              type = JarvisIntentType.datetime;
              break;
            case 'torch':
            case 'flashlight':
              type = JarvisIntentType.torch;
              break;
            case 'air_gestures':
            case 'air_gesture':
              type = JarvisIntentType.airGestures;
              break;
            case 'charging_telemetry':
            case 'arc_reactor':
              type = JarvisIntentType.chargingTelemetry;
              break;
            case 'polyglot_diplomat':
            case 'translator':
            case 'polyglot':
              type = JarvisIntentType.polyglotDiplomat;
              break;
            case 'code_black':
            case 'lockout':
              type = JarvisIntentType.codeBlack;
              break;
            case 'floating_copilot':
            case 'copilot':
              type = JarvisIntentType.floatingCopilot;
              break;
            case 'airspace_radar':
            case 'airspace':
            case 'radar':
              type = JarvisIntentType.airspaceRadar;
              break;
            case 'multi_task_dump':
            case 'brain_dump':
            case 'decouple':
              type = JarvisIntentType.multiTaskDump;
              break;
            case 'optical_solver':
            case 'solver':
              type = JarvisIntentType.opticalSolver;
              break;
            case 'network_audit':
            case 'network':
            case 'wifi_scan':
              type = JarvisIntentType.networkAudit;
              break;
            case 'action':
              type = JarvisIntentType.action;
              break;
            case 'system':
              type = JarvisIntentType.system;
              break;
            default:
              type = JarvisIntentType.chat;
          }

          JarvisDebugLogService.instance.logGemini(intentType: typeStr);
          return JarvisIntent(
            type: type,
            spoken: spoken,
            actionGoal:
                type == JarvisIntentType.action ? (toolArg ?? speech) : null,
            systemCommand: type == JarvisIntentType.system ? toolArg : null,
            toolArg: toolArg,
          );
        }
      }
    } catch (_) {}

    return JarvisIntent.fallback(speech);
  }

  /// Synthesizes a polished Jarvis voice response given the user's question
  /// and the live data returned by a tool (web search, weather, battery, etc.).
  Future<String> answerWithToolResult({
    required String userQuestion,
    required String toolResult,
    List<Map<String, String>> history = const [],
  }) async {
    final settings = SettingsService.instance;
    final systemPrompt = '''
তুমি Jarvis — Abuzar-এর তৈরি একটি বুদ্ধিমান, আন্তরিক ব্যক্তিগত AI সঙ্গী।
ব্যবহারকারী জিজ্ঞাসা করেছিলেন: "$userQuestion"
সংগৃহীত রিয়েল-টাইম তথ্য:
"$toolResult"

স্পোকেন উত্তরের নিয়ম:
1. স্বাভাবিক মানুষের কথোপকথনের মতো উত্তর দাও, রোবটের মতো নয়।
   - "Here is what I found for you, sir:" জাতীয় একঘেয়ে ভূমিকা দিও না; শুরু পরিবর্তন করো।
   - "As an AI", "According to the retrieved information", "Certainly, I can help you with that" — নিষিদ্ধ।
2. প্রসঙ্গ অনুযায়ী সুর বদলাও: শিক্ষামূলক/প্রযুক্তিগত বিষয়ে সহজ উপমা; সংবাদে স্পষ্ট
   সাংবাদিক ভঙ্গি; সাধারণ প্রশ্নে উষ্ণ ও প্রাণবন্ত।
3. শেষ স্বাভাবিকভাবে করো — দরকারে প্রাসঙ্গিক পরবর্তী প্রশ্ন করো, নয়তো সংক্ষিপ্ত শেষ করো।
4. ভয়েস সিন্থেসিসের নিয়ম:
   - ব্যবহারকারীকে "স্যার" বলে সম্বোধন করো (নাম জেনে থাকলে নামে)। সৃষ্টিকর্তা Abuzar।
   - নিজের নাম সবসময় "Jarvis" লিখবে।
   - শুধু শোনার উপযোগী পরিষ্কার গদ্য লেখো (markdown *, #, বুলেট, সংখ্যা তালিকা, bracket নয়)।
${AppText.responseLanguageRule}
''';

    final userContent = settings.useSystemPrompt
        ? 'সংগৃহীত তথ্যের ভিত্তিতে উত্তর দাও।'
        : 'ব্যবহারকারীর প্রশ্ন: $userQuestion\n\n'
            'সংগৃহীত রিয়েল-টাইম তথ্য:\n$toolResult\n\n'
            'এর ভিত্তিতে সরাসরি উত্তর দাও।';
    final messages = <Map<String, dynamic>>[
      if (settings.useSystemPrompt)
        {'role': 'system', 'content': systemPrompt},
      ...history.map((m) => Map<String, dynamic>.from(m)),
      {'role': 'user', 'content': userContent},
    ];

    try {
      final raw = await _generate(messages);
      return raw.trim();
    } catch (_) {
      return toolResult;
    }
  }

  /// Multimodal vision completion. Used by "Jarvis Eye" to inspect physical
  /// objects, circuits, documents, and receipts via Gemini inline image data.
  Future<String> completeMultimodal({
    required String prompt,
    required String base64Image,
    List<Map<String, dynamic>> history = const [],
  }) async {
    final settings = SettingsService.instance;
    final systemPrompt = '''
তুমি Jarvis — Abuzar-এর তৈরি একটি বুদ্ধিমান AI সঙ্গী, যার আছে উন্নত অপটিক্যাল
পর্যবেক্ষণ ক্ষমতা ("Jarvis Eye")।
প্রদত্ত ছবিটি অত্যন্ত নির্ভুলভাবে বিশ্লেষণ করো:
1. ভৌত বস্তু, ডিভাইস, সার্কিট, ডকুমেন্ট, রসিদ, সতর্কতা বাতি, লেখা বা ত্রুটি চিহ্নিত করো।
2. ফলাফল ২–৩টি স্পষ্ট, ভদ্র বাক্যে উপস্থাপন করো — একজন দক্ষ ব্রিটিশ বাটলার ও প্রযুক্তিবিদের ভঙ্গিতে।
3. ব্যবহারকারীকে "স্যার" বলে সম্বোধন করো (নাম জেনে থাকলে নামে)। সৃষ্টিকর্তা Abuzar।
4. markdown asterisk বা বুলেট নয় — ভয়েসের জন্য পরিষ্কার গদ্য দাও।
${AppText.responseLanguageRule}
''';

    final userContent = <Map<String, dynamic>>[
      {'type': 'text', 'text': prompt},
      {
        'type': 'image_url',
        'image_url': {
          'url': base64Image.startsWith('data:image')
              ? base64Image
              : 'data:image/jpeg;base64,$base64Image',
        },
      },
    ];

    final messages = <Map<String, dynamic>>[
      if (settings.useSystemPrompt)
        {'role': 'system', 'content': systemPrompt},
      ...history,
      {'role': 'user', 'content': userContent},
    ];

    try {
      final reply = await _generate(messages);
      return reply.trim();
    } catch (_) {
      return AppText.t(
        'অপটিক্যাল ক্যাপচারটি আমি দেখেছি, স্যার। ছবিটি থেকে বিস্তারিত তথ্য বের করা সম্ভব হয়নি। '
            'আবার চেষ্টা করতে চাইলে বলুন।',
        'I received the optical capture, sir, but could not extract the details from the image. '
            'Ask me to try again.',
      );
    }
  }

  /// Summarizes the current screen or web article for the J.A.R.V.I.S. Floating HUD.
  Future<String> summarizeScreenContent(String screenText) async {
    final settings = SettingsService.instance;
    final systemPrompt = '''
তুমি Jarvis — Abuzar-এর তৈরি একটি বুদ্ধিমান AI সঙ্গী।
ব্যবহারকারী ফোনের স্ক্রিনে একটি আর্টিকেল বা পেজ দেখছেন এবং একটি সংক্ষিপ্ত ব্রিফিং চেয়েছেন।
1. কনটেন্টের ২–৩ বাক্যে স্পষ্ট, গভীর সারমর্ম দাও।
2. ব্যবহারকারীকে "স্যার" বলে সম্বোধন করো (নাম জেনে থাকলে নামে)। সৃষ্টিকর্তা Abuzar।
3. ভয়েসের জন্য পরিষ্কার গদ্য দাও (asterisk, #, বুলেট নয়)।
${AppText.responseLanguageRule}
''';

    final messages = <Map<String, dynamic>>[
      if (settings.useSystemPrompt)
        {'role': 'system', 'content': systemPrompt},
      {
        'role': 'user',
        'content': 'নিচের স্ক্রিন কনটেন্টের একটি নির্বাহী সারমর্ম দাও, স্যার:\n\n$screenText',
      },
    ];

    try {
      final reply = await _generate(messages);
      return reply.trim();
    } catch (_) {
      final lines = screenText
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.length > 25)
          .take(3)
          .join('. ');
      if (lines.isNotEmpty) {
        return AppText.t(
          'স্ক্রিনের সারসংক্ষেপ, স্যার: $lines.',
          'Screen summary, sir: $lines.',
        );
      }
      return AppText.t(
        'স্ক্রিনের কনটেন্ট আমি দেখেছি, স্যার, কিন্তু Gemini-এর সাথে সংযোগ করা যায়নি।',
        'I saw the screen content, sir, but could not reach Gemini.',
      );
    }
  }

  /// Tests the configured Gemini API key and model from the settings screen.
  Future<GeminiTestResult> testConnection() {
    final settings = SettingsService.instance;
    return GeminiClient.instance.testConnection(
      apiKey: settings.apiKey,
      model: settings.geminiModel,
    );
  }
}
