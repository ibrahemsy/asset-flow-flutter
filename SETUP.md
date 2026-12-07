# تشغيل نظام إدارة الأصول والعهدة

## المتطلبات
- Flutter SDK (الإصدار المستقر المستخدم في CI).
- مشروع Supabase المرتبط بالتطبيق.
- Android SDK لبناء APK؛ لا يلزم إعداد Firebase.

## إعداد Supabase

المشروع مهيأ افتراضياً على مشروع Supabase المرتبط بالمستودع. عنوان المشروع والمفتاح العام publishable key موجودان كقيم افتراضية عامة داخل خدمة التهيئة، ويمكن تجاوزهما عند البناء:

```bash
flutter pub get
flutter run \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_SUPABASE_PUBLISHABLE_KEY
```

لا تضع مفتاح `service_role` في تطبيق Flutter أو GitHub؛ التطبيق يستخدم المفتاح العام فقط، والحماية تعتمد على RLS.

### إعداد أول مدير
1. أنشئ مستخدم المدير في Supabase → Authentication → Users.
2. تحقق من البريد ومعرّف Auth UID.
3. عيّن الدور `primary_admin` لذلك المعرّف في `private.admin_assignments` من SQL Editor بصلاحيات مالك المشروع.
4. لا تستخدم كلمة مرور افتراضية أو تضعها في المستودع.

لا ينشئ التطبيق مديراً تلقائياً ولا يسمح للمستخدم بمنح نفسه صلاحيات مدير. راجع `docs/SUPABASE_DATABASE_ACCESS.md` وملفات `supabase/migrations/`.

## منصات التشغيل والبناء

ملفات Android وWeb موجودة في المستودع:

```bash
flutter pub get
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub
flutter build web --release
flutter build apk --release
flutter build windows --release
```

- Windows: `build/windows/x64/runner/Release/` (يجب توزيع المجلد كاملاً أو ZIP).
- الويب: `build/web/`
- Android APK: `build/app/outputs/flutter-apk/app-release.apk` (للتثبيت المباشر).
- Android App Bundle: `build/app/outputs/bundle/release/app-release.aab` (صيغة Google Play).
- لا ترفع APK/AAB إلى المتجر قبل التأكد من أن البناء موقّع بمفتاح الإصدار الخاص بمالك التطبيق. إذا لم تُضف أسرار التوقيع إلى GitHub Actions فالناتج مخصص للاختبار فقط.
- iOS: يخرج CI نسخة `Runner.app` غير موقّعة للتحقق والبناء؛ التوزيع الفعلي يتطلب Apple Developer Team وشهادة توزيع وملف Provisioning Profile ثم إنشاء IPA موقّع.

## قارئ الباركود
- USB: استخدم قارئاً يعمل بوضع Keyboard Wedge، ثم ضع المؤشر في حقل الباركود وامسح الرمز.
- كاميرا الهاتف: اضغط زر مسح الكاميرا بجانب حقل الباركود وامنح إذن الكاميرا.

## التصدير
- تصدير Excel مدعوم.
- تصدير Google Sheets متوقف مؤقتاً إلى أن تتم إضافة تكامل Google OAuth مستقل عن Firebase.

## ملاحظات التسليم
- التطوير الحالي على فرع `feature/supabase-windows-completion`؛ PR #7 مفتوح كمسودة ولم يُدمج.
- لا تدمج PR #2 إلى `main` قبل مراجعة المالك وموافقته.
- لم يتم تنفيذ نقل بيانات أو صلاحيات إلى مدير جديد؛ عملية التسليم تتطلب تحديد حساب الوجهة والتحقق منه أولاً.


## توقيع Android للإنتاج

البناء الآلي الحالي يستخدم توقيع debug إذا لم يُجهّز المالك مفتاح نشر. لتفعيل توقيع الإصدار:

1. أنشئ keystore خاصاً بالمالك على جهاز آمن باستخدام الأمر التالي (غيّر alias إذا رغبت، ولا تستخدم كلمة مرور ضعيفة):
   ```bash
   keytool -genkeypair -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
   احفظ كلمات المرور واسم alias؛ ستحتاجها عند إعداد أسرار GitHub.
2. لا ترفع keystore أو كلمات المرور إلى Git ولا ترسلها في المحادثة.
3. أضف القيم التالية في إعدادات المستودع → Settings → Secrets and variables → Actions:
   - `ANDROID_KEYSTORE_BASE64`: محتوى keystore بعد تحويله إلى Base64.
   - `ANDROID_STORE_PASSWORD`: كلمة مرور keystore.
   - `ANDROID_KEY_ALIAS`: اسم المفتاح.
   - `ANDROID_KEY_PASSWORD`: كلمة مرور المفتاح.
   لتحويل الملف إلى Base64 على Windows PowerShell (نفّذ الأمر من المجلد الذي يحتوي الملف):
   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks")) | Set-Clipboard
   ```
   وعلى Linux/macOS:
   ```bash
   base64 -w 0 upload-keystore.jks
   ```
