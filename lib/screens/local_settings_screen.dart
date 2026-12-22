import 'dart:convert';

import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../services/local_auth_service.dart';
import '../services/local_database.dart';

/// Administrator-owned organization profile stored in the encrypted local
/// app_settings table. It does not change authentication or network secrets.
class LocalSettingsScreen extends StatefulWidget {
  const LocalSettingsScreen({super.key, required this.user});

  final LocalUser user;

  @override
  State<LocalSettingsScreen> createState() => _LocalSettingsScreenState();
}

class _LocalSettingsScreenState extends State<LocalSettingsScreen> {
  static const _uuid = Uuid();
  static const _fields = <String, String>{
    'organization_name': 'اسم الجهة / المؤسسة',
    'organization_code': 'رمز الجهة',
    'organization_address': 'العنوان',
    'organization_phone': 'هاتف الجهة',
    'organization_email': 'البريد الإلكتروني الرسمي',
    'document_footer': 'تذييل المستندات والتقارير',
  };

  final _controllers = <String, TextEditingController>{
    for (final key in _fields.keys) key: TextEditingController(),
  };
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final controller in _controllers.values) {
      controller.addListener(_markDirty);
    }
    _load();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _markDirty() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final db = await LocalDatabase.instance.database;
      final rows = await db.query('app_settings');
      final values = <String, String>{
        for (final row in rows)
          row['key'].toString(): row['value']?.toString() ?? '',
      };
      for (final key in _fields.keys) {
        _controllers[key]!.text = values[key] ?? '';
      }
      if (mounted) setState(() => _dirty = false);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (widget.user.role != 'director' || _saving || _loading) return;
    setState(() { _saving = true; _error = null; });
    try {
      final db = await LocalDatabase.instance.database;
      final now = DateTime.now().toUtc().toIso8601String();
      final values = <String, String>{
        for (final key in _fields.keys) key: _controllers[key]!.text.trim(),
      };
      await db.transaction((txn) async {
        final users = await txn.query(
          'app_users',
          columns: ['id'],
          where: "id = ? AND username = ? COLLATE NOCASE AND role = 'director' AND is_active = 1",
          whereArgs: [widget.user.id, widget.user.username],
          limit: 1,
        );
        if (users.isEmpty) {
          throw StateError('يجب تسجيل الدخول بحساب مدير نشط لحفظ إعدادات الجهة.');
        }
        for (final entry in values.entries) {
          await txn.insert(
            'app_settings',
            {'key': entry.key, 'value': entry.value, 'updated_at': now},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await txn.insert('audit_logs', {
          'id': _uuid.v4(),
          'user_id': widget.user.id,
          'username': widget.user.username,
          'action': 'update_organization_settings',
          'entity_type': 'app_settings',
          'entity_id': 'organization_profile',
          'details_json': jsonEncode({'updated_keys': values.keys.toList()}),
          'created_at': now,
        });
      });
      if (!mounted) return;
      setState(() => _dirty = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ إعدادات الجهة محلياً وتسجيل العملية في سجل التدقيق.')),
      );
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(String key, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: _controllers[key],
      maxLines: key == 'organization_address' || key == 'document_footer' ? 2 : 1,
      keyboardType: key == 'organization_email'
          ? TextInputType.emailAddress
          : key == 'organization_phone'
              ? TextInputType.phone
              : TextInputType.text,
      decoration: InputDecoration(
        labelText: label, hintText: assetFlowFieldHint(label),
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final encrypted = LocalDatabase.instance.encryptionEnabled;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('إعدادات النظام والجهة',
                      style: Theme.of(context).textTheme.headlineSmall),
                ),
                IconButton(
                  tooltip: 'إعادة تحميل الإعدادات',
                  onPressed: _loading || _saving ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
                FilledButton.icon(
                  onPressed: !_dirty || _loading || _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(width: 16, height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save_outlined),
                  label: const Text('حفظ الإعدادات'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  spacing: 18,
                  runSpacing: 10,
                  children: [
                    _status(Icons.shield_outlined, 'قاعدة البيانات',
                        encrypted ? 'تشفير قاعدة البيانات مفعّل' : 'التشفير الأصلي غير مفعّل على هذا الهدف',
                        encrypted),
                    _status(Icons.person_outline, 'الصلاحية',
                        widget.user.role == 'director' ? 'مدير النظام' : 'قراءة فقط',
                        widget.user.role == 'director'),
                    _status(Icons.history, 'التدقيق',
                        'تسجيل تغييرات إعدادات الجهة', true),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('بيانات الجهة التي يمكن استخدامها في النماذج والتقارير',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(child: SelectableText('تعذر تحميل / حفظ الإعدادات: $_error'))
                      : ListView(
                          children: [
                            for (final entry in _fields.entries)
                              _field(entry.key, entry.value),
                            const Text(
                              'تُحفظ هذه البيانات في قاعدة Asset Flow المحلية المشفّرة، ولا تتضمن كلمات المرور أو مفاتيح الاتصال بالخادم. إعداد اتصال الخادم والنسخ الاحتياطي والاستعادة يبقيان ضمن أدوات الاتصال والنسخ الاحتياطي المخصصة.',
                              style: TextStyle(color: Colors.blueGrey),
                            ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _status(IconData icon, String title, String value, bool ok) => SizedBox(
    width: 260,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: ok ? Colors.green : Colors.orange),
        const SizedBox(width: 8),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(value, softWrap: true),
          ],
        )),
      ],
    ),
  );
}
