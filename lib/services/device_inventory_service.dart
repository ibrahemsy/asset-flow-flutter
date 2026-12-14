import 'dart:convert';
import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

class DeviceInventoryService {
  DeviceInventoryService({LocalDatabase? database})
      : _database = database ?? LocalDatabase.instance;

  final LocalDatabase _database;
  static const _uuid = Uuid();

  static const List<String> knownPrograms = [
    'Microsoft Word',
    'Microsoft Excel',
    'Microsoft PowerPoint',
    'Microsoft Outlook',
    'Microsoft Access',
    'Microsoft OneNote',
    'Microsoft Project',
    'Microsoft Visio',
    'Adobe Acrobat',
    'Adobe Photoshop',
    'AutoCAD',
    'Google Chrome',
    'Mozilla Firefox',
    'Microsoft Edge',
    '7-Zip',
    'WinRAR',
    'VLC media player',
    'Visual Studio Code',
    'Visual Studio',
    'Python',
    'Java',
    'Git',
    'AnyDesk',
    'TeamViewer',
    'ESET',
    'Kaspersky',
    'Windows Defender',
  ];

  Future<List<Map<String, Object?>>> installedSoftware() async {
    if (!Platform.isWindows) {
      throw UnsupportedError('قراءة البرامج المثبتة متاحة في Windows فقط.');
    }
    const script = r"""
$keys = @(
 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$items = foreach ($key in $keys) {
 Get-ItemProperty -Path $key -ErrorAction SilentlyContinue |
 Where-Object { $_.DisplayName } |
 ForEach-Object { [PSCustomObject]@{name=[string]$_.DisplayName; publisher=[string]$_.Publisher; version=[string]$_.DisplayVersion; installLocation=[string]$_.InstallLocation} }
}
$items | ConvertTo-Json -Compress
""";
    final result = await Process.run('powershell.exe',
      ['-NoLogo','-NoProfile','-NonInteractive','-Command',script],
      runInShell:false, stdoutEncoding:utf8, stderrEncoding:utf8);
    if (result.exitCode != 0) throw StateError('تعذرت قراءة قائمة البرامج المثبتة.');
    final output=result.stdout.toString().trim();
    if(output.isEmpty)return [];
    final decoded=jsonDecode(output);
    final installed=(decoded is List?decoded:[decoded]).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
    return knownPrograms.map((program) {
      final match=installed.where((item)=>
        matchesInstalledProgram(program, (item['name'] ?? '').toString())
      ).firstOrNull;
      return <String,Object?>{
        'name':program,
        'installed':match!=null,
        'publisher':match==null?null:_emptyToNull(match['publisher']),
        'version':match==null?null:_emptyToNull(match['version']),
        'install_location':match==null?null:_emptyToNull(match['installLocation']),
        'purpose':_purpose(program,''),
      };
    }).toList();
  }

  /// Match the complete catalog name inside a Windows display name.
  /// Do not match a shorter publisher/vendor name (for example "Microsoft")
  /// against every Microsoft product in the catalog.
  static bool matchesInstalledProgram(String program, String installedName) {
    final catalogName = program.trim().toLowerCase().replaceAll(RegExp(r'\\s+'), ' ');
    final displayName = installedName.trim().toLowerCase().replaceAll(RegExp(r'\\s+'), ' ');
    if (catalogName.isEmpty || displayName.isEmpty) return false;
    if (catalogName == 'visual studio' && RegExp(r'\\bcode\\b').hasMatch(displayName)) {
      return false;
    }
    return displayName.contains(catalogName);
  }

  String _purpose(String name, String publisher) {
    final value = '$name $publisher'.toLowerCase();
    if (RegExp(r'windows|microsoft update|runtime|redistributable|driver').hasMatch(value)) return 'مكوّن نظام أو تعريفات';
    if (RegExp(r'antivirus|defender|security| eset|kaspersky|avast|malware').hasMatch(value)) return 'حماية وأمن معلومات';
    if (RegExp(r'office|word|excel|powerpoint|libreoffice|adobe acrobat').hasMatch(value)) return 'إنتاجية ومكتبية';
    if (RegExp(r'visual studio|vscode|python|java|git|node.js|dotnet|android studio').hasMatch(value)) return 'تطوير وبرمجة';
    if (RegExp(r'sql|mysql|postgres|oracle|database').hasMatch(value)) return 'قواعد بيانات';
    if (RegExp(r'photoshop|illustrator|autocad|premiere|blender|design').hasMatch(value)) return 'تصميم ووسائط';
    if (RegExp(r'chrome|firefox|edge|opera|browser').hasMatch(value)) return 'متصفح إنترنت';
    if (RegExp(r'zoom|teams|skype|meet|webex').hasMatch(value)) return 'اتصالات واجتماعات';
    return 'غير مصنّف — يحتاج مراجعة';
  }

