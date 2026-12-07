# تشغيل Asset Flow — Windows Desktop

هذا الإصدار يعمل محلياً باستخدام Flutter Desktop وSQLite. لا يحتاج إلى Supabase أو Firebase أو اتصال إنترنت لحفظ البيانات.

## المتطلبات للبناء من المصدر
- Windows 10/11 64-bit.
- Flutter SDK stable.
- Visual Studio مع workload **Desktop development with C++**.

## تشغيل من المصدر
```powershell
flutter doctor
flutter config --enable-windows-desktop
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

## بناء Windows
```powershell
flutter build windows --release
```
المخرجات في `build/windows/x64/runner/Release/`. وزّع المجلد كاملاً أو ZIP، وليس EXE وحده؛ يحتاج التطبيق إلى ملفات DLL ومجلد data.

## تنزيل نسخة دون بناء محلي
1. افتح https://github.com/ibrahemsy/asset-flow-flutter/actions
2. اختر أحدث تشغيل **Publish Asset Flow Windows preview** وتأكد من نجاحه.
3. نزّل حزمة Windows من صفحة الإصدار أو Artifacts وفك ضغطها كاملة.
4. شغّل EXE الموجود داخل المجلد.

الإصدارات: https://github.com/ibrahemsy/asset-flow-flutter/releases

أحدث حزمة اجتازت التحليل والاختبارات وبناء Windows وفحص ZIP: [Windows Preview 207](https://github.com/ibrahemsy/asset-flow-flutter/releases/tag/windows-v1.0.0-preview.207). [تنزيل ZIP مباشرة](https://github.com/ibrahemsy/asset-flow-flutter/releases/download/windows-v1.0.0-preview.207/Asset-Flow-Windows-Local-SQLite.zip).

حزمة Preview 207 مبنية من الالتزام `0e97f541ad3338eba2c9dd29d6729796b4d93407`، واجتازت 131 اختباراً آلياً والتحليل الثابت وبناء Windows والتحقق من محتويات ZIP. هذا لا يثبت وحده أن البرنامج اختُبر على جهاز Windows فعلي.

نجاح التحليل والاختبارات وحده لا يثبت أن البرنامج اختُبر على جهاز Windows فعلي.

## قاعدة البيانات
- ينشئ التطبيق SQLite تلقائياً عند أول تشغيل.
- يعرض مسار قاعدة البيانات في شاشة النسخ الاحتياطي والاستعادة.
- البيانات تخص حساب Windows الحالي ولا تتزامن تلقائياً مع أجهزة أو حسابات أخرى.
- لا توجد شاشة دخول أو صلاحيات منفصلة؛ كل من يستطيع فتح التطبيق يستطيع تنفيذ العمليات المتاحة بما فيها الحذف.

## الباركود
- قارئ USB: استخدم قارئ Keyboard Wedge، وضع المؤشر في حقل الباركود ثم امسح الرمز.
- كاميرا الهاتف: نموذج الجهاز يتضمن ماسح mobile_scanner على المنصات المدعومة. نسخة Windows تعتمد على قارئ USB أو الإدخال اليدوي ما لم يتوفر دعم كاميرا Windows ويُختبر فعلياً.

## النسخ الاحتياطي والنقل
1. افتح شاشة النسخ الاحتياطي وأنشئ ملف `.sqlite` أو `.db` على قرص خارجي.
2. انقل الملف إلى الكمبيوتر الآخر.
3. شغّل التطبيق مرة لتهيئة مجلد البيانات.
4. من شاشة النسخ الاحتياطي اختر الملف وأكد الاستعادة.
5. تحقق من أعداد الأجهزة والعهدة والحركات والسويتشات والتقارير.

الاستعادة تستبدل البيانات الحالية. يتحقق التطبيق من سلامة الملف ويحتفظ بنسخة جانبية من قاعدة البيانات السابقة قبل الاستبدال. احتفظ بنسخة مستقلة قبل أي استعادة مهمة.

## ترحيل الإصدار السحابي القديم
التحويل إلى SQLite لا ينقل بيانات Supabase تلقائياً. لا تحذف المشروع القديم قبل التحقق من اكتمال النقل.
1. خذ نسخة احتياطية من المصدر.
2. صدّر الجداول المدعومة إلى Excel.
3. استورد أوراق الأجهزة وبطاقات العهدة والحركات والصيانة ودليل الهواتف والشبكات والسويتشات والمنافذ من الشاشات المناسبة.
4. راجع السجلات المرفوضة والتكرارات.
5. قارن أعداد السجلات وعينات البيانات وعلاقات الأجهزة بالمنافذ.
6. أنشئ نسخة SQLite بعد نجاح النقل.

قد لا تنتقل حسابات Auth والجلسات وملفات Storage وإعدادات المشروع وخدماته عبر Excel. لا تعتبر نقل الجداول نقلاً كاملاً لكل خدمات النظام القديم.

## حدود التشغيل والأمان
- التطبيق محطة عمل محلية وليس نظاماً متعدد المستخدمين المتزامنين.
- لا تشارك ملف SQLite عبر مجلد شبكة ولا تفتحه من عدة أجهزة في الوقت نفسه.
- احمِ حساب Windows ومجلد البيانات والنسخ الاحتياطية؛ لا توجد صلاحيات داخل التطبيق تمنع الحذف.
- إذا لزم تشغيل عدة أجهزة على قاعدة مشتركة، فهذا يتطلب خادماً محلياً ومصادقة وصلاحيات مناسبة، وليس مشاركة ملف SQLite.

## القبول قبل التسليم
- نجاح GitHub Actions على آخر commit: https://github.com/ibrahemsy/asset-flow-flutter/actions
- نجاح التحليل والاختبارات وبناء Windows والتحقق من ZIP.
- تشغيل الحزمة على Windows 10/11 فعلياً.
- اختبار الإضافة والتعديل والحذف والبحث في الوحدات.
- اختبار قارئ USB فعلياً.
- اختبار استيراد Excel وتصديره وإعادة الاستيراد.
- اختبار إنشاء نسخة احتياطية واستعادتها والتحقق من البيانات.
- مراجعة العربية وRTL وحجم النافذة.

## دليل نقل البيانات

راجع [دليل ترحيل البيانات إلى SQLite المحلية](docs/LOCAL_DATA_MIGRATION_RUNBOOK.md) لمعرفة ترتيب استيراد الأجهزة والعهدة والحركات والصيانة والهواتف والشبكات والسويتشات، وكيفية التحقق من الأعداد والعلاقات وحفظ نسخة رجوع.


**سلامة ملف التنزيل (Preview 207):** الحجم `14,354,915` بايت، وبصمة SHA-256:
`d66cc415ec0291b1363db33ad7a3ff08cee93b927155595ba6cefdc8d8b73c83`


## أحدث حزمة تم التحقق منها — Preview 207

- [Windows Preview 207](https://github.com/ibrahemsy/asset-flow-flutter/releases/tag/windows-v1.0.0-preview.207)
- [تنزيل ZIP](https://github.com/ibrahemsy/asset-flow-flutter/releases/download/windows-v1.0.0-preview.207/Asset-Flow-Windows-Local-SQLite.zip)
- commit: `0e97f541ad3338eba2c9dd29d6729796b4d93407`.
- اجتاز 131 اختباراً آلياً، والتحليل الثابت، وبناء Windows وفحص ZIP.
- الحجم: `14,354,915` بايت. SHA-256: `d66cc415ec0291b1363db33ad7a3ff08cee93b927155595ba6cefdc8d8b73c83`.
- لا تزال اختبارات التشغيل اليدوي والماسح USB والاستعادة وترحيل العينة مطلوبة قبل اعتماد الإنتاج.


## تحقق أحدث مصدر التطوير

- اجتاز commit `0e97f541ad3338eba2c9dd29d6729796b4d93407` التحليل الثابت وجميع **131 اختباراً آلياً**.
- تتضمن Preview 207 هذه التعديلات، وقد اجتاز بناء Windows وفحص محتويات ZIP والنشر.


## أحدث إصدار Windows والتحقق الحالي — 7 ديسمبر 2026

- [Windows Preview 211](https://github.com/ibrahemsy/asset-flow-flutter/releases/tag/windows-v1.0.0-preview.211) — [تنزيل ZIP](https://github.com/ibrahemsy/asset-flow-flutter/releases/download/windows-v1.0.0-preview.211/Asset-Flow-Windows-Local-SQLite.zip).
- commit الإصدار: `3a14942f408cb989df4548e5d3385c042b85acf7`؛ **134 اختباراً** ناجحاً، وتحليل ثابت وبناء Windows وفحص ZIP.
- الحجم `14,355,584` بايت؛ SHA-256 `3a7db7f0367afc07ee7ad47d8d10e6b6a389ebbdf356662bf9738253ca94c734`.
- أحدث commit للمصدر `3c16a0a10f42af3db8448f3b447d42848af5512f` أضاف فحصاً صارماً لنوع معرّف JSON؛ نجح التحليل و**135 اختباراً**. بناء Windows ونشر المعاينة لهذا commit ما زالا قيد التنفيذ.
- اختبار التشغيل الفعلي على Windows وقارئ USB والطباعة والنسخ/الاستعادة وترحيل عينة بيانات ما زالت مطلوبة قبل اعتماد الإنتاج.


## آخر حزمة Windows منشورة — Preview 213

- [Windows Preview 213](https://github.com/ibrahemsy/asset-flow-flutter/releases/tag/windows-v1.0.0-preview.213) · [تنزيل ZIP](https://github.com/ibrahemsy/asset-flow-flutter/releases/download/windows-v1.0.0-preview.213/Asset-Flow-Windows-Local-SQLite.zip).
- commit الحزمة: `3c16a0a10f42af3db8448e5d3385c042b85acf7`.
- اجتازت **135 اختباراً آلياً** والتحليل الثابت وبناء Windows وفحص ZIP.
- الحجم: `14,355,404` بايت؛ SHA-256: `d944e752289feccc0a1f59e15e91645c116f5fc8dbf5acd2c7c897074a7c4ec0`.
- أحدث مصدر التطوير يضيف رفض مفاتيح SQLite غير النصية أو المحاطة بمسافات زائدة في ملفات النسخ الاحتياطي؛ اختباراته الجديدة قيد التحقق الآلي ولم تُنشر لها حزمة بعد.
- لا تزال تجربة Windows الفعلية وقارئ USB والنسخ/الاستعادة وترحيل عينة بيانات مطلوبة قبل التسليم الإنتاجي.


## أحدث حزمة Windows منشورة — Preview 250 (7 ديسمبر 2026)

- [صفحة الإصدار](https://github.com/ibrahemsy/asset-flow-flutter/releases/tag/windows-v1.0.0-preview.250)
- [تنزيل Asset-Flow-Windows-Local-SQLite.zip](https://github.com/ibrahemsy/asset-flow-flutter/releases/download/windows-v1.0.0-preview.250/Asset-Flow-Windows-Local-SQLite.zip)
- Commit: `26851bd846b3e359af0b7bd749beeba37bd236cd`.
- اجتازت الحزمة التحليل الثابت و**153 اختباراً آلياً** وبناء Windows وفحص ZIP.
- حجم ZIP: `14,378,334` بايت.
- [سجل نشر الإصدار](https://github.com/ibrahemsy/asset-flow-flutter/actions/runs/47773172967) · [سجل التحقق والبناء](https://github.com/ibrahemsy/asset-flow-flutter/actions/runs/47773172981).

هذه حزمة معاينة مبنية آلياً. لم يثبت بعد تشغيلها على جهاز Windows الفعلي أو اختبار قارئ USB والطباعة والنسخ/الاستعادة وترحيل بيانات حقيقية. اتبع قائمة القبول قبل اعتماد الإنتاج.
