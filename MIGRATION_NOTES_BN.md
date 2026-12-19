# JARVIS Root-only + Gemini Migration Notes (বাংলা)

এই সোর্সে বর্তমান আর্কিটেকচার ও গুরুত্বপূর্ণ সীমাবদ্ধতা:

## Root ও platform architecture

- **Accessibility Service নেই**: পুরোনো `AgentAccessibilityService` manifest registration, Kotlin service source ও XML config সরানো হয়েছে।
- **Shizuku নেই**: Shizuku dependency/provider সরানো হয়েছে।
- **একমাত্র privileged backend**: `android/app/src/main/kotlin/com/privateagent/private_agent/RootBridge.kt`-এর `RootBridge`/`RootActions`। `su` দিয়ে allowlisted action চলে; arbitrary shell command নেওয়ার কোনো API নেই।
- **Allowed actions**: `device_info`, `tap`, `swipe`, `scroll`, `key`, `type_text`, `dump_ui`, `screenshot`, `screen_size`, `set_brightness`, `get_brightness`, `app_start`, `app_force_stop`।
- **Background execution**: `RootChannel` একটি single-thread daemon executor ব্যবহার করে; MethodChannel result main thread-এ ফেরত যায়। `MainActivity`-এর root-backed screen handler-গুলোও blocking main thread-এ নয়, background-এ চলে।

## Result, root status ও text input

- প্রতিটি root action actual exit code/stdout/stderr/timeout ফেরত দেয়; ব্যর্থ বা timed-out command আর success হিসেবে দেখানো হয় না।
- Root availability কখনোই স্থায়ী positive cache হিসেবে রাখা হয় না। `RootBridge`, `RootService` ও permission screen প্রতিবার fresh probe করে, যাতে Magisk/KernelSU/Superuser থেকে root revoke করলে সাথে সাথে ধরা পড়ে।
- Root permission metadata `isSystemSettingsOnly` নয়; Settings → App Permissions থেকে সরাসরি `su` permission চাওয়া যায় এবং ব্যর্থ হলে actionable Bangla error দেখানো হয়।
- `input text` শুধু printable ASCII করতে পারে। বাংলা/ইউনিকোড, newline বা literal `%`-এর জন্য clipboard-এ লিখে root `input keyevent 279` (PASTE) পাঠানো হয়। Paste ব্যর্থ হলে `paste_failed` error দেখানো হয়; target field focus না থাকলে paste কাজ নাও করতে পারে।

## Storage ও permissions

- Gemini API key Android Keystore-backed AES-256-GCM `SecureStore.kt`-এ এনক্রিপ্ট হয়। `SecureStorageService` আর SharedPreferences plaintext fallback লেখে না; native storage ব্যর্থ হলে save `false` ফেরত দেয় এবং UI error দেখায়।
- পুরোনো plaintext key (`ai_api_key` বা `fallback_secure_*`) native storage-এ সফলভাবে migrate হলে তবেই মুছে ফেলা হয়। Migration ব্যর্থ হলে পুরোনো key delete করা হয় না এবং key সফলভাবে সংরক্ষিত হয়েছে বলে দাবি করা হয় না।
- App runtime permissions: microphone, SMS, contacts, notification; বিশেষ system access: notification listener, overlay, battery exemption, root (`su`)।

## AI provider ও system prompt

- **Gemini একমাত্র provider**: Ollama, DeepSeek, OpenRouter, NVIDIA, custom provider UI ও endpoints সরানো হয়েছে। ডিফল্ট মডেল `gemini-2.5-flash`।
- API key ছাড়া AI কাজ করে না, তবে root-নির্ভর non-AI device control আলাদা থাকে।
- `ai_use_system_prompt` user setting সংরক্ষিত থাকে; প্রথমবার না থাকলে ডিফল্ট `true`। Toggle বন্ধ করলে `AiService` কোনো request builder-এ (complete/chat/chatStream/intent/tool-result/vision/summarize) system prompt prepend করে না।

## বন্ধ বা সীমিত ফিচার

- **Macro recording নিষ্ক্রিয়**: live recording-এর জন্য AccessibilityEvent capture দরকার ছিল। Settings-এ start button/dialog misleading নয়, disabled state ও স্পষ্ট Bangla কারণ দেখানো হয়; HUD macro action disabled; voice শুরুর অনুরোধে honest limitation বলা হয়। আগে সেভ করা ম্যাক্রো replay/delete করা যায়।
- **Full observe-think-act screen automation**: root `dump_ui`, tap/swipe/type/key/inject করতে পারে, কিন্তু screen node পড়া `uiautomator`-এর ওপর নির্ভরশীল; কিছু OEM, lock screen বা `FLAG_SECURE` app-এ এটি সীমিত।
- **Bangla UI**: locale ও প্রধান AI/status messages বাংলা-first, তবে কিছু legacy screen/widget-এর hard-coded English text রয়ে গেছে।
- **Old docs**: আগের README-তে থাকা Accessibility Service, Shizuku, Ollama/multi-provider ও 100% offline LLM-এর দাবি বর্তমান সোর্সের সাথে মেলে না; README আপডেট করা হয়েছে।

## Build ও verification

- Android APK/AAB build এই environment-এ করা হয়নি।
- এখানে `.dart_tool`/resolved Flutter packages নেই, তাই `flutter analyze`, `flutter test` বা Gradle compile চালানো সম্ভব নয়; dependency install না করে শুধু source-level formatting/parsing যাচাই করা যায়।
- Real device-এ root grant/revoke, background executor, clipboard paste, overlay lifecycle ও Gemini API network test আলাদাভাবে যাচাই করা প্রয়োজন।
