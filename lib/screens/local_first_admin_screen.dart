import 'package:flutter/material.dart';

import '../services/local_auth_service.dart';
import '../utils/on_screen_keyboard.dart';

/// First-run local administrator creation. It never contacts a remote service.
class LocalFirstAdminScreen extends StatefulWidget {
  const LocalFirstAdminScreen({super.key, required this.onCreated});

  final ValueChanged<LocalUser> onCreated;

  @override
  State<LocalFirstAdminScreen> createState() => _LocalFirstAdminScreenState();
}

class _LocalFirstAdminScreenState extends State<LocalFirstAdminScreen> {
  final _formKey = GlobalKey<FormState>();
  final _displayNameFocus = FocusNode(debugLabel: 'first-admin-display-name');
  final _usernameFocus = FocusNode(debugLabel: 'first-admin-username');
  final _passwordFocus = FocusNode(debugLabel: 'first-admin-password');
  final _confirmPasswordFocus = FocusNode(debugLabel: 'first-admin-confirm-password');
  final _backupPasswordFocus = FocusNode(debugLabel: 'first-admin-backup-password');
  final _confirmBackupPasswordFocus = FocusNode(debugLabel: 'first-admin-confirm-backup-password');
  final _username = TextEditingController();
  final _displayName = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  final _backupPassword = TextEditingController();
  final _confirmBackupPassword = TextEditingController();
  final _auth = LocalAuthService();
  bool _busy = false;
  bool _hidePassword = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _displayNameFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _username.dispose();
    _displayName.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    _backupPassword.dispose();
    _confirmBackupPassword.dispose();
    _displayNameFocus.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    _confirmPasswordFocus.dispose();
    _backupPasswordFocus.dispose();
    _confirmBackupPasswordFocus.dispose();
    super.dispose();
  }

  Future<void> _openKeyboard() async {
    try {
      await openWindowsOnScreenKeyboard();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تعذر فتح لوحة المفاتيح على الشاشة: $error'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  Future<void> _create() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final user = await _auth.createFirstAdministrator(
        username: _username.text,
        displayName: _displayName.text,
        password: _password.text,
        backupPassword: _backupPassword.text,
      );
      if (mounted) widget.onCreated(user);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$error'), backgroundColor: Colors.red.shade700),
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
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Card(
                elevation: 3,
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.admin_panel_settings_outlined, size: 54),
                        const SizedBox(height: 16),
                        const Text(
                          'إنشاء المدير الأول',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'هذه الخطوة مطلوبة عند تشغيل البرنامج لأول مرة. الحساب وكلمة المرور سيُحفظان محلياً على هذا الجهاز فقط.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 24),
                        TextFormField(
                          controller: _displayName,
                          focusNode: _displayNameFocus,
                          autofocus: true,
                          onTap: _displayNameFocus.requestFocus,
                          textInputAction: TextInputAction.next,
                          onFieldSubmitted: (_) => _usernameFocus.requestFocus(),
                          decoration: const InputDecoration(
                            labelText: 'الاسم الكامل',
                            prefixIcon: Icon(Icons.person_outline),
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => (v?.trim().length ?? 0) < 2
                              ? 'أدخل الاسم الكامل.'
                              : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _username,
                          focusNode: _usernameFocus,
                          onTap: _usernameFocus.requestFocus,
                          textInputAction: TextInputAction.next,
                          onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(
                            labelText: 'اسم المستخدم (بالإنجليزية)',
                            prefixIcon: Icon(Icons.account_circle_outlined),
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => RegExp(r'^[a-zA-Z0-9_.-]{3,40}$')
                                  .hasMatch((v ?? '').trim())
                              ? null
                              : 'استخدم 3-40 حرفاً إنجليزياً أو رقماً.',
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _password,
                          focusNode: _passwordFocus,
                          onTap: _passwordFocus.requestFocus,
                          obscureText: _hidePassword,
                          textInputAction: TextInputAction.next,
                          onFieldSubmitted: (_) => _confirmPasswordFocus.requestFocus(),
                          decoration: InputDecoration(
                            labelText: 'كلمة المرور (10 محارف على الأقل)',
                            prefixIcon: const Icon(Icons.lock_outline),
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              onPressed: () => setState(() => _hidePassword = !_hidePassword),
                              icon: Icon(_hidePassword ? Icons.visibility : Icons.visibility_off),
                            ),
                          ),
                          validator: (v) => (v?.length ?? 0) < 10
                              ? 'كلمة المرور قصيرة جداً.'
                              : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _confirmPassword,
                          focusNode: _confirmPasswordFocus,
                          onTap: _confirmPasswordFocus.requestFocus,
                          obscureText: true,
                          textInputAction: TextInputAction.next,
                          onFieldSubmitted: (_) => _backupPasswordFocus.requestFocus(),
                          decoration: const InputDecoration(
                            labelText: 'تأكيد كلمة المرور',
                            prefixIcon: Icon(Icons.verified_user_outlined),
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => v != _password.text
                              ? 'كلمتا المرور غير متطابقتين.'
                              : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _backupPassword,
                          focusNode: _backupPasswordFocus,
                          obscureText: true,
                          textInputAction: TextInputAction.next,
                          onFieldSubmitted: (_) => _confirmBackupPasswordFocus.requestFocus(),
                          decoration: const InputDecoration(
                            labelText: 'كلمة المرور الاحتياطية (12 محرفاً على الأقل)',
                            prefixIcon: Icon(Icons.key_outlined),
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) {
                            if ((v?.length ?? 0) < 12) {
                              return 'كلمة المرور الاحتياطية يجب ألا تقل عن 12 محرفاً.';
                            }
                            if (v == _password.text) {
                              return 'يجب أن تختلف عن كلمة مرور الدخول.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _confirmBackupPassword,
                          focusNode: _confirmBackupPasswordFocus,
                          obscureText: true,
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => _create(),
                          decoration: const InputDecoration(
                            labelText: 'تأكيد كلمة المرور الاحتياطية',
                            prefixIcon: Icon(Icons.verified_user_outlined),
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => v != _backupPassword.text
                              ? 'تأكيد كلمة المرور الاحتياطية غير مطابق.'
                              : null,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'تُستخدم لاستعادة حساب المدير دون حذف البيانات. احفظها في مكان آمن ولا تجعلها مطابقة لكلمة مرور الدخول.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        const SizedBox(height: 18),
                        if (isWindowsOnScreenKeyboardSupported)
                          OutlinedButton.icon(
                            onPressed: _openKeyboard,
                            icon: const Icon(Icons.keyboard_alt_outlined),
                            label: const Text('فتح لوحة المفاتيح على الشاشة'),
                          ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 50,
                          child: FilledButton(
                            onPressed: _busy ? null : _create,
                            child: _busy
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Text('إنشاء المدير المحلي'),
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'لا يمكن إنشاء مدير أول ثانٍ بعد إنشاء الحساب الأول.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.black54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
