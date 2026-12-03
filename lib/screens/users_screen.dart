import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../services/local_database_service.dart';
import '../utils/app_theme.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});
  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  bool _busy = false;

  Future<void> _backup() async {
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: 'حفظ نسخة احتياطية من قاعدة البيانات',
        fileName: 'asset-flow-backup.sqlite',
      );
      if (path == null) return;
      await LocalDatabaseService().backupTo(File(path));
      if (mounted) _message('تم حفظ النسخة الاحتياطية في: $path');
    } catch (e) {
      if (mounted) _message('فشل إنشاء النسخة الاحتياطية: $e', error: true);
    }
  }

  void _message(String value, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(value),
      backgroundColor: error ? AppTheme.danger : AppTheme.success,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Card(child: ListTile(
            leading: Icon(Icons.people_alt_outlined, color: AppTheme.primary, size: 34),
            title: Text('وضع استخدام مشترك', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('يفتح البرنامج مباشرة دون حسابات أو كلمات مرور. جميع مستخدمي هذا الكمبيوتر لديهم الصلاحيات نفسها لإضافة البيانات وتعديلها وحذفها وإدارة السجلات.'),
          )),
          const Card(child: ListTile(
            leading: Icon(Icons.storage_rounded, color: AppTheme.primary, size: 34),
            title: Text('قاعدة بيانات محلية SQLite', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('تُحفظ البيانات على هذا الكمبيوتر فقط. لا يعتمد الحفظ على Supabase أو Firebase أو الإنترنت.'),
          )),
          Card(child: FutureBuilder<String>(
            future: LocalDatabaseService().databasePath,
            builder: (context, snapshot) => ListTile(
              leading: const Icon(Icons.folder_open, color: AppTheme.primary),
              title: const Text('موقع ملف قاعدة البيانات'),
              subtitle: SelectableText(snapshot.data ?? 'جارٍ تحديد المسار...'),
            ),
          )),
          Card(child: ListTile(
            leading: const Icon(Icons.backup_outlined, color: AppTheme.primary),
            title: const Text('نسخ احتياطي'),
            subtitle: const Text('احفظ نسخة من قاعدة البيانات في مكان آمن أو على قرص خارجي.'),
            trailing: FilledButton.tonalIcon(
              onPressed: _busy ? null : () async {
                setState(() => _busy = true);
                try { await _backup(); } finally { if (mounted) setState(() => _busy = false); }
              },
              icon: const Icon(Icons.save_alt),
              label: const Text('نسخ'),
            ),
          )),
          const SizedBox(height: 16),
          const Text('تنبيه: كل مستخدم لهذا الكمبيوتر يستطيع حذف السجلات وتغيير البيانات. احتفظ بنسخة احتياطية دورية، ولا تترك الكمبيوتر مفتوحاً لأشخاص غير مخولين.',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.5)),
          const SizedBox(height: 70),
        ],
      ),
    );
  }
}