  Future<int> saveSoftware({
    required String deviceId,
    required List<Map<String, Object?>> items,
  }) async {
    final db = await _database.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      await txn.delete('device_software', where: 'device_id = ?', whereArgs: [deviceId]);
      for (final item in items) {
        await txn.insert('device_software', {
          'id': _uuid.v4(),
          'device_id': deviceId,
          ...item,
          'installed': item['installed'] == true ? 1 : 0,
          'collected_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      return items.length;
    });
  }

  Future<List<Map<String, Object?>>> documentsFor(String deviceId, String softwareName) async {
    final db = await _database.database;
    return db.query('software_documents',
      where: 'device_id = ? AND software_name = ?',
      whereArgs: [deviceId, softwareName],
      orderBy: 'is_primary DESC, document_name COLLATE NOCASE');
  }

  Future<void> saveDocument({
    required String deviceId,
    required String softwareName,
    required String documentName,
    required String filePath,
    String? description,
    required bool isPrimary,
  }) async {
    final db = await _database.database;
    await db.transaction((txn) async {
      final normalizedPath = _normalizeDocumentPath(filePath);
      final duplicate = await txn.query(
        'software_documents',
        columns: ['id', 'file_path'],
        where: 'device_id = ? AND software_name = ?',
        whereArgs: [deviceId, softwareName],
      );
      final alreadyRegistered = duplicate.any(
        (row) => _normalizeDocumentPath(row['file_path']?.toString() ?? '') == normalizedPath,
      );
      if (alreadyRegistered) {
        throw StateError('هذا الملف مسجل مسبقاً ضمن وثائق هذا البرنامج على الجهاز نفسه.');
      }
      final existing = await txn.query(
        'software_documents',
        columns: ['id', 'is_primary'],
        where: 'device_id = ? AND software_name = ?',
        whereArgs: [deviceId, softwareName],
        limit: 1,
      );
      // The first document is always the primary copy, even if the checkbox
      // was cleared in the form. Later documents can be marked as alternatives.
      final makePrimary = isPrimary || existing.isEmpty;
      if (makePrimary) {
        await txn.update(
          'software_documents',
          {'is_primary': 0},
          where: 'device_id = ? AND software_name = ?',
          whereArgs: [deviceId, softwareName],
        );
      }
      await txn.insert('software_documents', {
        'id': _uuid.v4(),
        'device_id': deviceId,
        'software_name': softwareName,
        'document_name': documentName,
        'description': description,
        'file_path': filePath,
        'is_primary': makePrimary ? 1 : 0,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<void> deleteDocument(String id) async {
    final db = await _database.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'software_documents',
        columns: ['device_id', 'software_name', 'is_primary'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final row = rows.first;
      await txn.delete('software_documents', where: 'id = ?', whereArgs: [id]);
      if (row['is_primary'] == 1) {
        final remaining = await txn.query(
          'software_documents',
          columns: ['id'],
          where: 'device_id = ? AND software_name = ?',
          whereArgs: [row['device_id'], row['software_name']],
          orderBy: 'created_at ASC, document_name COLLATE NOCASE ASC',
          limit: 1,
        );
        if (remaining.isNotEmpty) {
          await txn.update(
            'software_documents',
            {'is_primary': 1},
            where: 'id = ?',
            whereArgs: [remaining.first['id']],
          );
        }
      }
    });
  }

  Future<List<Map<String, Object?>>> softwareFor(String deviceId) async {
    final db = await _database.database;
    return db.query('device_software', where: 'device_id = ?', whereArgs: [deviceId], orderBy: 'name COLLATE NOCASE');
  }

  String _normalizeDocumentPath(String path) {
    final withWindowsSeparators = path.trim().replaceAll('/', '\\');
    // Collapse repeated separators while preserving a UNC network prefix.
    final isUnc = withWindowsSeparators.startsWith('\\\\');
    final collapsed = withWindowsSeparators.replaceAll(RegExp(r'\\+'), '\\');
    final normalized = isUnc ? '\\\\${collapsed.substring(1)}' : collapsed;
    return normalized.toLowerCase();
  }

  String? _emptyToNull(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

}
