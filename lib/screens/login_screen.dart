import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../utils/app_theme.dart';
import '../utils/on_screen_keyboard.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _isLoading = false;
  bool _obscure = true;

  Future<void> _openOnScreenKeyboard() async {
    try {
      await openWindowsOnScreenKeyboard();
    } catch (_) {
      _message('تعذر فتح لوحة المفاتيح على الشاشة. افتحها من إعدادات إمكانية الوصول في Windows.');
    }
  }

  Future<void> _submit(bool setup) async {
    if (_isLoading) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || !email.contains('@')) {
      _message('أدخل بريداً إلكترونياً صحيحاً');
      return;
    }
    if (password.isEmpty) {
      _message('أدخل كلمة المرور');
      return;
    }
    if (setup && password.length < 10) {
      _message('كلمة المرور يجب ألا تقل عن 10 أحرف');
      return;
    }
    if (setup && password != _confirmController.text) {
      _message('تأكيد كلمة المرور غير مطابق');
      return;
    }
    setState(() => _isLoading = true);
    try {
      final app = context.read<AppProvider>();
      if (setup) {
        await app.createInitialAdmin(
          email: email,
          password: password,
          displayName: _nameController.text.trim(),
        );
      } else {
        await app.loginWithEmail(email, password);
      }
    } catch (e) {
      if (mounted) _message(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value), backgroundColor: AppTheme.danger),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final setup = app.needsInitialAdmin;
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1E3A8A), Color(0xFF1E40AF), Color(0xFF3B82F6)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 88, height: 88,
                      decoration: BoxDecoration(color: Colors.white.withOpacity(.15), borderRadius: BorderRadius.circular(22)),
                      child: const Icon(Icons.account_balance, size: 50, color: Colors.white),
                    ),
                    const SizedBox(height: 20),
                    const Text('نظام إدارة الأصول والعهدة', textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold, color: Colors.white)),
                    const SizedBox(height: 8),
                    Text('دائرة الاتصالات\nوزارة الطوارئ وإدارة الكوارث',
                      textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withOpacity(.85), height: 1.5)),
                    const SizedBox(height: 26),
                    Card(
                      elevation: 12,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      child: Padding(
                        padding: const EdgeInsets.all(26),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(setup ? 'إنشاء المدير الأول' : 'تسجيل الدخول',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold, color: AppTheme.textPrimary)),
                            const SizedBox(height: 8),
                            Text(
                              setup
                                ? 'هذه أول مرة تشغّل فيها البرنامج. أنشئ حساب المدير المحلي.'
                                : 'أدخل بيانات حسابك المحلي للمتابعة.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 16),
                            OutlinedButton.icon(
                              onPressed: _openOnScreenKeyboard,
                              icon: const Icon(Icons.keyboard_alt_outlined),
                              label: const Text('فتح لوحة المفاتيح على الشاشة'),
                            ),
                            const SizedBox(height: 18),
                            if (setup) ...[
                              TextField(controller: _nameController, textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(labelText: 'اسم المدير', prefixIcon: Icon(Icons.person_outline))),
                              const SizedBox(height: 14),
                            ],
                            TextField(
                              controller: _emailController,
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(labelText: 'البريد الإلكتروني', prefixIcon: Icon(Icons.email_outlined)),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _passwordController,
                              obscureText: _obscure,
                              textInputAction: setup ? TextInputAction.next : TextInputAction.done,
                              onSubmitted: (_) => setup ? null : _submit(false),
                              decoration: InputDecoration(
                                labelText: 'كلمة المرور',
                                prefixIcon: const Icon(Icons.lock_outline),
                                suffixIcon: IconButton(
                                  onPressed: () => setState(() => _obscure = !_obscure),
                                  icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                                ),
                              ),
                            ),
                            if (setup) ...[
                              const SizedBox(height: 14),
                              TextField(
                                controller: _confirmController,
                                obscureText: true,
                                onSubmitted: (_) => _submit(true),
                                decoration: const InputDecoration(labelText: 'تأكيد كلمة المرور', prefixIcon: Icon(Icons.lock_reset)),
                              ),
                              const SizedBox(height: 10),
                              const Text('استخدم كلمة مرور قوية لا تقل عن 10 أحرف. ستُحفظ بيانات الدخول على هذا الكمبيوتر فقط.',
                                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                            ],
                            const SizedBox(height: 22),
                            SizedBox(
                              height: 52,
                              child: ElevatedButton.icon(
                                onPressed: _isLoading ? null : () => _submit(setup),
                                icon: _isLoading
                                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : Icon(setup ? Icons.admin_panel_settings : Icons.login_rounded),
                                label: Text(_isLoading ? 'جارٍ التنفيذ...' : setup ? 'إنشاء حساب المدير' : 'تسجيل الدخول'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primary,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text('وضع محلي • SQLite • لا يحتاج إلى اتصال بالإنترنت',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(.75))),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
