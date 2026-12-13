import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'screens/local_first_admin_screen.dart';
import 'screens/local_login_screen.dart';
import 'screens/local_workspace_screen.dart';
import 'screens/welcome_screen.dart';
import 'services/local_auth_service.dart';
import 'services/local_database.dart';
import 'services/local_attachment_service.dart';
import 'utils/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocalDatabase.instance.database;
  await LocalAttachmentService().migrateLegacyAttachments();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.light));
  runApp(const AssetFlowApp());
}
class AssetFlowApp extends StatelessWidget {
  const AssetFlowApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'نظام إدارة الأصول والعهدة',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.lightTheme,
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
    home: const WelcomeScreen(destination: LocalOnlyRoot()),
  );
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
  @override
  void initState() { super.initState(); _initialize(); }
  Future<void> _initialize() async {
    try { final exists = await _auth.hasAnyUser(); if (mounted) setState(() => _hasUsers = exists); }
    catch (e) { if (mounted) setState(() => _error = e.toString()); }
  }
  @override
  Widget build(BuildContext context) {
    if (_error != null) return Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('تعذر فتح قاعدة البيانات المحلية:\n$_error', textAlign: TextAlign.center))));
    if (_hasUsers == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_user != null) return LocalWorkspaceScreen(user: _user!, onLogout: () => setState(() => _user = null));
    if (!_hasUsers!) return LocalFirstAdminScreen(onCreated: (u) => setState(() { _user = u; _hasUsers = true; }));
    return LocalLoginScreen(onAuthenticated: (u) => setState(() => _user = u));
  }
}
