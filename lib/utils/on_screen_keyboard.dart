import 'dart:io';

/// Opens the Windows on-screen keyboard so the app remains usable with a mouse
/// when a physical keyboard is unavailable.
Future<void> openWindowsOnScreenKeyboard() async {
  if (!Platform.isWindows) {
    throw UnsupportedError('The Windows on-screen keyboard is only available on Windows.');
  }

  final windowsDirectory = Platform.environment['WINDIR'] ?? r'C:\Windows';
  final executable = '$windowsDirectory\\System32\\osk.exe';
  await Process.start(
    executable,
    const [],
    mode: ProcessStartMode.detached,
  );
}
