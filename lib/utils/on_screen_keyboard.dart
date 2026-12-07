import 'on_screen_keyboard_stub.dart'
    if (dart.library.io) 'on_screen_keyboard_io.dart' as platform;

/// True only on Windows; false on web, Android, iOS, macOS and Linux.
bool get isWindowsOnScreenKeyboardSupported =>
    platform.isWindowsOnScreenKeyboardSupported;

/// Opens the native Windows on-screen keyboard.
Future<void> openWindowsOnScreenKeyboard() =>
    platform.openWindowsOnScreenKeyboard();
