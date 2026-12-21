import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'screens/local_first_admin_screen.dart';
import 'screens/local_login_screen.dart';
import 'screens/local_password_change_screen.dart';
import 'screens/local_workspace_screen.dart';
import 'screens/welcome_screen.dart';
import 'services/local_auth_service.dart';
import 'services/local_database.dart';
import 'services/local_attachment_service.dart';
import 'services/local_database_key_store.dart';
import 'services/fresh_start_reset.dart';
import 'utils/app_theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  String? startupError;
  try {
    // The installer passes this flag only when the user explicitly chooses
    // to delete old local data. Normal launches and keep-data upgrades never
    // reset the database or encryption keys.
    if (Platform.isWindows &&
        args.contains('--reset-local-data')) {
      await FreshStartReset().run(
        supportDirectory: await getApplicationSupportDirectory(),
        keyStore: LocalDatabaseKeyStore(),
      );
    }
    await LocalDatabase.instance.database;
  } catch (error) {
    startupError = error.toString();
  }
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(AssetFlowApp(startupError: startupError));
}

class AssetFlowApp extends StatelessWidget {
  const AssetFlowApp({super.key, this.startupError});

  final String? startupError;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'نظام إدارة الأصول والعهدة',
    debugShowCheckedModeBanner: false,
    scrollBehavior: const AssetFlowScrollBehavior(),
    theme: AppTheme.lightTheme,
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: startupError == null
        ? const WelcomeScreen(destination: LocalOnlyRoot())
        : Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              appBar: AppBar(title: const Text('تعذر بدء نظام إدارة الأصول')),
              body: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.lock_outline, size: 48),
                        const SizedBox(height: 16),
                        const Text(
                          'توقّف التشغيل لحماية قاعدة البيانات والمرفقات. لم يحذف البرنامج بياناتك أو يعِد تهيئتها.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        SelectableText(startupError!),
                        const SizedBox(height: 12),
                        const Text(
                          'احتفظ بمجلد البيانات وملفات الاسترداد كما هي، ولا تحذفها يدوياً.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
  );
}
/// Desktop scroll behavior explicitly supports mouse-wheel and trackpad use,
/// including scrollable dialogs and nested lists throughout the application.
class AssetFlowScrollBehavior extends MaterialScrollBehavior {
  const AssetFlowScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}

class LocalOnlyRoot extends StatefulWidget {
  const LocalOnlyRoot({super.key});
  @override
  State<LocalOnlyRoot> createState() => _LocalOnlyRootState();
}
class _LocalOnlyRootState extends State<LocalOnlyRoot> {
  final _auth = LocalAuthService();
  LocalUser? _user;
  bool? _hasUsers;
  String? _error;
  bool _attachmentMigrationStarted = false;
  @override
  void initState() { super.initState(); _initialize(); }
  Future<void> _initialize() async {
    try { final exists = await _auth.hasAnyUser(); if (mounted) setState(() => _hasUsers = exists); }
    catch (e) { if (mounted) setState(() => _error = e.toString()); }
  }

  Future<void> _activateUser(LocalUser user) async {
    if (!mounted) return;
    setState(() { _user = user; _hasUsers = true; });
    if (_attachmentMigrationStarted) return;
    _attachmentMigrationStarted = true;
    try {
      await LocalAttachmentService().migrateLegacyAttachments();
    } catch (error) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 12),
            content: Text('تم تسجيل الدخول، لكن تعذر ترحيل بعض المرفقات. بياناتك محفوظة ويمكن متابعة العمل: $error'),
          ),
        );
      });
    }
  }
  @override
  Widget build(BuildContext context) {
    if (_error != null) return Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('تعذر فتح قاعدة البيانات المحلية:\n$_error', textAlign: TextAlign.center))));
    if (_hasUsers == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_user != null) {
      if (_user!.mustChangePassword) {
        return LocalPasswordChangeScreen(
          user: _user!,
          onCompleted: _activateUser,
        );
      }
      return LocalWorkspaceScreen(user: _user!, onLogout: () => setState(() => _user = null));
    }
    if (!_hasUsers!) return LocalFirstAdminScreen(onCreated: _activateUser);
    return LocalLoginScreen(onAuthenticated: _activateUser);
  }
}
