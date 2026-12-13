import 'package:flutter/material.dart';
import '../services/local_auth_service.dart';

class LocalUserAdministrationScreen extends StatefulWidget {
  const LocalUserAdministrationScreen({super.key, required this.administrator});
  final LocalUser administrator;
  @override
  State<LocalUserAdministrationScreen> createState() => _LocalUserAdministrationScreenState();
}

class _LocalUserAdministrationScreenState extends State<LocalUserAdministrationScreen> {
  final _auth = LocalAuthService();
  List<LocalUser> _users = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final users = await _auth.listUsers();
      if (mounted) setState(() => _users = users);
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
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('إضافة مستخدم محلي'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
              TextField(controller: username, decoration: const InputDecoration(labelText: 'اسم المستخدم')),
              TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور (10 محارف على الأقل)')),
              TextField(controller: confirmation, obscureText: true, decoration: const InputDecoration(labelText: 'تأكيد كلمة المرور')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: role,
                decoration: const InputDecoration(labelText: 'الصلاحية'),
                items: const [
                  DropdownMenuItem(value: 'director', child: Text('مدير النظام')),
                  DropdownMenuItem(value: 'technician', child: Text('فني')),
                  DropdownMenuItem(value: 'viewer', child: Text('مشاهدة فقط')),
                ],
                onChanged: (value) => setDialogState(() => role = value ?? 'technician'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('إنشاء')),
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
      _message('تم إنشاء المستخدم محلياً.');
      await _reload();
    } catch (error) {
      _message('تعذر إنشاء المستخدم: ' + error.toString());
    } finally {
      username.dispose(); name.dispose(); password.dispose(); confirmation.dispose();
    }
  }

  Future<void> _resetPassword(LocalUser user) async {
    final password = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('إعادة تعيين كلمة مرور ' + user.username),
        content: TextField(
          controller: password,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'كلمة المرور الجديدة (10 محارف على الأقل)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تعيين')),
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
        _message('تم تغيير كلمة المرور.');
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
          title: const Text('إدارة المستخدمين المحليين'),
          actions: [
            IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
            IconButton(onPressed: _createUser, icon: const Icon(Icons.person_add_alt_1)),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _users.isEmpty
                ? const Center(child: Text('لا يوجد مستخدمون.'))
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _users.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final user = _users[index];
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
                    },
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
).hasMatch(username.text.trim())) {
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
      _message('تم إنشاء المستخدم محلياً.');
      await _reload();
    } catch (error) {
      _message('تعذر إنشاء المستخدم: ' + error.toString());
    } finally {
      username.dispose(); name.dispose(); password.dispose(); confirmation.dispose();
    }
  }

  Future<void> _resetPassword(LocalUser user) async {
    final password = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('إعادة تعيين كلمة مرور ' + user.username),
        content: TextField(
          controller: password,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'كلمة المرور الجديدة (10 محارف على الأقل)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('تعيين')),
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
        _message('تم تغيير كلمة المرور.');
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
          title: const Text('إدارة المستخدمين المحليين'),
          actions: [
            IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
            IconButton(onPressed: _createUser, icon: const Icon(Icons.person_add_alt_1)),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _users.isEmpty
                ? const Center(child: Text('لا يوجد مستخدمون.'))
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _users.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final user = _users[index];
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
                    },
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
