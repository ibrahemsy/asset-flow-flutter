import 'package:flutter/material.dart' as flutter;

Future<void> runApp(List<String> args) async {
  flutter.WidgetsFlutterBinding.ensureInitialized();
  flutter.runApp(const flutter.MaterialApp(
    home: flutter.Scaffold(body: flutter.Center(child: flutter.Text('This platform is not supported by Asset Flow.'))),
  ));
}
