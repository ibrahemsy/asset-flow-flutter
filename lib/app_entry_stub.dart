import 'package:flutter/material.dart';

Future<void> runApp(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(
    home: Scaffold(body: Center(child: Text('This platform is not supported by Asset Flow.'))),
  ));
}
