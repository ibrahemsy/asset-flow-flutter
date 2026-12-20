import 'app_entry_stub.dart'
    if (dart.library.io) 'app_entry_io.dart'
    if (dart.library.js_interop) 'app_entry_web.dart' as entry;

Future<void> main(List<String> args) => entry.runApp(args);
