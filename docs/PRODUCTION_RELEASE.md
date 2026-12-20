# دليل إغلاق الإصدار الإنتاجي — Asset Flow

هذا الملف يوضح المتطلبات اللازمة لإنتاج حزم توزيع موقّعة. نجاح بناء Flutter أو اجتياز الاختبارات لا يعني تلقائياً أن الحزمة جاهزة للنشر التجاري.

## حالة الفرع الحالية

- فرع الإصدار: `feature/asset-flow-dotnet-sqlite-platform`.
- طلب الدمج: PR #24 ما زال Draft وغير مدمج.
- الخادم: ASP.NET Core / .NET 10، قاعدة SQLite، حزمة Windows self-contained.
- Windows: برنامج Flutter Desktop محمول مع SQLite3MC.
- Android وiOS: يستخدمان الآن محرك SQLite3MC عبر FFI؛ أضيفت اختبارات تشغيل على محاكي Android ومحاكي iOS.
- Web: يبني على SQLite/IndexedDB، لكن قاعدة المتصفح لا تستخدم حالياً تشفير SQLite3MC؛ لا تعتبر حماية بيانات المتصفح مكافئة لتشفير قواعد التطبيقات الأصلية.
- محاضر العهدة المنشأة دون اتصال: ما زال يلزم تنفيذ Outbox وإعادة تشغيل idempotent على الخادم. لا تُرسل هذه المحاضر عبر CRUD عام حتى لا يتم تجاوز المعاملة الذرية للخادم.
- النشر السحابي للويب: يتطلب إصلاح اعتماد Cloudflare؛ فحص Cloudflare الحالي أعاد Authentication error رغم نجاح بناء Web artifact.

## إعداد توقيع Android بملكية صاحب التطبيق

أنشئ مفتاح الرفع على جهاز آمن وتأكد من حفظ نسخة احتياطية غير متصلة. لا ترفع ملف JKS أو كلمات المرور إلى Git.

مثال إنشاء المفتاح (نفّذ الأمر محلياً وعدّل البيانات وفق بيانات الناشر):

```powershell
keytool -genkeypair -v -keystore asset-flow-upload.jks -keyalg RSA -keysize 4096 -validity 10000 -alias asset-flow-upload
[Convert]::ToBase64String([IO.File]::ReadAllBytes("asset-flow-upload.jks")) | Set-Clipboard
```

أضف القيم التالية في GitHub Repository → Settings → Secrets and variables → Actions → New repository secret:

- `ANDROID_KEYSTORE_BASE64`: محتوى Base64 لملف JKS.
- `ANDROID_KEYSTORE_PASSWORD`: كلمة مرور ملف JKS.
- `ANDROID_KEY_ALIAS`: الاسم الذي اخترته للمفتاح.
- `ANDROID_KEY_PASSWORD`: كلمة مرور المفتاح.

لا تستخدم كلمة مرور افتراضية. احتفظ بنسخة احتياطية من ملف JKS وكلمات المرور؛ فقدان مفتاح التطبيق قد يمنع تحديث التطبيق المنشور.

## إعداد توقيع iOS

من حساب Apple Developer الخاص بصاحب التطبيق، جهّز:

- شهادة Apple Distribution وصدّرها من Keychain بصيغة P12 مع كلمة مرور.
- App Store provisioning profile مطابقاً لمعرّف التطبيق `com.ibrahemsy.assetFlowFlutter`.
- Team ID الخاص بحساب Apple Developer.

أضف الأسرار التالية إلى GitHub:

- `IOS_DISTRIBUTION_CERTIFICATE_BASE64`: ملف P12 بصيغة Base64.
- `IOS_DISTRIBUTION_CERTIFICATE_PASSWORD`: كلمة مرور ملف P12.
- `IOS_PROVISIONING_PROFILE_BASE64`: ملف provisioning profile بصيغة Base64.
- `IOS_TEAM_ID`: معرّف فريق Apple.

لا تشارك شهادة التوزيع أو ملف P12 في مستودع Git أو في محادثة عامة. استخدم حساب Apple الذي يملكه الناشر.

## تشغيل مسار الحزم الموقّعة

بعد إضافة الأسرار والتحقق منها، افتح GitHub Actions وشغّل:

`Asset Flow signed production mobile releases`

المسار يفشل عمداً عند غياب أسرار التوقيع أو اختلاف Bundle ID/Team ID، ولا يعود إلى debug signing. مخرجاته المتوقعة:

- Android App Bundle (AAB) وAPK موقّعان بمفتاح الناشر.
- iOS IPA موقّع بشهادة Apple Distribution وملف provisioning المطابق.

## متطلبات الخادم قبل ربط أجهزة متعددة

حزمة الخادم الحالية self-contained لويندوز وتستخدم SQLite، لكن مشغّلها يربط الخدمة افتراضياً على `127.0.0.1:5080`. هذا مناسب لخادم محلي على الجهاز نفسه فقط، ولا يجعل الخدمة متاحة تلقائياً للهواتف أو الأجهزة الأخرى.

للنشر الشبكي يجب إعداد:

1. اسم نطاق ثابت وشهادة TLS صالحة.
2. Reverse proxy مثل IIS أو Caddy أو Nginx أمام الخادم، مع تمرير HTTPS إلى المنفذ الداخلي.
3. قواعد Firewall تسمح بالوصول من الشبكات المصرح بها فقط.
4. قائمة CORS محددة بعناوين Web الصحيحة، لا wildcard مع بيانات اعتماد.
5. نسخ احتياطي دوري متسق لمجلد قاعدة SQLite ومجلد المرفقات ومفتاح JWT مع اختبار استعادة فعلي.
6. سياسة تدوير وحفظ أسرار ومفاتيح التشفير.

لا تفتح HTTP على الإنترنت مباشرة. لا تستخدم الحزمة الحالية كخادم عام قبل تنفيذ هذه الخطوات واختبارها.

## بوابات القبول قبل تسمية أي حزمة «نهائية»

- اجتياز بناء واختبارات Windows وAndroid وiOS وWeb على نفس commit.
- نجاح اختبارات تشغيل SQLite3MC على Android وiOS، وليس مجرد البناء.
- نجاح اختبارات End-to-End على شاشات التطبيق مع الأدوار المختلفة.
- استكمال مزامنة العهدة غير المتصلة بمفتاح عملية ثابت وإعادة تشغيل آمنة تمنع المحاضر والحركات المكررة.
- تشفير بيانات Web أو اعتماد تصميم أمني بديل موثق قبل حفظ بيانات حساسة في المتصفح.
- توقيع Android وiOS بمفاتيح صاحب التطبيق والتحقق من الشهادات.
- إعداد HTTPS ونشر Web وخادم API واختبار الاتصال من أجهزة متعددة.
- اختبار تثبيت نظيف، وترقية نسخة سابقة، والنسخ الاحتياطي والاستعادة.
- مراجعة أمنية نهائية، ثم تحويل PR #24 من Draft إلى Ready وإصدار رقم نسخة وملفات checksums.

الحزم غير الموقعة أو التي تعتمد على debug signing تظل حزم تحقق، وليست حزم توزيع نهائية.