4. سيجهز GitHub Actions ملف التوقيع مؤقتاً أثناء البناء، ثم يستخدم توقيع المالك تلقائياً.
5. احتفظ بالمفتاح وكلمات المرور بأمان؛ فقدان مفتاح التوقيع قد يمنع تحديث التطبيق المنشور بنفس هوية الحزمة.

إذا لم تُضف الأسرار، يبقى APK الناتج مخصصاً للاختبار وليس للنشر في المتجر.


### توقيع iOS
بناء iOS الموجود في CI غير موقع (no-codesign) ولا يمكن تثبيته أو توزيعه كنسخة إنتاجية قبل إعداد Apple Developer signing. يتطلب ذلك حساب Apple Developer، وApple Distribution certificate، وProvisioning Profile، وTeam ID، ثم إعداد أسرار GitHub Actions المناسبة. لا ترفع ملفات الشهادة أو كلمات مرورها إلى Git.

## نتيجة بناء التحقق الأخيرة (16 نوفمبر 2026)

تم التحقق من commit `3fa8e76e091ffdf9263d19330d6ecd837ba6320b` عبر [GitHub Actions run #249](https://github.com/ibrahemsy/asset-flow-flutter/actions/runs/43775661458)، وكانت المهام التالية ناجحة:
- Flutter static analysis وUnit/Widget tests.
- Web release build.
- Android APK وAndroid App Bundle.
- iOS unsigned app build ورفع مشروع iOS الناتج.

أسماء مخرجات التشغيل:
- `asset-flow-web`
- `asset-flow-android-apk-testing-only`
- `asset-flow-android-aab-testing-only`
- `asset-flow-ios-unsigned-app`
- `asset-flow-ios-project`

**تنبيه توقيع موثق:** لم تكن أسرار توقيع المالك مضافة إلى هذا التشغيل؛ لذلك صنّف CI مخرجات Android صراحةً على أنها `testing-only`. كما أن iOS مخرج غير موقّع. نجاح البناء والاختبارات لا يعني أن التطبيق اجتاز اختبار أجهزة فعلية أو أصبح جاهزاً للنشر في المتاجر. لا تستخدم هذه الملفات كإصدار إنتاجي.

مخرجات GitHub Actions محفوظة وفق مدة الاحتفاظ الافتراضية للـ artifacts، وقد تنتهي صلاحية روابط التنزيل؛ أنشئ إصداراً جديداً عند الحاجة إلى ملفات حديثة.

### تدقيق إزالة Firebase وتوقيع CI (16 نوفمبر 2026)
- لا توجد حزم Firebase مباشرة في `pubspec.yaml` ولا حزم Firebase Auth/Database/Firestore في كود التطبيق.
- يحتوي APK على مكتبات Android أصلية مساعدة بأسماء `firebase-components` و`firebase-encoders` مصدرها سلسلة تبعيات Google ML Kit المستخدمة في مسح الباركود. هذه المكتبات لا تعني أن التطبيق يستخدم Firebase كخلفية أو مصادقة؛ الخلفية الفعلية هي Supabase. لم أحذفها لأن ذلك قد يعطل قارئ الباركود.
- تم تشديد شروط GitHub Actions: لا تُسمّى مخرجات Android بأنها موقّعة إنتاجياً إلا إذا كانت أسرار التوقيع الأربعة كلها موجودة (Base64 keystore وكلمتا المرور واسم alias). إذا نقص أي سر، تُصنّف المخرجات Testing only.
- لم تُضف أسرار توقيع المالك إلى المستودع أو المحادثة.
- أضيف إلى CI فحص وقائي يرفض أي مرجع إلى Firebase SDK أو ملفات Firebase القديمة داخل `lib/` أو `pubspec.yaml`؛ لا يمنع ذلك مكتبات Google الأصلية الانتقالية التي قد يعتمد عليها ماسح الباركود.


## أحدث تحقق آلي — 16 نوفمبر 2026 (CI #256)

تم التحقق من commit `070a221c16120cfa3d5cc1bfd28fe9596f4b0211` عبر [GitHub Actions run #256](https://github.com/ibrahemsy/asset-flow-flutter/actions/runs/43831436946). نجحت مهمتا `analyze-and-test` و`build-ios-unsigned` بالكامل، بما يشمل تحليل Flutter والاختبارات وبناء Web وAndroid APK/AAB وiOS.

المخرجات الحالية:
- `asset-flow-web`
- `asset-flow-android-apk-testing-only`
- `asset-flow-android-aab-testing-only`
- `asset-flow-ios-unsigned-app`
- `asset-flow-ios-project`

مخرجات Android الحالية ما زالت Testing only لأن أسرار توقيع المالك غير مهيأة في GitHub Actions. ومخرج iOS غير موقّع. لذلك هذا تحقق بناء ناجح وليس إصداراً إنتاجياً قابلاً للنشر في المتاجر. يتطلب الإطلاق توقيع Android بمفتاح المالك، وتوقيع iOS بحساب Apple Developer وشهادة توزيع وملف Provisioning Profile، ثم اختبارات قبول على أجهزة فعلية.
