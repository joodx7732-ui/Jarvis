import 'package:flutter/widgets.dart';

import 'settings_service.dart';

/// Lightweight bilingual string helper.
///
/// UI code uses [AppTextContext.t] so it rebuilds with `Localizations.localeOf`.
/// Non-widget services use [AppText.t] against the persisted setting.
class AppText {
  AppText._();

  static bool get isEnglish =>
      SettingsService.instance.language == AppLanguage.english;

  static String t(String bn, String en) => isEnglish ? en : bn;

  static String get speechLocale => SettingsService.instance.speechLocale;

  static final RegExp _banglaPattern = RegExp(r'[\u0980-\u09FF]');

  static const Map<String, String> _statusWords = {
    'STANDBY // SAY "HEY JARVIS"': 'স্ট্যান্ডবাই // “হেই জার্ভিস” বলুন',
    'READY // TAP TO TALK': 'প্রস্তুত // ট্যাপ করে বলুন',
    'LISTENING // AUDIO RECEPTORS ACTIVE': 'শোনা হচ্ছে // অডিও রিসেপ্টর সক্রিয়',
    'MICROPHONE UNAVAILABLE': 'মাইক্রোফোন পাওয়া যায়নি',
    'STANDBY // APP IN BACKGROUND': 'স্ট্যান্ডবাই // অ্যাপ ব্যাকগ্রাউন্ডে',
    'SAY "HEY JARVIS"': '“হেই জার্ভিস” বলুন',
    'TAP TO TALK': 'ট্যাপ করে বলুন',
    'AUDIO RECEPTORS ACTIVE': 'অডিও রিসেপ্টর সক্রিয়',
    'ASK A FOLLOW-UP OR COMMAND': 'একটি অনুসরণ প্রশ্ন বা কমান্ড দিন',
    'AWAITING RESPONSE': 'উত্তরের অপেক্ষায়',
    'SAY "YES" OR "NO"': '“হ্যাঁ” বা “না” বলুন',
    'CONFIRMED // ENGAGING': 'নিশ্চিত // চালু করা হচ্ছে',
    'DISMISSED // STANDING DOWN': 'প্রত্যাখ্যাত // স্ট্যান্ডবাই',
    'SYNTHESIZING EXECUTIVE BRIEFING': 'নির্বাহী ব্রিফিং সংশ্লেষণ করা হচ্ছে',
    'EXECUTIVE BRIEFING // READY': 'নির্বাহী ব্রিফিং // প্রস্তুত',
    'PROTOCOL ABORTED // STANDING DOWN': 'প্রোটোকল বাতিল // স্ট্যান্ডবাই',
    'COMPUTING // ANALYZING COMMAND': 'গণনা // কমান্ড বিশ্লেষণ',
    'FORM AUTOFILL // SURVEYING FIELDS': 'ফর্ম পূরণ // ক্ষেত্র যাচাই',
    'FORM AUTOFILL COMPLETE': 'ফর্ম পূরণ সম্পন্ন',
    'SYNTHESIZING HERMES CONTEXT': 'Hermes প্রসঙ্গ সংশ্লেষণ',
    'SELF-EVOLUTION COMPLETE': 'স্ব-বিবর্তন সম্পন্ন',
    'CODIFYING AUTONOMOUS MACRO': 'স্বয়ংক্রিয় ম্যাক্রো কোডিং',
    'OPTICAL SENSORS ACTIVE // SCANNING': 'অপটিক্যাল সেন্সর সক্রিয় // স্ক্যান',
    'SMART HOME IOT // DISPATCHING': 'স্মার্ট হোম আইওটি // পাঠানো হচ্ছে',
    'COMPUTING // COMMUTE & TRAFFIC TELEMETRY': 'গণনা // যাতায়াত ও ট্রাফিক তথ্য',
    'COMPUTING // SUMMARIZING ARTICLE': 'গণনা // নিবন্ধ সারমর্ম',
    'SENTRY PROTOCOL // ARMING WATCHDOG': 'সেন্ট্রি প্রোটোকল // ওয়াচডগ সক্রিয়',
    'SENTRY PROTOCOL // DISARMING': 'সেন্ট্রি প্রোটোকল // বন্ধ করা হচ্ছে',
    'POLYGLOT DIPLOMAT // TRANSLATING': 'বহুভাষিক দূত // অনুবাদ',
    'CODE BLACK // HARDWARE LOCKOUT': 'Code Black // হার্ডওয়্যার লকআউট',
    'HOLOGRAPHIC FLOATING CO-PILOT': 'হলোগ্রাফিক ভাসমান সহকারী',
    'AIRSPACE & SATELLITE RADAR SWEEP': 'আকাশসীমা ও স্যাটেলাইট রাডার স্ক্যান',
    'REAL-TIME OPTICAL HUD SOLVER': 'রিয়েল-টাইম অপটিক্যাল HUD সমাধান',
    'TACTICAL NETWORK CYBER AUDIT': 'ট্যাকটিক্যাল নেটওয়ার্ক অডিট',
    'HARDWARE TELEMETRY // DIRECT': 'হার্ডওয়্যার টেলিমেট্রি // সরাসরি',
    'STORAGE CRUD // EXECUTING DIRECTLY': 'স্টোরেজ ক্রুড // সরাসরি কার্যকর',
    'INITIALIZING WEB INTELLIGENCE': 'ওয়েব বুদ্ধিমত্তা শুরু হচ্ছে',
    'SYNTHESIZING WEB INTELLIGENCE': 'ওয়েব বুদ্ধিমত্তা সংশ্লেষণ',
    'WEB INTELLIGENCE RETRIEVED': 'ওয়েব বুদ্ধিমত্তা সংগৃহীত',
    'GATHERING NEWS HEADLINES': 'সংবাদ শিরোনাম সংগ্রহ',
    'SYNTHESIZING INTELLIGENCE BRIEFING': 'বুদ্ধিমত্তা ব্রিফিং সংশ্লেষণ',
    'NEWS TELEMETRY BROADCAST': 'সংবাদ ব্রডকাস্ট',
    'SEARCHING LIVE WEB RECORDS': 'লাইভ ওয়েব রেকর্ড খোঁজা হচ্ছে',
    'METEOROLOGICAL TELEMETRY': 'আবহাওয়া টেলিমেট্রি',
    'SYNTHESIZING WEATHER REPORT': 'আবহাওয়া রিপোর্ট সংশ্লেষণ',
    'METEOROLOGICAL REPORT COMPLETE': 'আবহাওয়া রিপোর্ট সম্পন্ন',
    'COMPUTING // MORNING BRIEFING': 'গণনা // সকালের ব্রিফিং',
    'COMPUTING // NIGHT PROTOCOL': 'গণনা // রাত্রির প্রোটোকল',
    'COMPUTING // FINANCIAL TELEMETRY': 'গণনা // আর্থিক তথ্য',
    'COMPUTING // SPORTS FIXTURES': 'গণনা // খেলার সময়সূচি',
    'COMPUTING // ACTIVATING TORCH': 'গণনা // টর্চ চালু',
    'COMPUTING // DEACTIVATING TORCH': 'গণনা // টর্চ বন্ধ',
    'TORCH ACTIVE': 'টর্চ সক্রিয়',
    'TORCH OFFLINE': 'টর্চ বন্ধ',
    'CONFIRMATION REQUIRED // HIGH RISK': 'নিশ্চিতকরণ প্রয়োজন // উচ্চ ঝুঁকি',
    'VOCAL RESPONSE COMPLETE': 'কণ্ঠ উত্তর সম্পন্ন',
    'STANDBY': 'স্ট্যান্ডবাই',
    'READY': 'প্রস্তুত',
    'LISTENING': 'শোনা হচ্ছে',
    'COMPUTING': 'গণনা',
    'SYNTHESIZING': 'সংশ্লেষণ',
    'PROCESSING': 'প্রক্রিয়াকরণ',
    'ACTIVE': 'সক্রিয়',
    'COMPLETE': 'সম্পন্ন',
    'FINISHED': 'সম্পন্ন',
    'SUCCESS': 'সফল',
    'FAILED': 'ব্যর্থ',
    'CANCELLED': 'বাতিল',
    'ABORTED': 'বাতিল',
    'OFFLINE': 'বন্ধ',
    'TELEMETRY': 'টেলিমেট্রি',
    'COMMUTE': 'যাতায়াত',
    'TRAFFIC': 'ট্রাফিক',
    'REPORT': 'রিপোর্ট',
    'OPTICAL': 'অপটিক্যাল',
    'SCAN': 'স্ক্যান',
    'SENSORS': 'সেন্সর',
    'NETWORK': 'নেটওয়ার্ক',
    'SECURITY': 'নিরাপত্তা',
    'AUDIT': 'অডিট',
    'INTELLIGENCE': 'বুদ্ধিমত্তা',
    'WEB': 'ওয়েব',
    'WEATHER': 'আবহাওয়া',
    'STORAGE': 'স্টোরেজ',
    'INDEXING': 'ইনডেক্সিং',
    'INDEXED': 'ইনডেক্স করা',
    'INSTALLING': 'ইনস্টল করা হচ্ছে',
    'LAUNCHING': 'চালু করা হচ্ছে',
    'PLAYING': 'চলছে',
    'BATTERY': 'ব্যাটারি',
    'DIAGNOSTICS': 'ডায়াগনস্টিকস',
    'CALENDAR': 'ক্যালেন্ডার',
    'REMINDER': 'রিমাইন্ডার',
    'SCHEDULED': 'নির্ধারিত',
    'EMAIL': 'ইমেইল',
    'INBOX': 'ইনবক্স',
    'MESSAGE': 'বার্তা',
    'DRAFT': 'খসড়া',
    'PREPARED': 'প্রস্তুত',
    'KNOWLEDGE': 'জ্ঞান',
    'RECORD': 'রেকর্ড',
    'SAVED': 'সংরক্ষিত',
    'RETRIEVAL': 'উদ্ধার',
    'PROXY': 'প্রক্সি',
    'PROTOCOL': 'প্রোটোকল',
    'MULTI-TASK': 'বহু-কাজ',
    'DECOUPLER': 'বিচ্ছিন্নকারক',
    'AIR GESTURES': 'এয়ার জেসচার',
    'SENTRY': 'সেন্ট্রি',
    'WATCHDOG': 'ওয়াচডগ',
    'SMART HOME': 'স্মার্ট হোম',
    'IOT': 'আইওটি',
    'ARC REACTOR': 'আর্ক রিঅ্যাক্টর',
    'CHARGING': 'চার্জিং',
    'POLYGLOT': 'বহুভাষিক',
    'DIPLOMAT': 'দূত',
    'TRANSLATING': 'অনুবাদ',
    'TRANSLATION': 'অনুবাদ',
    'RADAR': 'রাডার',
    'SWEEP': 'স্ক্যান',
    'OVERRIDE': 'ওভাররাইড',
    'GOAL': 'লক্ষ্য',
    'SYSTEM': 'সিস্টেম',
  };

