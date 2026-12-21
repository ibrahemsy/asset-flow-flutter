import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import '../services/local_auth_service.dart';
import '../services/asset_flow_api_client.dart';

class LocalUserAdministrationScreen extends StatefulWidget {
  const LocalUserAdministrationScreen({super.key, required this.administrator, this.centralApi});
  final LocalUser administrator;
  final AssetFlowApiClient? centralApi;
  @override
  State<LocalUserAdministrationScreen> createState() => _LocalUserAdministrationScreenState();
}

class _LocalUserAdministrationScreenState extends State<LocalUserAdministrationScreen> {
  final _auth = LocalAuthService();
  List<LocalUser> _users = [];
  List<Map<String, dynamic>> _centralUsers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Map<String, dynamic>? _centralUserFor(String username) {
    for (final row in _centralUsers) {
      if (row['username']?.toString().toLowerCase() == username.toLowerCase()) return row;
    }
    return null;
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final users = await _auth.listUsers(actingAdministratorId: widget.administrator.id);
      var centralUsers = <Map<String, dynamic>>[];
      if (widget.centralApi != null) {
        try {
          centralUsers = await widget.centralApi!.users();
        } catch (error) {
          if (mounted) _message('تعذر تحديث قائمة الحسابات المركزية: $error');
        }
      }
      if (mounted) setState(() { _users = users; _centralUsers = centralUsers; });
    } catch (error) {
      _message('تعذر تحميل المستخدمين: ' + error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createUser() async {
    final username = TextEditingController();
    final name = TextEditingController();
    final password = TextEditingController();
    final confirmation = TextEditingController();
    var role = 'technician';
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('إضافة مستخدم محلي'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextFormField(
                    controller: name,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(labelText: 'الاسم الكامل'), hintText: assetFlowFieldHint('الاسم الكامل')),
                    validator: (value) => (value?.trim().length ?? 0) < 2
                        ? 'أدخل الاسم الكامل (محرفان على الأقل).'
                        : null,
                  ),
                  TextFormField(
                    controller: username,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(labelText: 'اسم المستخدم'), hintText: assetFlowFieldHint('اسم المستخدم')),
                    validator: (value) {
                      final v = value?.trim() ?? '';
                      if (v.length < 3 || v.length > 40 ||
                          RegExp(r'[^a-zA-Z0-9_.-]').hasMatch(v)) {
                        return '3–40 محرفاً: أحرف إنجليزية وأرقام و . _ - فقط.';
                      }
                      return null;
                    },
                  ),
                  TextFormField(
                    controller: password,
                    obscureText: true,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(labelText: 'كلمة المرور (10 محارف على الأقل)'), hintText: assetFlowFieldHint('كلمة المرور (10 محارف على الأقل)')),
                    validator: (value) => (value?.length ?? 0) < 10
                        ? 'كلمة المرور يجب ألا تقل عن 10 محارف.'
                        : null,
                  ),
                  TextFormField(
                    controller: confirmation,
                    obscureText: true,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) {
                      if (formKey.currentState?.validate() ?? false) {
                        Navigator.pop(context, true);
                      }
                    },
                    decoration: InputDecoration(labelText: 'تأكيد كلمة المرور'), hintText: assetFlowFieldHint('تأكيد كلمة المرور')),
                    validator: (value) => value != password.text
                        ? 'تأكيد كلمة المرور غير مطابق.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: role,
                    decoration: InputDecoration(labelText: 'الصلاحية'), hintText: assetFlowFieldHint('الصلاحية')),
                    items: const [
                      DropdownMenuItem(value: 'director', child: Text('مدير النظام')),
                      DropdownMenuItem(value: 'technician', child: Text('فني')),
                      DropdownMenuItem(value: 'viewer', child: Text('مشاهدة فقط')),
                    ],
                    onChanged: (value) => setDialogState(() => role = value ?? 'technician'),
                  ),
                ]),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () { if (formKey.currentState?.validate() ?? false) Navigator.pop(context, true); }, child: const Text('إنشاء')),
          ],
        ),
      ),
    );
    if (accepted != true) {
      username.dispose(); name.dispose(); password.dispose(); confirmation.dispose();
      return;
    }
    if (name.text.trim().length < 2) {
      _message('أدخل الاسم الكامل للمستخدم.');
      username.dispose(); name.dispose(); password.dispose(); confirmation.dispose();
      return;
    }
    final normalizedUsername = username.text.trim();
    if (normalizedUsername.length < 3 || normalizedUsername.length > 40 ||
        RegExp(r'[^a-zA-Z0-9_.-]').hasMatch(normalizedUsername)) {
      _message('اسم المستخدم يجب أن يتكون من 3 إلى 40 حرفاً إنجليزياً أو رقماً أو . _ -');
      username.dispose(); name.dispose(); password.dispose(); confirmation.dispose();
      return;
    }
    if (password.text.length < 10) {
      _message('كلمة المرور يجب ألا تقل عن 10 محارف.');
      username.dispose(); name.dispose(); password.dispose(); confirmation.dispose();
      return;
    }
    if (password.text != confirmation.text) {
      _message('تأكيد كلمة المرور غير مطابق.');
      username.dispose(); name.dispose(); password.dispose(); confirmation.dispose();
      return;
    }
    try {
      await _auth.createUser(
        username: username.text,
        displayName: name.text,
        password: password.text,
        role: role,
        actingAdministratorId: widget.administrator.id,
      );
      var message = 'تم إنشاء المستخدم في قاعدة الجهاز.';
      if (widget.centralApi != null) {
        try {
          await widget.centralApi!.createUser(
            username: normalizedUsername,
            displayName: name.text.trim(),
            password: password.text,
            role: role,
          );
          message = 'تم إنشاء المستخدم محلياً وعلى الخادم المركزي.';
        } catch (error) {
          message = 'تم إنشاء المستخدم محلياً، لكن إنشاءه مركزياً لم يكتمل: $error';
        }
      }
      _message(message);
      await _reload();
    } catch (error) {
      _message('تعذر إنشاء المستخدم: ' + error.toString());
    } finally {
      username.dispose(); name.dispose(); password.dispose(); confirmation.dispose();
    }
  }

  Future<void> _resetPassword(LocalUser user) async {
    final password = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('إعادة تعيين كلمة مرور ' + user.username),
        content: SizedBox(
          width: 420,
          child: Form(
            key: formKey,
            child: TextFormField(
              controller: password,
              obscureText: true,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.pop(dialogContext, true);
                }
              },
              decoration: InputDecoration(
                labelText: 'كلمة المرور الجديدة (10 محارف على الأقل)', hintText: assetFlowFieldHint('كلمة المرور الجديدة (10 محارف على الأقل)'),
              ),
              validator: (value) => (value?.length ?? 0) < 10
                  ? 'كلمة المرور يجب ألا تقل عن 10 محارف.'
                  : null,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('تعيين'),
          ),
        ],
      ),
    );
    if (accepted == true) {
      try {
        await _auth.resetUserPassword(
          actingAdministratorId: widget.administrator.id,
          targetUserId: user.id,
          newPassword: password.text,
        );
        var message = 'تم تغيير كلمة المرور المحلية.';
        if (widget.centralApi != null) {
          final remote = _centralUserFor(user.username);
          if (remote != null) {
            try {
              await widget.centralApi!.resetUserPassword(remote['id'].toString(), password.text);
              message = 'تم تغيير كلمة المرور محلياً ومركزياً.';
            } catch (error) {
              message = 'تغيرت كلمة المرور المحلية، وتعذر تحديث المركزية: $error';
            }
          } else {
            message = 'تغيرت كلمة المرور المحلية، لكن حساباً مطابقاً لم يوجد على الخادم.';
          }
        }
        _message(message);
        await _reload();
      } catch (error) {
        _message('تعذر تغيير كلمة المرور: ' + error.toString());
      }
    }
    password.dispose();
  }

  Future<void> _setRole(LocalUser user, String role) async {
    try {
      await _auth.setUserRole(
        actingAdministratorId: widget.administrator.id,
        targetUserId: user.id,
        role: role,
      );
      var message = 'تم تحديث الصلاحية المحلية.';
      if (widget.centralApi != null) {
        final remote = _centralUserFor(user.username);
        if (remote != null) {
          try {
            await widget.centralApi!.setUserRole(remote['id'].toString(), role);
            message = 'تم تحديث الصلاحية محلياً ومركزياً.';
          } catch (error) {
            message = 'تم تحديث الصلاحية المحلية، وتعذر تحديث المركزية: $error';
          }
        } else {
          message = 'تم تحديث الصلاحية المحلية، لكن الحساب غير موجود مركزياً.';
        }
      }
      _message(message);
      await _reload();
    } catch (error) {
      _message(error.toString());
    }
  }

  Future<void> _setActive(LocalUser user, bool active) async {
    try {
      await _auth.setUserActive(
        actingAdministratorId: widget.administrator.id,
        targetUserId: user.id,
        active: active,
      );
      var message = active ? 'تم تفعيل الحساب المحلي.' : 'تم إيقاف الحساب المحلي.';
      if (widget.centralApi != null) {
        final remote = _centralUserFor(user.username);
        if (remote != null) {
          try {
            await widget.centralApi!.setUserActive(remote['id'].toString(), active);
            message = active ? 'تم تفعيل الحساب محلياً ومركزياً.' : 'تم إيقاف الحساب محلياً ومركزياً.';
          } catch (error) {
            message = 'تم تحديث الحالة المحلية، وتعذر تحديث المركزية: $error';
          }
        } else {
          message = 'تم تحديث الحالة المحلية، لكن الحساب غير موجود مركزياً.';
        }
      }
      _message(message);
      await _reload();
    } catch (error) {
      _message(error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('إدارة المستخدمين'),
          actions: [
            IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
            IconButton(onPressed: _createUser, icon: const Icon(Icons.person_add_alt_1)),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _users.isEmpty && _centralUsers.isEmpty
                ? const Center(child: Text('لا يوجد مستخدمون.'))
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (widget.centralApi != null)
                        Card(
                          child: ExpansionTile(
                            initiallyExpanded: _centralUsers.isNotEmpty,
                            title: Text('الحسابات على الخادم المركزي (${_centralUsers.length})'),
                            subtitle: const Text('تُدار كلمات المرور والصلاحيات المركزية من هذه الشاشة عند اتصال الخادم.'),
                            children: _centralUsers.map((remote) => ListTile(
                              leading: const Icon(Icons.cloud_outlined),
                              title: Text((remote['displayName'] ?? remote['username'] ?? '').toString()),
                              subtitle: Text('@${remote['username'] ?? ''} • ${remote['role'] ?? ''}'),
                              trailing: Chip(label: Text(remote['isActive'] == true ? 'نشط' : 'موقوف')),
                            )).toList(),
                          ),
                        ),
                      if (_users.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: Text('لا يوجد مستخدمون محليون.')),
                        ),
                      ..._users.map((user) {
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(children: [
                            Row(children: [
                              CircleAvatar(child: Text(user.displayName.isEmpty ? '?' : user.displayName[0])),
                              const SizedBox(width: 12),
                              Expanded(child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(user.displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
                                  Text('@' + user.username, style: Theme.of(context).textTheme.bodySmall),
                                ],
                              )),
                              Chip(label: Text(user.isActive ? 'نشط' : 'موقوف')),
                              if (user.mustChangePassword) const Padding(padding: EdgeInsets.only(right: 6), child: Chip(label: Text('يتطلب تغيير كلمة المرور'))),
                            ]),
                            const SizedBox(height: 8),
                            Row(children: [
                              const Text('الصلاحية'),
                              const SizedBox(width: 12),
                              Expanded(
                                child: DropdownButton<String>(
                                  isExpanded: true,
                                  value: user.role,
                                  items: const [
                                    DropdownMenuItem(value: 'director', child: Text('مدير النظام')),
                                    DropdownMenuItem(value: 'technician', child: Text('فني')),
                                    DropdownMenuItem(value: 'viewer', child: Text('مشاهدة فقط')),
                                  ],
                                  onChanged: user.id == widget.administrator.id || !user.isActive
                                      ? null
                                      : (value) { if (value != null) _setRole(user, value); },
                                ),
                              ),
                              IconButton(
                                tooltip: 'إعادة تعيين كلمة المرور',
                                onPressed: () => _resetPassword(user),
                                icon: const Icon(Icons.key),
                              ),
                              Switch(
                                value: user.isActive,
                                onChanged: user.id == widget.administrator.id
                                    ? null
                                    : (value) => _setActive(user, value),
                              ),
                            ]),
                          ]),
                        ),
                      );
                    }),
                    ],
                  ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _createUser,
          icon: const Icon(Icons.person_add),
          label: const Text('مستخدم جديد'),
        ),
      ),
    );
  }
}
