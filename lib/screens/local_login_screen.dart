import 'package:flutter/material.dart';

import '../services/local_auth_service.dart';
import '../utils/on_screen_keyboard.dart';

/// Local username/password login screen. No email, OAuth, or remote API.
class LocalLoginScreen extends StatefulWidget {
  const LocalLoginScreen({super.key, required this.onAuthenticated});

  final ValueChanged<LocalUser> onAuthenticated;

  @override
  State<LocalLoginScreen> createState() => _LocalLoginScreenState();
}

class _LocalLoginScreenState extends State<LocalLoginScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _usernameFocus = FocusNode(debugLabel: 'login-username');
  final _passwordFocus = FocusNode(debugLabel: 'login-password');
  final _auth = LocalAuthService();
  bool _busy = false;
  bool _hidePassword = true;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _openKeyboard() async {
    try {
      await openWindowsOnScreenKeyboard();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر فتح لوحة المفاتيح على الشاشة: $error')),
      );
    }
  }

  Future<void> _login() async {
    if (_busy) return;
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل اسم المستخدم وكلمة المرور.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final user = await _auth.signIn(_username.text, _password.text);
      if (user == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('اسم المستخدم أو كلمة المرور غير صحيحة، أو أن الحساب موقوف.')),
          );
        }
      } else if (mounted) {
        widget.onAuthenticated(user);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تسجيل الدخول محلياً: $error')),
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
              constraints: const BoxConstraints(maxWidth: 440),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.inventory_2_outlined, size: 52),
                      const SizedBox(height: 16),
                      const Text(
                        'نظام إدارة الأصول والعهدة',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      const Text('تسجيل دخول محلي — لا يتطلب اتصالاً بالإنترنت',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 24),
                      TextField(
                        controller: _username,
                        focusNode: _usernameFocus,
                        autofocus: true,
                        onTap: _usernameFocus.requestFocus,
                        onSubmitted: (_) => _passwordFocus.requestFocus(),
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'اسم المستخدم',
                          prefixIcon: Icon(Icons.person_outline),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _password,
                        focusNode: _passwordFocus,
                        onTap: _passwordFocus.requestFocus,
                        obscureText: _hidePassword,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _login(),
                        decoration: InputDecoration(
                          labelText: 'كلمة المرور',
                          prefixIcon: const Icon(Icons.lock_outline),
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            onPressed: () => setState(() => _hidePassword = !_hidePassword),
                            icon: Icon(_hidePassword ? Icons.visibility : Icons.visibility_off),
                          ),
                        ),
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
                          onPressed: _busy ? null : _login,
                          child: _busy
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Text('دخول'),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'تُدار الحسابات والصلاحيات من قاعدة البيانات المحلية على هذا الجهاز.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Colors.black54),
                      ),
                    ],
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