  /// Best-effort translation of uppercase HUD/telemetry status lines.
  static String status(String raw) {
    if (isEnglish || raw.trim().isEmpty) return raw;
    if (_banglaPattern.hasMatch(raw)) return raw;
    var out = raw;
    final keys = _statusWords.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final key in keys) {
      out = out.replaceAll(
        RegExp(RegExp.escape(key), caseSensitive: false),
        _statusWords[key]!,
      );
    }
    return out;
  }

  static String get responseLanguageRule => isEnglish
      ? '''

CRITICAL LANGUAGE RULE:
- Always write the final user-facing reply in natural English.
- Even if earlier instructions or examples are in Bangla, the reply must be English.
- Never mix Bangla sentences into an English reply unless the user explicitly asks for Bangla text.'''
      : '''

গুরুত্বপূর্ণ ভাষার নিয়ম:
- চূড়ান্ত ব্যবহারকারী-মুখী উত্তর সর্বদা স্বাভাবিক বাংলায় লেখো।
- আগের নির্দেশ বা উদাহরণ ইংরেজিতে থাকলেও উত্তর বাংলাতেই দিতে হবে।
- ব্যবহারকারী স্পষ্টভাবে ইংরেজি লেখা চাইলে ছাড়া উত্তরে ইংরেজি বাক্য মিশিয়ে দেবে না।''';
}

extension AppTextContext on BuildContext {
  bool get isEnglishLocale => Localizations.localeOf(this).languageCode == 'en';

  String t(String bn, String en) => isEnglishLocale ? en : bn;
}
