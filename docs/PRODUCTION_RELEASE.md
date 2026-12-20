# دليل إغلاق الإصدار الإنتاجي — Asset Flow

هذا الملف يوضح المتطلبات اللازمة لإنتاج حزم توزيع موقّعة. نجاح بناء Flutter أو اجتياز الاختبارات لا يعني تلقائياً أن الحزمة جاهزة للنشر التجاري.

## حالة الفرع الحالية

- فرع الإصدار: `feature/asset-flow-dotnet-sqlite-platform`.
- طلب الدمج: PR #24 ما زال Draft وغير مدمج.
- الخادم: ASP.NET Core / .NET 10، قاعدة SQLite، حزمة Windows self-contained.
- Windows: برنامج Flutter Desktop محمول مع SQLite3MC.
- Android وiOS: يستخدمان الآن محرك SQLite3MC عبر FFI؛ أضيفت اختبارات تشغيل على محاكي Android ومحاكي iOS.
- قاعدة Flutter المحلية: مخطط SQLite v22. Windows وAndroid وiOS تستخدم SQLite3MC؛ Web يستخدم `sqlite3mc.wasm` مع `multipleciphers-indexeddb` وWebCrypto-backed secure storage لمفتاح القاعدة.
- محاضر العهدة دون اتصال: Outbox محلي دائم ومعرّف UUID ثابت للتسليم والإرجاع والنقل والاستبدال؛ الخادم يسجل بصمة الطلب والإيصال في المعاملة نفسها، ويعيد المحضر السابق عند التكرار المتطابق ويرفض UUID المعاد استخدامه بمحتوى مختلف.
- المرفقات: نقطة metadata متعددة الصفحات، رفع/تنزيل ومقارنة SHA-256، استعادة ملف محلي مفقود/متضرر من المصدر المركزي، وtombstone لحذف المرفق دون اتصال.
- اختبار Chrome على commit `25b2626` نجح في التشفير ورفض المفتاح الخاطئ دون فقد البيانات. اختبار ترحيل قاعدة Web القديمة غير المشفرة أُضيف إلى التحقق الحالي ولم يكتمل CI الخاص به بعد.
- Android/Windows/iOS/Web artifacts تُبنى على CI؛ وجود artifact لا يعني اكتمال كل اختبارات runtime أو التوقيع. نشر Web على Cloudflare ما زال يتطلب إصلاح صلاحية المصادقة، ونشر API عن بعد يتطلب HTTPS reverse proxy لأن المشغّل يستمع إلى loopback فقط.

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

- اجتياز جميع وظائف CI (Windows وAndroid وiOS وWeb) على commit واحد، بما فيها اختبار SQLite3MC runtime على محاكي Android وiOS واختبارات Chrome لتشفير IndexedDB وترحيل قاعدة Web قديمة.
- اجتياز اختبارات E2E لواجهات Flutter مع API وحسابات director/technician/viewer، بما في ذلك انقطاع الشبكة وإعادة تشغيل المزامنة المتكررة.
- اختبار سياسة التعارض على جميع جداول التشغيل تحت التعديلات المتزامنة؛ المزامنة العامة الحالية لا تزال تعتمد مقارنة الطوابع الزمنية ولا تمثل حلاً تعارضياً نهائياً.
- اختبار المرفقات على جميع الأنظمة، بما في ذلك التخزين المحلي، quota، refresh، إصلاح الملف، النسخ الاحتياطي والاستعادة.
- توقيع Android AAB/APK بمفتاح الإصدار المملوك لصاحب التطبيق، والتحقق من التوقيع والشهادات. لا تستخدم APK CI العادي للنشر.
- توقيع iOS IPA بشهادة Apple Distribution وملف App Store provisioning profile وفريق Apple المطابق.
- نشر Web على نطاق HTTPS فعلي بعد إعادة ربط صلاحيات Cloudflare، ونشر API خلف reverse proxy/TLS مع CORS وFirewall مضبوطين؛ لا تعرض HTTP loopback للإنترنت.
- اختبار النسخ الاحتياطي والاستعادة مع قاعدة SQLite والمرفقات ومفاتيح JWT/التشفير، ثم اختبار clean-install وupgrade على Windows/Android/iOS/Web.
- مراجعة أمنية نهائية، ثم تحويل PR #24 من Draft إلى Ready وإصدار رقم نسخة وchecksums وتعليمات التثبيت.

الحزم غير الموقعة أو التي تعتمد على debug signing تظل حزم تحقق، وليست حزم توزيع نهائية.
