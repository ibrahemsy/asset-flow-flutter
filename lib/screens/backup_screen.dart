import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_provider.dart';
import '../services/local_database_service.dart';
import '../utils/app_theme.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _busy = false;
  String? _status;

  Future<void> _backup() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: 'حفظ نسخة احتياطية من قاعدة البيانات',
        fileName: 'Asset-Flow-backup-${DateTime.now().toIso8601String().substring(0, 10)}.sqlite',
        type: FileType.custom,
        allowedExtensions: ['sqlite', 'db'],
      );
      if (path == null || path.trim().isEmpty) {
        if (mounted) setState(() => _status = 'تم إلغاء إنشاء النسخة الاحتياطية.');
        return;
      }
      await LocalDatabaseService().backupTo(File(path));
      if (mounted) {
        setState(() => _status = 'تم إنشاء نسخة احتياطية سليمة بنجاح:\n$path');
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إنشاء النسخة الاحتياطية والتحقق من سلامتها.')),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'تعذر إنشاء النسخة الاحتياطية: $error');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل النسخ الاحتياطي: $error'), backgroundColor: AppTheme.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final appProvider = context.read<AppProvider>();
    final selected = await FilePicker.pickFiles(
      dialogTitle: 'اختيار نسخة Asset Flow الاحتياطية',
      type: FileType.custom,
      allowedExtensions: ['sqlite', 'db'],
      allowMultiple: false,
      withData: false,
    );
    if (!mounted || selected == null || selected.files.isEmpty) return;
    final path = selected.files.single.path;
    if (path == null || path.isEmpty) {
      if (mounted) setState(() => _status = 'تعذر الوصول إلى مسار الملف المحدد.');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تأكيد استعادة قاعدة البيانات'),
        content: Text(
          'سيتم استبدال البيانات الحالية بمحتويات النسخة:\n${selected.files.single.name}\n\n'
          'سيحتفظ البرنامج بنسخة من قاعدة البيانات الحالية قبل الاستبدال، '
          'ويتحقق من سلامة الملف قبل اعتماده. لا تغلق البرنامج أثناء العملية.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('استعادة واستبدال البيانات'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await LocalDatabaseService().restoreFrom(File(path));
      if (!mounted) return;
      await appProvider.refreshData();
      if (!mounted) return;
      setState(() => _status = 'تمت استعادة قاعدة البيانات والتحقق من سلامتها بنجاح.');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اكتملت استعادة قاعدة البيانات.')),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'فشلت الاستعادة، وتمت محاولة إعادة قاعدة البيانات السابقة: $error');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت الاستعادة: $error'), backgroundColor: AppTheme.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppTheme.background,
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          children: [
            const Row(
              children: [
                Icon(Icons.backup_rounded, color: AppTheme.primary, size: 24),
                SizedBox(width: 8),
                Text('النسخ الاحتياطي والاستعادة',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'احفظ نسخة مستقلة من قاعدة SQLite لنقل بياناتك إلى كمبيوتر آخر أو لاستعادتها عند الحاجة.',
              style: TextStyle(color: AppTheme.textSecondary, height: 1.5),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.save_alt_rounded, color: AppTheme.success),
                        SizedBox(width: 8),
                        Text('إنشاء نسخة احتياطية',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'ينشئ البرنامج ملف SQLite مستقلاً، ويفحص سلامته قبل اعتباره نسخة صالحة. '
                      'يمكن حفظه على قرص USB أو قرص خارجي.',
                      style: TextStyle(height: 1.45),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _busy ? null : _backup,
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('إنشاء نسخة احتياطية'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.settings_backup_restore_rounded, color: AppTheme.warning),
                        SizedBox(width: 8),
                        Text('استعادة نسخة احتياطية',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'اختر ملف SQLite سابقاً. يفحص البرنامج الملف أولاً، ويحتفظ بقاعدة البيانات الحالية '
                      'في ملف جانبي قبل الاستبدال. الاستعادة تستبدل البيانات الحالية بالكامل.',
                      style: TextStyle(height: 1.45),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _restore,
                      icon: const Icon(Icons.restore_rounded),
                      label: const Text('اختيار ملف واستعادة البيانات'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FutureBuilder<String>(
              future: LocalDatabaseService().databasePath,
              builder: (context, snapshot) => Card(
                child: ListTile(
                  leading: const Icon(Icons.folder_open_rounded),
                  title: const Text('مكان قاعدة البيانات الحالية'),
                  subtitle: SelectableText(
                    snapshot.data ?? 'جارٍ تحديد المسار...',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ),
            if (_busy) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              const Text('جارٍ تنفيذ العملية، يرجى عدم إغلاق البرنامج.',
                  textAlign: TextAlign.center),
            ],
            if (_status != null) ...[
              const SizedBox(height: 16),
              Card(
                color: AppTheme.surface,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(_status!, style: const TextStyle(height: 1.45)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
