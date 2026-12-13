import 'package:flutter/material.dart';

import '../services/local_auth_service.dart';

/// Mandatory local password change after an administrator resets an account.
class LocalPasswordChangeScreen extends StatefulWidget {
  const LocalPasswordChangeScreen({
    super.key,
    required this.user,
    required this.onCompleted,
  });

  final LocalUser user;
  final ValueChanged<LocalUser> onCompleted;

  @override
  State<LocalPasswordChangeScreen> createState() => _LocalPasswordChangeScreenState();
}

class _LocalPasswordChangeScreenState extends State<LocalPasswordChangeScreen> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirmation = TextEditingController();
  final _auth = LocalAuthService();
  bool _busy = false;
  bool _hide = true;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _busy = true);
    try {
      await _auth.changePassword(
        userId: widget.user.id,
        currentPassword: _current.text,
        newPassword: _next.text,
      );
      if (!mounted) return;
      widget.onCompleted(LocalUser(
        id: widget.user.id,
        username: widget.user.username,
        displayName: widget.user.displayName,
        role: widget.user.role,
        isActive: widget.user.isActive,
        mustChangePassword: false,
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تغيير كلمة المرور: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(title: const Text('تغيير كلمة المرور مطلوب')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_reset_outlined, size: 48),
                      const SizedBox(height: 12),
                      const Text(
                        'تمت إعادة تعيين كلمة مرور حسابك من المدير. يجب تعيين كلمة مرور شخصية جديدة قبل متابعة استخدام النظام.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _current,
                        autofocus: true,
                        obscureText: true,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'كلمة المرور المؤقتة الحالية',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) => (v?.isEmpty ?? true) ? 'أدخل كلمة المرور الحالية.' : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _next,
                        obscureText: _hide,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: 'كلمة المرور الجديدة (10 محارف على الأقل)',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            onPressed: () => setState(() => _hide = !_hide),
                            icon: Icon(_hide ? Icons.visibility : Icons.visibility_off),
                          ),
                        ),
                        validator: (v) => (v?.length ?? 0) < 10
                            ? 'كلمة المرور الجديدة يجب ألا تقل عن 10 محارف.'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _confirmation,
                        obscureText: true,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          labelText: 'تأكيد كلمة المرور الجديدة',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) => v != _next.text
                            ? 'تأكيد كلمة المرور غير مطابق.'
                            : null,
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 48,
                        child: FilledButton(
                          onPressed: _busy ? null : _submit,
                          child: _busy
                              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Text('حفظ كلمة المرور والمتابعة'),
                        ),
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
