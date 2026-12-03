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

  Future<void> _createUser() async {
    final name = TextEditingController();
    final email = TextEditingController();
    final password = TextEditingController();
    var role = 'technician';
    try {
      final data = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('إضافة مستخدم محلي'),
            content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
              const SizedBox(height: 10),
              TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'البريد الإلكتروني')),
              const SizedBox(height: 10),
              TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور (10 أحرف على الأقل)')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: role,
                decoration: const InputDecoration(labelText: 'الصلاحية'),
                items: const [
                  DropdownMenuItem(value: 'technician', child: Text('فني')),
                  DropdownMenuItem(value: 'admin', child: Text('مدير نظام')),
                ],
                onChanged: (value) => setDialogState(() => role = value ?? 'technician'),
              ),
            ])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(dialogContext, {
                'name': name.text.trim(), 'email': email.text.trim(),
                'password': password.text, 'role': role,
              }), child: const Text('إنشاء المستخدم')),
            ],
          ),
        ),
      );
      if (data == null || !mounted) return;
      setState(() => _busy = true);
      await context.read<AppProvider>().createLocalUser(
        email: data['email']!, password: data['password']!,
        displayName: data['name']!, role: data['role']!,
      );
      if (mounted) _message('تم إنشاء المستخدم المحلي');
    } catch (e) {
      if (mounted) _message('تعذر إنشاء المستخدم: $e', error: true);
    } finally {
      name.dispose(); email.dispose(); password.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteUser(String id, String email) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف المستخدم'),
        content: Text('هل تريد حذف حساب $email؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await context.read<AppProvider>().deleteLocalUser(id);
      if (mounted) _message('تم حذف المستخدم');
    } catch (e) {
      if (mounted) _message('تعذر حذف المستخدم: $e', error: true);
    }
  }

  Future<void> _backup() async {
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ نسخة احتياطية من قاعدة البيانات',
        fileName: 'asset-flow-backup.sqlite',
        type: FileType.custom,
        allowedExtensions: ['sqlite', 'db'],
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
    final app = context.watch<AppProvider>();
    if (!app.isSystemAdmin) return const Center(child: Text('هذه الصفحة متاحة لمدير النظام فقط'));
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(child: ListTile(
            leading: const Icon(Icons.storage_rounded, color: AppTheme.primary, size: 34),
            title: const Text('قاعدة بيانات محلية SQLite', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: const Text('تُحفظ البيانات على هذا الكمبيوتر فقط. لا يعتمد البرنامج على Supabase أو الإنترنت.'),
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
            trailing: FilledButton.tonalIcon(onPressed: _busy ? null : _backup, icon: const Icon(Icons.save_alt), label: const Text('نسخ')),
          )),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Text('المستخدمون المحليون (\${app.localUsers.length})', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
            FilledButton.icon(onPressed: _busy ? null : _createUser, icon: const Icon(Icons.person_add_alt_1), label: const Text('إضافة مستخدم')),
          ]),
          const SizedBox(height: 8),
          ...app.localUsers.map((user) => Card(child: ListTile(
            leading: CircleAvatar(child: Icon(user.role == 'admin' ? Icons.admin_panel_settings : Icons.person)),
            title: Text(user.displayName),
            subtitle: Text(user.email + (user.role == 'admin' ? ' • مدير النظام' : ' • فني')),
            trailing: user.id == app.currentUser?.id
              ? const Chip(label: Text('الحساب الحالي'))
              : IconButton(tooltip: 'حذف المستخدم', onPressed: _busy ? null : () => _deleteUser(user.id, user.email),
                  icon: const Icon(Icons.delete_outline, color: AppTheme.danger)),
          ))),
          const SizedBox(height: 16),
          const Text('ملاحظة: قاعدة البيانات محلية على هذا الكمبيوتر. لا تتزامن تلقائياً مع أجهزة أخرى؛ انقل نسخة احتياطية بشكل آمن عند تغيير الكمبيوتر.',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.5)),
          const SizedBox(height: 70),
        ],
      ),
    );
  }
}
