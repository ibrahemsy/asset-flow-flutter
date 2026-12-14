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
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
$keys = @(
 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$items = foreach ($key in $keys) {
 Get-ItemProperty -Path $key -ErrorAction SilentlyContinue |
 Where-Object { $_.DisplayName -and $_.DisplayName.Trim().Length -gt 0 } |
 ForEach-Object {
   [PSCustomObject]@{
     name = [string]$_.DisplayName
     publisher = [string]$_.Publisher
     version = [string]$_.DisplayVersion
     installDate = [string]$_.InstallDate
     installLocation = [string]$_.InstallLocation
   }
 }
}
$items | Sort-Object name -Unique | ConvertTo-Json -Depth 3 -Compress
""";
    final result = await Process.run(
      'powershell.exe',
      ['-NoLogo', '-NoProfile', '-NonInteractive', '-Command', script],
      runInShell: false,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw StateError('تعذرت قراءة قائمة البرامج المثبتة: ${result.stderr}');
    }
    final output = result.stdout.toString().trim();
    final decoded = output.isEmpty ? <dynamic>[] : jsonDecode(output);
    final actual = (decoded is List ? decoded : [decoded])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
    final rows = <String, Map<String, Object?>>{};
    for (final item in actual) {
      final name = _emptyToNull(item['name']);
      if (name == null) continue;
      final key = name.toLowerCase();
      rows[key] = {
        'name': name,
        'installed': true,
        'publisher': _emptyToNull(item['publisher']),
        'version': _emptyToNull(item['version']),
        'install_date': _emptyToNull(item['installDate']),
        'install_location': _emptyToNull(item['installLocation']),
        'purpose': _purpose(name, (item['publisher'] ?? '').toString()),
      };
    }
    // Keep a curated checklist alongside the complete registry inventory so
    // operators can see important expected applications that are not found.
    for (final program in knownPrograms) {
      final exists = rows.values.any((row) {
        final installedName = (row['name'] ?? '').toString().toLowerCase();
        final expected = program.toLowerCase();
        return installedName.contains(expected) ||
            (expected.contains(installedName) && installedName.length > 4);
      });
      if (!exists) {
        rows[program.toLowerCase()] = {
          'name': program,
          'installed': false,
          'publisher': null,
          'version': null,
          'install_date': null,
          'install_location': null,
          'purpose': _purpose(program, ''),
        };
      }
    }
    final resultRows = rows.values.toList()
      ..sort((a, b) => (a['name'] ?? '').toString().toLowerCase()
          .compareTo((b['name'] ?? '').toString().toLowerCase()));
    return resultRows;
  }

  String _purpose(String name, String publisher) {
    final value = '$name $publisher'.toLowerCase();
    if (RegExp(r'windows|microsoft update|runtime|redistributable|driver').hasMatch(value)) {
      return 'مكونات النظام والتعريفات — تشغيل Windows والأجهزة وتوفير بيئات التشغيل اللازمة.';
    }
    if (RegExp(r'antivirus|defender|security| eset|kaspersky|avast|malware').hasMatch(value)) {
      return 'الحماية وأمن المعلومات — مكافحة البرمجيات الضارة ومراقبة التهديدات وحماية الجهاز.';
    }
    if (RegExp(r'word|excel|powerpoint|outlook|access|onenote|office|libreoffice').hasMatch(value)) {
      return 'الإنتاجية والمكاتب — إعداد المستندات والجداول والعروض وقواعد البيانات والمراسلات.';
    }
    if (RegExp(r'visual studio|vscode|python|java|git|node.js|dotnet|android studio').hasMatch(value)) {
      return 'التطوير والبرمجة — كتابة الشيفرات وبناء التطبيقات وإدارة الإصدارات وبيئات التطوير.';
    }
    if (RegExp(r'sql|mysql|postgres|oracle|database').hasMatch(value)) {
      return 'قواعد البيانات — إنشاء قواعد البيانات وتخزينها وإدارتها والاستعلام عن بياناتها.';
    }
    if (RegExp(r'photoshop|illustrator|autocad|premiere|blender|design').hasMatch(value)) {
      return 'التصميم والوسائط — تحرير الصور والرسوم والفيديو والتصميم الهندسي أو ثلاثي الأبعاد.';
    }
    if (RegExp(r'chrome|firefox|edge|opera|browser').hasMatch(value)) {
      return 'متصفح إنترنت — الوصول إلى مواقع الويب وتطبيقات الويب.';
    }
    if (RegExp(r'zoom|teams|skype|meet|webex').hasMatch(value)) {
      return 'الاتصالات والاجتماعات — المكالمات الصوتية والمرئية والاجتماعات ومشاركة الشاشة.';
    }
    if (RegExp(r'7-zip|winrar|zip|archive').hasMatch(value)) {
      return 'ضغط وفك ضغط الملفات — إنشاء الأرشيفات واستخراج الملفات المضغوطة.';
    }
    if (RegExp(r'vlc|media player|audio|video').hasMatch(value)) {
      return 'تشغيل الوسائط — تشغيل ملفات الصوت والفيديو.';
    }
    if (RegExp(r'anydesk|teamviewer|remote desktop').hasMatch(value)) {
      return 'الدعم والتحكم عن بعد — الوصول إلى أجهزة أخرى عند توفر الصلاحيات.';
    }
    return 'برنامج مثبت أو معروف — لم يُحدد غرضه تلقائياً، ويحتاج إلى مراجعة مسؤول التقنية.';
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
      if (isPrimary) {
        await txn.update('software_documents', {'is_primary': 0},
          where: 'device_id = ? AND software_name = ?',
          whereArgs: [deviceId, softwareName]);
      }
      await txn.insert('software_documents', {
        'id': _uuid.v4(),
        'device_id': deviceId,
        'software_name': softwareName,
        'document_name': documentName,
        'description': description,
        'file_path': filePath,
        'is_primary': isPrimary ? 1 : 0,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<void> deleteDocument(String id) async {
    final db = await _database.database;
    await db.delete('software_documents', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, Object?>>> softwareFor(String deviceId) async {
    final db = await _database.database;
    return db.query('device_software', where: 'device_id = ?', whereArgs: [deviceId], orderBy: 'name COLLATE NOCASE');
  }


  Future<int> scanFolder({
    required String deviceId,
    required String rootPath,
    int maxFiles = 20000,
  }) async {
    final root = Directory(rootPath);
    if (!await root.exists()) throw ArgumentError('المجلد المحدد غير موجود.');
    if (maxFiles < 1 || maxFiles > 20000) {
      throw ArgumentError('الحد الأقصى للفهرسة هو 20,000 ملف في العملية الواحدة.');
    }
    final db = await _database.database;
    final indexedAt = DateTime.now().toUtc().toIso8601String();
    var count = 0;
    await db.transaction((txn) async {
      await txn.delete(
        'device_files',
        where: 'device_id = ? AND root_path = ?',
        whereArgs: [deviceId, rootPath],
      );
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (count >= maxFiles) break;
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isEmpty
            ? ''
            : entity.uri.pathSegments.last;
        if (name.isEmpty || name.startsWith('.')) continue;
        final parentParts = entity.parent.path
            .toLowerCase()
            .split(Platform.pathSeparator);
        if (parentParts.any((part) => const {
          'appdata', 'application data', 'cookies', 'cache', 'caches',
          'temporary internet files', 'system volume information',
          r'$recycle.bin', 'node_modules', '.git',
        }.contains(part))) {
          continue;
        }
        try {
          final stat = await entity.stat();
          await txn.insert('device_files', {
            'id': _uuid.v4(),
            'device_id': deviceId,
            'root_path': rootPath,
            'file_name': name,
            'extension': _extension(name),
            'full_path': entity.path,
            'size_bytes': stat.size,
            'modified_at': stat.modified.toUtc().toIso8601String(),
            'indexed_at': indexedAt,
          });
          count++;
        } on FileSystemException {
          // Skip inaccessible files; never elevate privileges.
        }
      }
    });
    return count;
  }

  Future<List<Map<String, Object?>>> filesFor(
    String deviceId, {
    String? query,
    int limit = 5000,
  }) async {
    final db = await _database.database;
    final term = query?.trim() ?? '';
    if (term.isEmpty) {
      return db.query(
        'device_files',
        where: 'device_id = ?',
        whereArgs: [deviceId],
        orderBy: 'file_name COLLATE NOCASE',
        limit: limit.clamp(1, 20000).toInt(),
      );
    }
    return db.query(
      'device_files',
      where: 'device_id = ? AND (file_name LIKE ? OR full_path LIKE ? OR extension LIKE ?)',
      whereArgs: [deviceId, '%$term%', '%$term%', '%$term%'],
      orderBy: 'file_name COLLATE NOCASE',
      limit: limit.clamp(1, 20000).toInt(),
    );
  }

  String? _extension(String name) {
    final index = name.lastIndexOf('.');
    if (index <= 0 || index == name.length - 1) return null;
    return name.substring(index + 1).toLowerCase();
  }

  String? _emptyToNull(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

}
