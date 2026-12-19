# J.A.R.V.I.S. (PrivateAgent)

Root-চালিত Android AI সহায়ক — Google Gemini API, বাংলা-প্রথম UI/ভয়েস এবং allowlisted privileged device control।

> এই সংস্করণে কোনো Accessibility Service, Shizuku বা একাধিক AI provider নেই। স্ক্রিন নিয়ন্ত্রণ Android root (`su`) ও একটি সীমিত allowlist-এর মাধ্যমে হয়।

## মূল বৈশিষ্ট্য

- **Gemini-শুধু AI**: চ্যাট, এজেন্ট, JARVIS ভয়েস, vision, টুল উত্তর — সব AI ফিচার Google Gemini ব্যবহার করে। ডিফল্ট মডেল `gemini-2.5-flash`.
- **Root-ভিত্তিক ডিভাইস কন্ট্রোল**: ট্যাপ, সোয়াইপ, স্ক্রল, কী, টেক্সট, স্ক্রিন ডাম্প ও স্ক্রিনশট allowlisted `RootBridge` দিয়ে চলে।
- **বাংলা/ইউনিকোড টেক্সট ইনপুট**: সাধারণ ASCII লেখার জন্য `input text`; বাংলা/ইউনিকোড, newline বা `%` থাকলে clipboard + paste keyevent ব্যবহার হয় (টার্গেট ফিল্ডে ফোকাস থাকা প্রয়োজন)।
- **নিরাপদ API key**: Gemini API key Android Keystore (AES-256-GCM) দিয়ে এনক্রিপ্ট হয়ে শুধু ciphertext আকারে সংরক্ষিত হয়; SharedPreferences plaintext fallback নেই।
- **ভয়েস ও HUD**: বাংলা-প্রথম voice recognition/TTS, Arc Reactor ও hologram HUD, floating co-pilot overlay, air gestures, sentry, airspace radar ও আরও অনেক মডিউল।
- **Root permission ম্যানেজমেন্ট**: Settings → App Permissions-এ রুট স্ট্যাটাস প্রতিবার নতুন করে probe হয়; সুপারইউজার অনুমতি না দিলে স্পষ্ট error দেখানো হয়।

## Root allowlist

নিচের অ্যাকশনগুলো ছাড়া arbitrary shell command চালানোর কোনো API নেই:

`device_info`, `tap`, `swipe`, `scroll`, `key`, `type_text`, `dump_ui`, `screenshot`, `screen_size`, `set_brightness`, `get_brightness`, `app_start`, `app_force_stop`।

সব root command background executor-এ চলে এবং actual exit code/timeout result ফেরত দেয়; ব্যর্থ command কখনো সফল হিসেবে দেখানো হয় না।

## Android permission

| Permission | কেন দরকার |
|---|---|
| Microphone | Voice recognition ও hands-free শোনা |
| SMS / Contacts | SMS triage ও contact lookup |
| Notifications | System notification ও background alerts |
| Notification Listener | Email/SMS notification পড়া (Android Settings থেকে চালু) |
| Overlay | Floating Co-Pilot bubble |
| Battery optimization exemption | Background voice/automation স্থিতিশীল রাখা |
| Root (`su`) | Screen control, app launch/stop, brightness, screenshots |

## Build

Requirements: Flutter `^3.12.2`, Android SDK (min SDK 26), OpenJDK 17+।

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

> এই repository-তে কোনো APK/AAB prebuilt নেই এবং যেখানে Flutter/Dart dependencies resolve করা যায়নি সেখানে analyzer/test/build চালানো সম্ভব নয়।

## Important limitations

- Live macro recording অক্ষম (AccessibilityEvent capture দরকার ছিল); আগে সেভ করা ম্যাক্রো replay করা যায়।
- UI dump `uiautomator`-এর ওপর নির্ভরশীল; কিছু OEM বা secure/lock screen-এ কাজ করে না।
- Clipboard paste কিছু app-এ focused field না থাকলে কাজ নাও করতে পারে; তখন স্পষ্ট error দেখানো হয়।
- Screen control-এর জন্য ডিভাইসে root (`su`) অনুমোদিত থাকতে হবে।
- Gemini API key, model availability, quota ও billing Google-এর account policy অনুযায়ী।

## Project structure

- `android/app/src/main/kotlin/com/privateagent/private_agent/MainActivity.kt` — platform channels, speech, sensors, root-backed screen handlers
- `RootBridge.kt` — root shell session, allowlist ও `RootActions`
- `SecureStore.kt` — Android Keystore-backed encrypted storage
- `lib/services/root_service.dart` — Dart root channel client
- `lib/services/screen_automation_service.dart` — screen control API
- `lib/services/ai_service.dart` — Gemini prompts, chat, intent routing
- `lib/services/settings_service.dart` — settings ও secure API key persistence
- `lib/services/macro_recorder_service.dart` — disabled recording ও replay
- `lib/services/floating_copilot_service.dart` — floating overlay lifecycle

## Documentation

বিস্তারিত migration ও known limitations: [MIGRATION_NOTES_BN.md](MIGRATION_NOTES_BN.md)
