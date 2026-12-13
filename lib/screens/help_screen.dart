import 'package:flutter/material.dart';

/// Help and operating guidance for the standalone SQLite edition.
class LocalHelpScreen extends StatelessWidget {
  const LocalHelpScreen({super.key});

  static const sections = <(String, String)>[
    ('العمل دون إنترنت', 'يحفظ التطبيق بياناته في قاعدة SQLite محلية على هذا الكمبيوتر. لا يحتاج التشغيل اليومي إلى حساب سحابي أو اتصال بخادم.'),
    ('الأدوار والصلاحيات', 'المدير يدير المستخدمين ويعتمد الطلبات. الفني ينفذ عمليات الإدخال والعهدة والشبكات. المشاهد يطّلع على البيانات ويرسل طلبات التعديل والحذف والإضافة للموافقة.'),
    ('إدارة الأصول', 'أضف الأصل مع رقم الأصل والباركود والرقم التسلسلي والموقع والحالة. قارئ USB من نوع Keyboard Wedge يعمل عند تركيز المؤشر داخل حقل الباركود.'),
    ('محاضر العهدة', 'من قسم إدارة العهدة نفّذ تسليم عدة أجهزة أو إرجاعها أو نقلها بين الموظفين أو استبدال جهاز. تنفذ العمليات داخل معاملة SQLite واحدة وتحفظ سجل الحركة والتدقيق.'),
    ('الشبكات والمنافذ', 'سجل الشبكات والسويتشات أولاً، ثم أنشئ منافذ السويتش واربط الأجهزة بها. يمكن ترك المنفذ فارغاً وتخصيصه لاحقاً.'),
    ('المرفقات', 'تُحفظ المرفقات داخل مجلد بيانات التطبيق المحلي، وتظهر ضمن النسخة الاحتياطية. لا تحذفها من مجلد التطبيق يدوياً.'),
    ('النسخ الاحتياطي', 'من قائمة الحساب اختر نسخ احتياطي محلي لحفظ ملف ZIP يتضمن قاعدة البيانات والمرفقات. الاستعادة تستبدل البيانات الحالية بعد فحص الأرشيف وقاعدة البيانات.'),
    ('حماية البيانات', 'قاعدة SQLite والمرفقات وملفات النسخ الاحتياطي غير مشفرة في هذا الإصدار. احمِ حساب Windows ومجلد البيانات والنسخ الاحتياطية، واستخدم قرصاً مشفراً عند نقلها.'),
    ('الطباعة', 'يمكن فتح محضر العهدة وحفظ نموذج HTML ثم طباعته من المتصفح باستخدام Ctrl+P. التوقيع الإلكتروني والطباعة الأصلية المباشرة غير متاحين حالياً.'),
    ('قيود الإصدار', 'مسح الكاميرا، والعمل المتزامن بين عدة أجهزة، والتوقيع الإلكتروني، والتشفير على مستوى الملفات، واعتماد الطباعة على كل طابعة تحتاج إلى تطوير أو اختبار منفصل.'),
  ];

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('المساعدة ودليل التشغيل', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        const Text('إرشادات النسخة المحلية المستقلة من Asset Flow.'),
        const SizedBox(height: 16),
        for (final section in sections)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ExpansionTile(
              title: Text(section.$1, style: const TextStyle(fontWeight: FontWeight.w600)),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [Align(alignment: Alignment.centerRight, child: Text(section.$2))],
            ),
          ),
      ],
    ),
  );
}
