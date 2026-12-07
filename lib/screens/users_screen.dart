import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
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

  Future<void> _restore() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'اختر نسخة Asset Flow الاحتياطية',
      type: FileType.custom,
      allowedExtensions: ['sqlite', 'db'],
      allowMultiple: false,
    );
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('استعادة نسخة احتياطية؟'),
        content: const Text('سيتم استبدال بيانات هذا الكمبيوتر بمحتويات النسخة المختارة. سيُحتفظ بنسخة من قاعدة البيانات الحالية قبل الاستعادة.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('استعادة')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await LocalDatabaseService().restoreFrom(File(path));
      if (!mounted) return;
      await context.read<AppProvider>().refreshData();
      if (mounted) _message('تم التحقق من النسخة الاحتياطية واستعادة البيانات بنجاح.');
    } catch (e) {
      if (mounted) _message('تعذرت استعادة النسخة: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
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
            subtitle: Text('يفتح البرنامج مباشرة دون حسابات أو كلمات مرور. كل من يستخدم التطبيق ضمن حساب Windows نفسه لديه الصلاحيات الكاملة. حسابات Windows المختلفة تحتفظ بمجلدات بيانات منفصلة.'),
          )),
          const Card(child: ListTile(
            leading: Icon(Icons.storage_rounded, color: AppTheme.primary, size: 34),
            title: Text('قاعدة بيانات محلية SQLite', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('تُحفظ البيانات في مجلد حساب Windows الحالي على هذا الكمبيوتر فقط. لا يعتمد الحفظ على Supabase أو Firebase أو الإنترنت.'),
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
          Card(child: ListTile(
            leading: const Icon(Icons.restore_rounded, color: AppTheme.primary),
            title: const Text('استعادة نسخة احتياطية'),
            subtitle: const Text('تحقق من سلامة ملف SQLite قبل الاستعادة، مع الاحتفاظ بنسخة من قاعدة البيانات الحالية.'),
            trailing: FilledButton.tonalIcon(
              onPressed: _busy ? null : _restore,
              icon: const Icon(Icons.settings_backup_restore),
              label: const Text('استعادة'),
            ),
          )),
          const SizedBox(height: 16),
          const Text('تنبيه: كل من يستخدم حساب Windows الحالي يستطيع حذف السجلات وتغيير البيانات. احتفظ بنسخة احتياطية دورية، ولا تترك الكمبيوتر مفتوحاً لأشخاص غير مخولين.',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.5)),
          const SizedBox(height: 70),
        ],
      ),
    );
  }
}
