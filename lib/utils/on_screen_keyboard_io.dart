import 'dart:io';

bool get isWindowsOnScreenKeyboardSupported => Platform.isWindows;

Future<void> openWindowsOnScreenKeyboard() async {
  if (!Platform.isWindows) {
    throw UnsupportedError('لوحة مفاتيح Windows غير متاحة على هذه المنصة.');
  }
  final windowsDirectory = Platform.environment['WINDIR'] ?? r'C:\Windows';
  final executable = '$windowsDirectory\\System32\\osk.exe';
  await Process.start(executable, const [], mode: ProcessStartMode.detached);
}
