import 'dart:convert';
import 'package:flutter/material.dart';
import '../utils/field_hints.dart';
import '../utils/field_catalog_options.dart';
import '../services/local_field_catalog_service.dart';
import '../widgets/catalog_autocomplete_field.dart';
import 'package:flutter/foundation.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../services/local_auth_service.dart';
import '../services/asset_flow_api_client.dart';
import '../services/asset_flow_sync_service.dart';
import '../services/local_repository.dart';
import '../services/local_inventory_service.dart';
import '../services/local_approval_service.dart';
import '../services/local_backup_service.dart';
import '../services/local_attachment_service.dart';
import '../services/local_network_service.dart';
import '../services/local_asset_component_service.dart';
import '../utils/local_device_scan.dart';
import 'local_network_ports_screen.dart';
import 'local_custody_screen.dart';
import 'local_user_administration_screen.dart';
import 'help_screen.dart';
import 'local_reports_screen.dart';
import 'local_maintenance_screen.dart';
import 'local_network_map_screen.dart';
import 'local_network_infrastructure_screen.dart';
import 'local_asset_components_screen.dart';
import 'local_inventory_screen.dart';
import 'local_settings_screen.dart';

/// Return only devices whose stable foreign key points to this employee.
/// Display names are deliberately not used as an identity fallback because
/// legacy records can contain duplicate employee names.
List<Map<String, Object?>> employeeAssignedDevicesForId(
  Iterable<Map<String, Object?>> devices,
  String employeeId,
) {
  final id = employeeId.trim();
  if (id.isEmpty) return <Map<String, Object?>>[];
  return devices
      .where((device) => device['assigned_employee_id']?.toString() == id)
      .toList();
}

/// Match custody movements using employee foreign keys stored in data_json.
/// Historical name-only events remain unlinked rather than being attributed
/// to the wrong person when two employees share a name.
List<Map<String, Object?>> employeeCustodyMovementsForId(
  Iterable<Map<String, Object?>> movements,
  String employeeId,
) {
  final id = employeeId.trim();
  if (id.isEmpty) return <Map<String, Object?>>[];
  return movements.where((movement) {
    try {
      final decoded = jsonDecode(movement['data_json']?.toString() ?? '{}');
      if (decoded is! Map) return false;
      final details = Map<String, dynamic>.from(decoded);
      return <String>[
        'employee_id',
        'from_employee_id',
        'to_employee_id',
      ].any((key) => details[key]?.toString() == id);
    } catch (_) {
      return false;
    }
  }).toList();
}

List<({String title, IconData icon})> localWorkspaceTabsForRole(String role) {
  final isDirector = role == 'director';
  final canWrite = isDirector || role == 'technician';
  return <({String title, IconData icon})>[
    (title:'الرئيسية',icon:Icons.dashboard_outlined),
    (title:'الأصول والأجهزة',icon:Icons.devices_outlined),
    (title:'العهد',icon:Icons.assignment_ind_outlined),
    (title:'الحركات',icon:Icons.swap_horiz),
    (title:'الصيانة',icon:Icons.build_outlined),
    (title:'دليل الهواتف',icon:Icons.contact_phone_outlined),
    (title:'الشبكات',icon:Icons.settings_input_antenna),
    (title:'السويتشات',icon:Icons.settings_ethernet),
    (title:'منافذ السويتشات',icon:Icons.cable_outlined),
    (title:'إدارة العهدة',icon:Icons.assignment_turned_in_outlined),
    (title:'التقارير',icon:Icons.assessment_outlined),
    (title:'خريطة الشبكة',icon:Icons.account_tree_outlined),
    (title:'نقاط الشبكة والكابلات',icon:Icons.cable_outlined),
    if(isDirector)(title:'سجل التدقيق',icon:Icons.history),
    if(isDirector)(title:'طلبات الموافقة',icon:Icons.approval_outlined),
    if(isDirector)(title:'إدارة المستخدمين',icon:Icons.manage_accounts_outlined),
    if(canWrite)(title:'المكونات الداخلية للأصول',icon:Icons.memory_outlined),
    if(canWrite)(title:'المستودعات والمخزون',icon:Icons.warehouse_outlined),
    if(isDirector)(title:'إعدادات النظام',icon:Icons.settings_outlined),
    (title:'دليل الموظفين',icon:Icons.badge_outlined),
    (title:'المساعدة',icon:Icons.help_outline),
  ];
}

const Set<String> _assetCommonMetadataKeys = {
  'asset_type','manufacturer','model','operational_status','purchase_date','warranty_end','notes',
};
const Map<String, Set<String>> _assetTypeMetadataKeys = {
  'حاسوب': {'processor','cpu_manufacturer','cpu_model','cpu_cores','ram','ram_type','ram_modules','storage','storage_type','storage_capacity','storage_location','gpu_manufacturer','gpu_model','gpu_memory','operating_system','camera','camera_model','camera_serial','ip_address','mac_address'},
  'خادم': {'processor','cpu_manufacturer','cpu_model','cpu_cores','ram','ram_type','ram_modules','storage','storage_type','storage_capacity','storage_location','gpu_manufacturer','gpu_model','gpu_memory','operating_system','ip_address','mac_address'},
  'طابعة': {'printer_type','printer_color','printer_functions','printer_connection','printer_ip','printer_paper_width','printer_ink_system','printer_page_counter','printer_cartridge_models','printer_capability','scanner_capability','ip_address','mac_address'},
  'بلوتر / راسم مخططات': {'printer_type','printer_color','printer_functions','printer_connection','printer_ip','printer_paper_width','printer_ink_system','printer_page_counter','printer_cartridge_models','printer_capability','ip_address','mac_address'},
  'ماسح ضوئي': {'printer_connection','scanner_capability','ip_address','mac_address'},
  'سويتش': {'switch_number','switch_managed','switch_ports','switch_port_speed','switch_poe','switch_vlan','ip_address','mac_address'},
  'راوتر': {'router_wan','router_lan_ports','router_wireless','router_firmware','ip_address','mac_address'},
  'شاشة': {'monitor_manufacturer','monitor_model','monitor_serial','monitor_size','monitor_resolution','monitor_panel','monitor_inputs'},
  'جهاز عرض': {'projector_technology','projector_brightness','projector_resolution','projector_lamp_hours','projector_inputs','projector_wireless'},
  'UPS': {'ups_capacity','ups_type','ups_battery_count','ups_runtime','ups_output_voltage'},
  'كاميرا مراقبة': {'camera','camera_model','camera_serial','camera_resolution','camera_type','camera_storage','ip_address','mac_address'},
  'جدار ناري Firewall': {'ip_address','mac_address','firmware_version','firewall_throughput','firewall_vpn_users','firewall_interfaces'},
  'Hub': {'switch_number','switch_managed','switch_ports','switch_port_speed','switch_poe','ip_address','mac_address'},
  'خزانة اتصالات Rack': {'rack_units','rack_width','rack_depth','rack_type'},
  'لوحة توزيع Patch Panel': {'patch_panel_ports','patch_panel_type','patch_panel_category'},
  'هاتف': {'phone_type','phone_imei','phone_os','phone_storage','ip_address','mac_address'},
  'جهاز علمي / قياس': {'measurement_type','measurement_range','measurement_accuracy','calibration_date','calibration_due','measurement_unit'},
  'معدات ورشة': {'equipment_power','equipment_voltage','equipment_capacity','equipment_safety_check','equipment_condition'},
};
Set<String> visibleAssetMetadataKeysForType(String type) => {
  ..._assetCommonMetadataKeys,
  ...assetFieldsForType(type),
  if (type == 'جهاز آخر') 'asset_type_other',
};
const Set<String> _assetNumericMetadataKeys = {
  'cpu_cores','ram_modules','switch_ports','router_lan_ports','rack_units','rack_width','rack_depth','patch_panel_ports','firewall_vpn_users','firewall_interfaces',
  'printer_page_counter','projector_lamp_hours','ups_battery_count',
};
bool isNumericAssetMetadataField(String key) => _assetNumericMetadataKeys.contains(key);
String? _nullIfEmpty(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String manufacturerFieldForAssetModel(String key) {
  switch(key) {
    case 'cpu_model':
    case 'processor':
      return 'cpu_manufacturer';
    case 'gpu_model':
      return 'gpu_manufacturer';
    case 'monitor_model':
      return 'monitor_manufacturer';
    case 'keyboard_model':
      return 'keyboard_manufacturer';
    case 'mouse_model':
      return 'mouse_manufacturer';
    default:
      return 'manufacturer';
  }
}

Set<String> assetFieldsForType(String type) {
  const computerTypes={'حاسوب مكتبي','حاسوب محمول','Workstation','Mini PC'};
  const displayTypes={'شاشة حاسوب','شاشة عرض تفاعلية'};
  const printerTypes={'طابعة متعددة الوظائف','فاكس'};
  const networkTypes={'مودم','نقطة وصول لاسلكية'};
  const phoneTypes={'هاتف مكتبي'};
  const surveillanceTypes={'DVR','NVR'};
  if(computerTypes.contains(type)) return _assetTypeMetadataKeys['حاسوب']!;
  if(displayTypes.contains(type)) return _assetTypeMetadataKeys['شاشة']!;
  if(printerTypes.contains(type)) return _assetTypeMetadataKeys['طابعة']!;
  if(networkTypes.contains(type)) return _assetTypeMetadataKeys['راوتر']!;
  if(phoneTypes.contains(type)) return _assetTypeMetadataKeys['هاتف']!;
  if(surveillanceTypes.contains(type) || type == 'كاميرا ويب') return _assetTypeMetadataKeys['كاميرا مراقبة']!;
  if(type == 'Hub') return _assetTypeMetadataKeys['سويتش']!;
  if(type == 'جدار ناري Firewall') return _assetTypeMetadataKeys['جدار ناري Firewall']!;
  if(type == 'خزانة اتصالات Rack') return _assetTypeMetadataKeys['خزانة اتصالات Rack']!;
  if(type == 'لوحة توزيع Patch Panel') return _assetTypeMetadataKeys['لوحة توزيع Patch Panel']!;
  if({'وحدة تخزين خارجية HDD','وحدة تخزين خارجية SSD','USB Flash','NAS'}.contains(type)) {
    return <String>{'external_drive_type','external_drive_capacity','ip_address','mac_address'};
  }
  if({'فأرة'}.contains(type)) return <String>{'mouse_manufacturer','mouse_model','mouse_serial'};
  if({'لوحة مفاتيح'}.contains(type)) return <String>{'keyboard_manufacturer','keyboard_model','keyboard_serial'};
  if({'كاميرا ويب','كاميرا مراقبة'}.contains(type)) return _assetTypeMetadataKeys['كاميرا مراقبة']!;
  if({'سماعات','ميكروفون','قارئ بطاقات','USB Hub','شاحن','محول طاقة','بطارية لابتوب','بطارية CMOS','قاعدة تبريد','Docking Station','حقيبة لابتوب','وحدة توزيع كهرباء (PDU)'}.contains(type)) {
    return <String>{'manufacturer','model','operational_status','notes'};
  }
  return _assetTypeMetadataKeys[type] ?? const <String>{};
}
Map<String, dynamic> metadataCompatibleWithAssetType(Map<String, dynamic> source, String selectedType) {
  final allowed = <String>{..._assetCommonMetadataKeys,...assetFieldsForType(selectedType)};
  if (selectedType == 'جهاز آخر') allowed.add('asset_type_other');
  final result = Map<String, dynamic>.from(source);
  result['asset_type'] = selectedType;
  if (selectedType != 'جهاز آخر') result.remove('asset_type_other');
  final allTypeKeys = _assetTypeMetadataKeys.values.expand((keys) => keys).toSet();
  result.removeWhere((key, value) => allTypeKeys.contains(key) && !allowed.contains(key));
  return result;
}

class LocalWorkspaceScreen extends StatefulWidget {
  const LocalWorkspaceScreen({super.key, required this.user, required this.onLogout});
  final LocalUser user;
  final VoidCallback onLogout;
  @override
  State<LocalWorkspaceScreen> createState() => _LocalWorkspaceScreenState();
}
class _LocalWorkspaceScreenState extends State<LocalWorkspaceScreen> {
  final _repo = LocalRepository();
  final _inventory = LocalInventoryService();
  final _auth = LocalAuthService();
  final _approvals = LocalApprovalService();
  final _backup = LocalBackupService();
  final _attachments = LocalAttachmentService();
  final _network = LocalNetworkService();
  final _departments = LocalDepartmentService();
  final _uuid = const Uuid();
  final _deviceSearchController = TextEditingController();
  final _deviceSearchFocus = FocusNode(debugLabel: 'USB barcode search');
  final _employeeSearchController = TextEditingController();
  final _phoneSearchController = TextEditingController();
  final _centralStorage = const FlutterSecureStorage();
  AssetFlowApiClient? _centralApi;
  bool _centralSyncing = false;
  String? _centralSyncProgress;
  int _tab = 0;
  bool _loading = true;
  String? _error;
  List<Map<String,Object?>> _devices = [], _cards = [], _moves = [], _tickets = [], _phones = [], _networks = [], _switches = [], _requests = [], _auditLogs = [], _employees = [];
  bool get _admin => widget.user.isAdministrator;
  bool get _canWrite => widget.user.role == 'director' || widget.user.role == 'technician';

  @override
  void initState() { super.initState(); _reload(); _restoreCentralConnection(); }
  @override
  void dispose() {
    _deviceSearchController.dispose();
    _deviceSearchFocus.dispose();
    _employeeSearchController.dispose();
    _phoneSearchController.dispose();
    _centralApi?.close();
    super.dispose();
  }
  Future<bool> _syncCentralResources(Set<String> resources) async {
    final api = _centralApi;
    if (api == null) return true;
    try {
      final result = await AssetFlowSyncService().synchronize(api, onlyResources: resources);
      if (result.hasFailures) {
        _msg('تم الحفظ على الجهاز، لكن بعض البيانات لم تصل إلى الخادم: ${result.failures.take(3).join(' | ')}');
        return false;
      }
      return true;
    } catch (error) {
      _msg('تم الحفظ على الجهاز، وتعذرت المزامنة المركزية: $error');
      return false;
    }
  }

  Set<String> _centralResourcesForTable(String table) => switch (table) {
    'employees' => {'departments', 'employees'},
    'devices' => {'devices'},
    'phone_directory' => {'phone-directory'},
    'telecom_networks' => {'telecom-networks'},
    'network_switches' => {'network-switches'},
    'custody_cards' => {'custody-cards'},
    'maintenance_tickets' => {'maintenance-tickets'},
    _ => {},
  };

  String _attachmentMimeType(String fileName) {
    final extension = fileName.toLowerCase().split('.').last;
    return switch (extension) {
      'pdf' => 'application/pdf',
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'txt' => 'text/plain',
      'csv' => 'text/csv',
      'doc' => 'application/msword',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xls' => 'application/vnd.ms-excel',
      'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      _ => 'application/octet-stream',
    };
  }

  Future<void> _uploadDeviceAttachments(
    List<LocalAttachment> attachments,
    String deviceId,
  ) async {
    final api = _centralApi;
    if (api == null || attachments.isEmpty) return;
    final failures = <String>[];
    var uploaded = 0;
    for (final attachment in attachments) {
      try {
        final bytes = await _attachments.readBytes(
          attachment,
          actorId: widget.user.id,
          actorUsername: widget.user.username,
        );
        await api.uploadAttachment(
          id: attachment.id,
          entityType: 'device',
          entityId: deviceId,
          fileName: attachment.originalName,
          mimeType: _attachmentMimeType(attachment.originalName),
          bytes: bytes,
        );
        uploaded++;
      } catch (error) {
        failures.add('${attachment.originalName}: $error');
      }
    }
    if (failures.isNotEmpty) {
      _msg('حُفظت المرفقات محلياً؛ رُفع $uploaded منها، وتعذر رفع ${failures.length}: ${failures.take(2).join('، ')}');
    } else {
      _msg('تم حفظ ${attachments.length} مرفق ورفعه إلى الخادم المركزي.');
    }
  }

  Future<List<LocalAttachment>> _loadDeviceAttachments(String deviceId) async {
    final local = await _attachments.list(
      entityType: 'device',
      entityId: deviceId,
      actorId: widget.user.id,
      actorUsername: widget.user.username,
    );
    final api = _centralApi;
    if (api == null) return local;
    final known = local.map((item) => item.id).toSet();
    try {
      final remote = await api.listAttachments(entityType: 'device', entityId: deviceId);
      for (final row in remote) {
        final id = row['id']?.toString() ?? '';
        if (id.isEmpty || known.contains(id)) continue;
        final sha = row['sha256']?.toString() ?? '';
        if (sha.isEmpty) continue;
        final bytes = await api.downloadAttachmentBytes(id);
        await _attachments.importBytes(
          id: id,
          entityType: 'device',
          entityId: deviceId,
          originalName: row['original_name']?.toString() ?? 'attachment',
          mimeType: row['mime_type']?.toString() ?? 'application/octet-stream',
          bytes: bytes,
          expectedSha256: sha,
          actorId: widget.user.id,
          actorUsername: widget.user.username,
        );
        known.add(id);
      }
    } catch (error) {
      _msg('تعذر جلب بعض المرفقات المركزية؛ بقيت الملفات المحلية متاحة: $error');
    }
    return _attachments.list(
      entityType: 'device',
      entityId: deviceId,
      actorId: widget.user.id,
      actorUsername: widget.user.username,
    );
  }

  Future<void> _reload() async {
    setState(() { _loading = true; _error = null; });
    try {
      final privilegedRequests = _admin
          ? (_centralApi != null
              ? _centralApi!.approvals(limit: 500).then(
                  (rows) => rows.map((row) => Map<String, Object?>.from(row)).toList(),
                )
              : _repo.all(
                  'pending_requests',
                  actorId: widget.user.id,
                  actorUsername: widget.user.username,
                ))
          : Future.value(<Map<String, Object?>>[]);
      final privilegedAudit = _admin
          ? _repo.auditLogs(
              actorId: widget.user.id,
              actorUsername: widget.user.username,
            )
          : Future.value(<Map<String, Object?>>[]);
      final values = await Future.wait([
        _repo.all('devices', actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('custody_cards', actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('movements', actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('maintenance_tickets', actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('phone_directory', actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('telecom_networks', actorId: widget.user.id, actorUsername: widget.user.username),
        _repo.all('network_switches', actorId: widget.user.id, actorUsername: widget.user.username),
        privilegedRequests,
        privilegedAudit,
        _repo.all('employees', actorId: widget.user.id, actorUsername: widget.user.username),
      ]);
      if (mounted) setState(() { _devices=values[0]; _cards=values[1]; _moves=values[2]; _tickets=values[3]; _phones=values[4]; _networks=values[5]; _switches=values[6]; _requests=values[7]; _auditLogs=values[8]; _employees=values[9]; });
    } catch(e) { if(mounted) setState(()=>_error=e.toString()); }
    finally { if(mounted) setState(()=>_loading=false); }
  }
  Future<String> _submitApprovalRequest({
    required String table,
    required String action,
    required String entityId,
    Map<String, Object?> values = const {},
    required String details,
  }) async {
    final central = _centralApi;
    if (central == null) {
      return _approvals.submit(
        actorId: widget.user.id,
        actorUsername: widget.user.username,
        table: table,
        action: action,
        entityId: entityId,
        values: values,
        details: details,
      );
    }

    final result = await central.createApproval(
      requestType: action,
      entityType: table,
      entityId: entityId,
      data: {
        'action': action,
        'table': table,
        'values': values,
        'details': details,
      },
    );
    final requestId = result['id']?.toString() ?? '';
    if (requestId.isEmpty) {
      throw const AssetFlowApiException('The central server did not return an approval request ID.');
    }
    return requestId;
  }

  void _msg(String s) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s))); }
  Future<void> _restoreCentralConnection() async {
    try {
      final savedUrl = await _centralStorage.read(key: 'asset_flow.central_api_url');
      final configuredUrl = AssetFlowApiClient.configuredBaseUrl.trim();
      final url = savedUrl != null && savedUrl.trim().isNotEmpty
          ? savedUrl.trim()
          : configuredUrl;
      final boundUsername = await _centralStorage.read(key: 'asset_flow.central_api_username');
      if (url.isEmpty || boundUsername != widget.user.username) return;
      final client = AssetFlowApiClient(baseUrl: url);
      if ((savedUrl == null || savedUrl.trim().isEmpty) && configuredUrl.isNotEmpty) {
        await _centralStorage.write(key: 'asset_flow.central_api_url', value: configuredUrl);
      }
      if (!await client.isAuthenticated) {
        await client.close();
        return;
      }
      final remoteUser = await client.currentUser();
      if (remoteUser['username'] != widget.user.username ||
          remoteUser['role'] != widget.user.role) {
        await client.signOut();
        await client.close();
        return;
      }
      if (!mounted) {
        await client.close();
        return;
      }
      await _centralApi?.close();
      setState(() => _centralApi = client);
      await _syncWithCentralServer();
    } catch (_) {
      // Keep the local workspace usable while the central server is offline.
    }
  }

  Future<void> _connectToCentralServer() async {
    final savedUrl = await _centralStorage.read(key: 'asset_flow.central_api_url') ?? '';
    final initialUrl = savedUrl.trim().isNotEmpty
        ? savedUrl.trim()
        : AssetFlowApiClient.configuredBaseUrl.trim();
    final url = TextEditingController(text: initialUrl);
    final username = TextEditingController(text: widget.user.username);
    final displayName = TextEditingController(text: widget.user.displayName);
    final password = TextEditingController();
    final formKey = GlobalKey<FormState>();
    var bootstrap = false;
    try {
      final credentials = await showDialog<({String url, String username, String displayName, String password, bool bootstrap})>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, refresh) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('ربط التطبيق بالخادم المركزي'),
              content: SizedBox(
                width: 480,
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('أدخل عنوان خدمة .NET التي تستخدم قاعدة SQLite المركزية. بعد نجاح الدخول ستتم مزامنة السجلات المشتركة مع قاعدة الجهاز.'),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: url,
                          textDirection: TextDirection.ltr,
                          keyboardType: TextInputType.url,
                          decoration: InputDecoration(labelText: 'عنوان الخادم', hintText: 'https://server.example.com'),
                          validator: (value) {
                            final uri = Uri.tryParse(value?.trim() ?? '');
                            return uri == null || !uri.hasAuthority || !['http', 'https'].contains(uri.scheme)
                                ? 'أدخل عنوان HTTP أو HTTPS صحيحاً'
                                : null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: username,
                          textDirection: TextDirection.ltr,
                          decoration: InputDecoration(labelText: 'اسم مستخدم الخادم', hintText: assetFlowFieldHint('اسم مستخدم الخادم')),
                          validator: (value) => value == null || value.trim().isEmpty ? 'اسم المستخدم مطلوب' : null,
                        ),
                        const SizedBox(height: 12),
                        if (bootstrap) ...[
                          TextFormField(
                            controller: displayName,
                            decoration: InputDecoration(labelText: 'الاسم الظاهر للمدير الأول', hintText: assetFlowFieldHint('الاسم الظاهر للمدير الأول')),
                            validator: (value) => value == null || value.trim().length < 2 ? 'أدخل الاسم الكامل' : null,
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextFormField(
                          controller: password,
                          obscureText: true,
                          textDirection: TextDirection.ltr,
                          decoration: InputDecoration(labelText: 'كلمة مرور الخادم', hintText: assetFlowFieldHint('كلمة مرور الخادم')),
                          validator: (value) => value == null || value.length < 10 ? 'كلمة المرور يجب ألا تقل عن 10 أحرف' : null,
                        ),
                        const SizedBox(height: 12),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: bootstrap,
                          onChanged: (value) => refresh(() => bootstrap = value == true),
                          title: const Text('إنشاء المدير الأول على الخادم'),
                          subtitle: const Text('فعّل هذا الخيار في أول تهيئة فقط، عندما لا توجد حسابات مركزية بعد.'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
                FilledButton(
                  onPressed: () {
                    if (!formKey.currentState!.validate()) return;
                    Navigator.pop(dialogContext, (
                      url: url.text.trim(),
                      username: username.text.trim(),
                      displayName: displayName.text.trim(),
                      password: password.text,
                      bootstrap: bootstrap,
                    ));
                  },
                  child: const Text('اتصال ومزامنة'),
                ),
              ],
            ),
          ),
        ),
      );
      if (credentials == null) return;
      if (credentials.username != widget.user.username) {
        _msg('يجب استخدام اسم حساب الخادم نفسه المستخدم في تسجيل الدخول المحلي حتى لا تنتقل صلاحيات مستخدم إلى مستخدم آخر.');
        return;
      }

      final client = AssetFlowApiClient(baseUrl: credentials.url);
      try {
        if (credentials.bootstrap) {
          await client.bootstrap(
            username: credentials.username,
            displayName: credentials.displayName,
            password: credentials.password,
          );
        } else {
          await client.signIn(username: credentials.username, password: credentials.password);
        }
        final remoteUser = await client.currentUser();
        if (remoteUser['username'] != widget.user.username ||
            remoteUser['role'] != widget.user.role) {
          throw StateError('يجب أن يتطابق حساب الخادم ودوره مع حساب التطبيق المحلي.');
        }
        await _centralStorage.write(key: 'asset_flow.central_api_url', value: credentials.url);
        await _centralStorage.write(key: 'asset_flow.central_api_username', value: credentials.username);
        await _centralApi?.close();
        if (!mounted) {
          await client.close();
          return;
        }
        setState(() => _centralApi = client);
        await _syncWithCentralServer();
      } catch (error) {
        await client.close();
        _msg('تعذر الاتصال بالخادم المركزي: $error');
      }
    } finally {
      url.dispose();
      username.dispose();
      displayName.dispose();
      password.dispose();
    }
  }

  Future<void> _syncWithCentralServer() async {
    final api = _centralApi;
    if (api == null) {
      await _connectToCentralServer();
      return;
    }
    if (_centralSyncing) return;
    setState(() { _centralSyncing = true; _centralSyncProgress = 'بدء المزامنة'; });
    try {
      final result = await AssetFlowSyncService().synchronize(
        api,
        onProgress: (resource, completed, total) {
          if (mounted) setState(() => _centralSyncProgress = '$resource ($completed/$total)');
        },
      );
      if (!mounted) return;
      final summary = StringBuffer()
        ..writeln('اكتملت دورة المزامنة مع الخادم المركزي.')
        ..writeln('أُرسلت إلى الخادم: ${result.pushed}')
        ..writeln('استُقبلت إلى هذا الجهاز: ${result.pulled}')
        ..writeln('دون تغيير: ${result.unchanged}')
        ..writeln('تجاوزت لأسباب الحماية أو قواعد العمل: ${result.skipped}');
      if (result.warnings.isNotEmpty) {
        summary.writeln('تنبيهات تتطلب إجراءً:');
        for (final warning in result.warnings.take(8)) {
          summary.writeln('• $warning');
        }
      }
      if (result.failures.isNotEmpty) {
        summary.writeln('عمليات لم تكتمل (${result.failures.length}):');
        for (final failure in result.failures.take(8)) {
          summary.writeln('• $failure');
        }
      }
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(result.hasAlerts ? 'اكتملت المزامنة مع تنبيهات' : 'اكتملت المزامنة'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(child: SelectableText(summary.toString())),
            ),
            actions: [
              FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('موافق')),
            ],
          ),
        ),
      );
      await _reload();
    } catch (error) {
      _msg('فشلت المزامنة: $error');
    } finally {
      if (mounted) setState(() { _centralSyncing = false; _centralSyncProgress = null; });
    }
  }

  Future<void> _disconnectCentralServer() async {
    await _centralApi?.signOut();
    await _centralApi?.close();
    await _centralStorage.delete(key: 'asset_flow.central_api_url');
    await _centralStorage.delete(key: 'asset_flow.central_api_username');
    if (mounted) setState(() => _centralApi = null);
    _msg('تم فصل الاتصال المركزي. بيانات قاعدة هذا الجهاز لم تُحذف.');
  }

  Future<void> _logout() async {
    await _centralApi?.signOut();
    await _centralApi?.close();
    _centralApi = null;
    widget.onLogout();
  }

  Future<void> _changePassword() async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirmation = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تغيير كلمة المرور'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextFormField(
                  controller: current,
                  obscureText: true,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'كلمة المرور الحالية', hintText: assetFlowFieldHint('كلمة المرور الحالية'),
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => (value?.isEmpty ?? true)
                      ? 'أدخل كلمة المرور الحالية.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: next,
                  obscureText: true,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'كلمة المرور الجديدة (10 محارف على الأقل)', hintText: assetFlowFieldHint('كلمة المرور الجديدة (10 محارف على الأقل)'),
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => (value?.length ?? 0) < 10
                      ? 'كلمة المرور الجديدة يجب ألا تقل عن 10 محارف.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: confirmation,
                  obscureText: true,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) {
                    if (formKey.currentState?.validate() ?? false) {
                      Navigator.pop(dialogContext, true);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: 'تأكيد كلمة المرور الجديدة', hintText: assetFlowFieldHint('تأكيد كلمة المرور الجديدة'),
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => value != next.text
                      ? 'تأكيد كلمة المرور غير مطابق.'
                      : null,
                ),
              ]),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('تغيير كلمة المرور'),
          ),
        ],
      ),
    );
    if (accepted == true) {
      try {
        await _auth.changePassword(
          userId: widget.user.id,
          currentPassword: current.text,
          newPassword: next.text,
        );
        _msg('تم تغيير كلمة المرور وتحديث سجل التدقيق المحلي.');
      } catch (error) {
        _msg('تعذر تغيير كلمة المرور: $error');
      }
    }
    current.dispose();
    next.dispose();
    confirmation.dispose();
  }

  Future<void> _setBackupPassword() async {
    final current = TextEditingController();
    final backup = TextEditingController();
    final confirmation = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إعداد كلمة المرور الاحتياطية'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextFormField(
                  controller: current,
                  obscureText: true,
                  autofocus: true,
                  decoration: InputDecoration(labelText: 'كلمة مرور المدير الحالية', hintText: assetFlowFieldHint('كلمة مرور المدير الحالية')),
                  validator: (v) => (v?.isNotEmpty ?? false) ? null : 'أدخل كلمة المرور الحالية.',
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: backup,
                  obscureText: true,
                  decoration: InputDecoration(labelText: 'كلمة المرور الاحتياطية (12 محرفاً على الأقل)', hintText: assetFlowFieldHint('كلمة المرور الاحتياطية (12 محرفاً على الأقل)')),
                  validator: (v) {
                    if ((v?.length ?? 0) < 12) return 'يجب ألا تقل عن 12 محرفاً.';
                    if (v == current.text) return 'يجب أن تختلف عن كلمة مرور الدخول.';
                    return null;
                  },
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: confirmation,
                  obscureText: true,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) {
                    if (formKey.currentState?.validate() ?? false) Navigator.pop(dialogContext, true);
                  },
                  decoration: InputDecoration(labelText: 'تأكيد كلمة المرور الاحتياطية', hintText: assetFlowFieldHint('تأكيد كلمة المرور الاحتياطية')),
                  validator: (v) => v == backup.text ? null : 'التأكيد غير مطابق.',
                ),
                const SizedBox(height: 8),
                const Text(
                  'تُحفظ بصيغة مشتقة آمنة داخل قاعدة البيانات المحلية، ولا تُخزّن كنص واضح. احفظها خارج الجهاز.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                  textAlign: TextAlign.center,
                ),
              ]),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) Navigator.pop(dialogContext, true);
            },
            child: const Text('حفظ كلمة المرور الاحتياطية'),
          ),
        ],
      ),
    );
    if (accepted == true) {
      try {
        await _auth.setBackupPassword(
          userId: widget.user.id,
          currentPassword: current.text,
          backupPassword: backup.text,
        );
        _msg('تم إعداد كلمة المرور الاحتياطية محلياً.');
      } catch (error) {
        _msg('تعذر إعداد كلمة المرور الاحتياطية: $error');
      }
    }
    current.dispose();
    backup.dispose();
    confirmation.dispose();
  }

  Future<String?> _backupPasswordDialog({required bool confirm}) async {
    final password = TextEditingController();
    final repeated = TextEditingController();
    String? error;
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(confirm ? 'حماية النسخة الاحتياطية' : 'كلمة مرور النسخة الاحتياطية'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(confirm
                    ? 'اختر كلمة مرور قوية من 12 محرفاً على الأقل. ستحتاج إليها عند استعادة النسخة، ولا يمكن استرجاعها إذا فقدتها.'
                    : 'أدخل كلمة مرور النسخة المشفرة. إذا كنت تستعيد نسخة ZIP قديمة غير مشفرة فاترك الحقل فارغاً.'),
                const SizedBox(height: 12),
                TextField(
                  controller: password,
                  obscureText: true,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: 'كلمة المرور', hintText: assetFlowFieldHint('كلمة المرور'),
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) {
                    if (!confirm) Navigator.pop(ctx, password.text);
                  },
                ),
                if (confirm) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: repeated,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'تأكيد كلمة المرور', hintText: assetFlowFieldHint('تأكيد كلمة المرور'),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!, style: const TextStyle(color: Colors.red)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                if (confirm && password.text.length < 12) {
                  setLocal(() => error = 'كلمة المرور يجب ألا تقل عن 12 محرفاً.');
                  return;
                }
                if (confirm && password.text != repeated.text) {
                  setLocal(() => error = 'كلمتا المرور غير متطابقتين.');
                  return;
                }
                Navigator.pop(ctx, password.text);
              },
              child: Text(confirm ? 'تشفير وحفظ' : 'متابعة'),
            ),
          ],
        ),
      ),
    );
    password.dispose();
    repeated.dispose();
    return result;
  }

  Future<void> _requestNewRecord() async {
    const tables=<String,String>{
      'devices':'الأصول والأجهزة',
      'employees':'دليل الموظفين',
      'custody_cards':'بطاقات العهدة',
      'maintenance_tickets':'طلبات الصيانة',
      'phone_directory':'دليل الهواتف',
      'telecom_networks':'الشبكات',
    };
    const deviceFields=<String,String>{
      'name':'اسم الأصل','asset_number':'رقم الأصل','barcode':'الباركود',
      'serial_number':'الرقم التسلسلي','category':'الفئة','location':'الموقع / الطابق',
    };
    Map<String,String> labelsFor(String table)=>table=='devices'?deviceFields:_fieldsFor(table);
    String table='devices';
    Map<String,TextEditingController> fields={
      for(final e in labelsFor(table).entries)e.key:TextEditingController(
        text:e.key=='status'?'متاح':'',
      ),
    };
    final form=GlobalKey<FormState>();
    void resetFields(String next){
      for(final controller in fields.values){controller.dispose();}
      fields={for(final e in labelsFor(next).entries)e.key:TextEditingController(
        text:e.key=='status'?(next=='devices'?'متاح':next=='maintenance_tickets'?'مفتوح':'active'):'',
      )};
    }
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('طلب إضافة سجل جديد'),
      content:SizedBox(width:540,height:560,child:Column(children:[
        DropdownButtonFormField<String>(
          value:table,
          decoration:InputDecoration(labelText: 'نوع السجل', hintText: assetFlowFieldHint('نوع السجل'),border:OutlineInputBorder()),
          items:tables.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),
          onChanged:(value){if(value==null)return;setLocal(() { table=value; resetFields(value); });},
        ),
        const SizedBox(height:12),
        Expanded(child:Form(key:form,child:ListView(children:fields.entries.map((e)=>Padding(
          padding:const EdgeInsets.only(bottom:10),
          child:e.key=='device_id'
              ? DropdownButtonFormField<String>(
                  decoration:InputDecoration(labelText: labelsFor(table)[e.key], hintText: assetFlowFieldHint(labelsFor(table)[e.key]),border:const OutlineInputBorder()),
                  items:_devices.map((d)=>DropdownMenuItem<String>(value:d['id'].toString(),child:Text('${d['name']??'جهاز'} • ${d['asset_number']??d['id']}'))).toList(),
                  onChanged:(v)=>fields[e.key]!.text=v??'',
                  validator:(v)=>(v?.isEmpty??true)?'اختر الجهاز المرتبط':null,
                )
              :TextFormField(
                  controller:e.value,
                  keyboardType:e.key=='ports_count'?TextInputType.number:TextInputType.text,
                  textInputAction:TextInputAction.next,
                  decoration:InputDecoration(labelText: labelsFor(table)[e.key], hintText: assetFlowFieldHint(labelsFor(table)[e.key]),border:const OutlineInputBorder()),
                  validator:(v){
                    const requiredFields={'name','card_number','employee_name','reference_number','type','date','ticket_number','device_id','status','report_date','phone_number','employee_number','full_name'};
                    if(requiredFields.contains(e.key)&&(v?.trim().isEmpty??true))return 'هذا الحقل مطلوب';
                    return null;
                  },
                ),
        )).toList()))),
        const SizedBox(height:8),
        const Text('سيُرسل الطلب إلى المدير للمراجعة، ولن تُضاف البيانات إلى السجلات قبل اعتماده.',style:TextStyle(fontSize:12)),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:(){
        if(form.currentState!.validate())Navigator.pop(ctx,true);
      },child:const Text('إرسال الطلب'))],
    )));
    if(ok==true){
      try{
        final values=<String,Object?>{
          for(final e in fields.entries)
            e.key:e.key=='ports_count'?(int.tryParse(e.value.text.trim())??0):e.value.text.trim(),
          if(table=='devices')'status':'متاح',
          'data_json':jsonEncode({'origin':'viewer_approval_request'}),
        };
        await _submitApprovalRequest(
          table: table,
          action: 'upsert',
          entityId: _uuid.v4(),
          values: values,
          details: 'طلب إضافة ${tables[table]}',
        );
        await _reload();
        _msg('تم إرسال طلب الإضافة إلى المدير للمراجعة.');
      }catch(e){_msg('تعذر إرسال الطلب: $e');}
    }
    for(final controller in fields.values){controller.dispose();}
  }

  Future<void> _requestRecordAction(
    String table,
    Map<String,Object?> row,
    String action,
  ) async {
    if (table == 'movements') { _msg('سجل الحركات محفوظ تلقائياً من عمليات العهدة ولا يقبل التعديل اليدوي.'); return; }
    final id=row['id']?.toString()??'';
    if(id.isEmpty)return;
    final labels=table=='devices'
        ? const <String,String>{
            'name':'اسم الأصل','asset_number':'رقم الأصل','barcode':'الباركود',
            'serial_number':'الرقم التسلسلي','category':'الفئة',
            'location':'الموقع / الطابق',
          }
        : _fieldsFor(table);
    if(action=='delete'){
      final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('طلب حذف سجل'),
        content:Text('هل تريد إرسال طلب حذف السجل "${row['name']??row['employee_name']??row['asset_number']??id}" إلى المدير؟ لن يُحذف قبل الموافقة.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('إرسال طلب الحذف'))],
      ));
      if(confirm!=true)return;
      try{
        await _submitApprovalRequest(
          table: table,
          action: 'delete',
          entityId: id,
          details: 'طلب حذف سجل من نوع $table',
        );
        await _reload();
        _msg('تم إرسال طلب الحذف إلى المدير.');
      }catch(e){_msg('تعذر إرسال الطلب: $e');}
      return;
    }
    Map<String,dynamic> existingMetadata={};
    if(table=='phone_directory'){
      try{
        final decoded=jsonDecode(row['data_json']?.toString()??'{}');
        if(decoded is Map)existingMetadata=Map<String,dynamic>.from(decoded);
      }catch(_){}
    }
    final fields=<String,TextEditingController>{
      for(final e in labels.entries)e.key:TextEditingController(
        text:row[e.key]?.toString()??existingMetadata[e.key]?.toString()??'',
      ),
    };
    final form=GlobalKey<FormState>();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('طلب تعديل سجل'),
      content:SizedBox(width:520,height:520,child:Form(
        key:form,
        child:ListView(children:fields.entries.map((e)=>Padding(
          padding:const EdgeInsets.only(bottom:10),
          child:TextFormField(
            controller:e.value,
            keyboardType:e.key=='ports_count'?TextInputType.number:TextInputType.text,
            decoration:InputDecoration(labelText: labels[e.key], hintText: assetFlowFieldHint(labels[e.key]),border:const OutlineInputBorder()),
            validator:(v){
              const requiredFields={'name','card_number','employee_name','reference_number','type','date','ticket_number','status','report_date','phone_number','switch_number'};
              if(requiredFields.contains(e.key)&&(v?.trim().isEmpty??true))return 'هذا الحقل مطلوب';
              if(e.key=='ports_count'&&(int.tryParse(v?.trim()??'')??0)<1)return 'أدخل عدداً صحيحاً أكبر من صفر';
              return null;
            },
          ),
        )).toList()),
      )),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(ctx,true);},child:const Text('إرسال طلب التعديل'))],
    ));
    if(ok==true){
      try{
        final Map<String,Object?> values=table=='phone_directory'
            ? <String,Object?>{
                'employee_name':fields['employee_name']!.text.trim(),
                'phone_number':fields['phone_number']!.text.trim(),
                'data_json':jsonEncode({
                  ...existingMetadata,
                  for(final key in ['department','job_title','notes'])
                    key:(fields[key]?.text.trim().isEmpty??true)?null:fields[key]!.text.trim(),
                  'origin':existingMetadata['origin']??'windows_local',
                }),
              }
            : <String,Object?>{
                for(final e in fields.entries)
                  e.key:e.key=='ports_count'?(int.tryParse(e.value.text.trim())??0):e.value.text.trim(),
              };
        await _submitApprovalRequest(
          table: table,
          action: 'upsert',
          entityId: id,
          values: values,
          details: 'طلب تعديل سجل من نوع $table',
        );
        await _reload();
        _msg('تم إرسال طلب التعديل إلى المدير.');
      }catch(e){_msg('تعذر إرسال الطلب: $e');}
    }
    for(final controller in fields.values){controller.dispose();}
  }

  String _approvalPreview(Map<String,Object?> request) {
    try {
      final raw=jsonDecode(request['data_json']?.toString()??'{}');
      if(raw is! Map) return 'بيانات الطلب غير قابلة للعرض.';
      final values=raw['values'];
      final encoded=values is Map?const JsonEncoder.withIndent('  ').convert(values):'لا توجد حقول بيانات.';
      final details=(raw['details']??'').toString();
      return 'العملية: ${raw['action']??request['request_type']}\nالجدول: ${request['entity_type']}\nمعرّف السجل: ${request['entity_id']??'—'}\nالتفاصيل: ${details.isEmpty?'—':details}\nالبيانات:\n$encoded';
    } catch (_) {
      return 'بيانات الطلب تالفة أو غير قابلة للعرض.';
    }
  }
  Widget _assetFieldWidget({
    required String key,
    required TextEditingController controller,
    required String label,
    required String assetType,
    required String manufacturer,
    required VoidCallback onManufacturerChanged,
  }) {
    String? validate(String? value) {
      if(key=='name'&&(value?.trim().isEmpty??true)) return 'اسم الأصل مطلوب';
      if(isNumericAssetMetadataField(key)&&(value?.trim().isNotEmpty??false)){
        final parsed=int.tryParse(value!.trim());
        if(parsed==null||parsed<0) return 'أدخل رقماً صحيحاً غير سالب';
      }
      return null;
    }
    final suggestions=AssetFlowFieldOptions.suggestionsForField(
      key,
      assetType:assetType,
      manufacturer:manufacturer,
    );
    final catalogKey=AssetFlowFieldOptions.catalogKeyForField(key,assetType:assetType,manufacturer:manufacturer);
    final decoration=InputDecoration(
      labelText:label,
      hintText:assetFlowFieldHint(label),
      border:const OutlineInputBorder(),
    );
    final modelField=key=='model'||key=='processor'||key.endsWith('_model');
    if(suggestions.isNotEmpty || modelField){
      return CatalogAutocompleteField(
        controller:controller,
        catalogKey:catalogKey,
        suggestions:suggestions,
        decoration:decoration,
        keyboardType:isNumericAssetMetadataField(key)?TextInputType.number:TextInputType.text,
        validator:validate,
        onChanged:key.contains('manufacturer')?(_) => onManufacturerChanged():null,
      );
    }
    return TextFormField(
      controller:controller,
      keyboardType:isNumericAssetMetadataField(key)?TextInputType.number:TextInputType.text,
      textInputAction:TextInputAction.next,
      decoration:decoration,
      validator:validate,
    );
  }

  Future<void> _editDevice([Map<String,Object?>? row]) async {
    if (!_canWrite) { _msg('لا تملك صلاحية تعديل بيانات الأصول.'); return; }
    // Custody and lifecycle status are controlled exclusively by custody and
    // maintenance workflows, never by the generic asset editor.
    final fields = <String,TextEditingController>{
      'name':TextEditingController(text:row?['name']?.toString()??''),
      'asset_number':TextEditingController(text:row?['asset_number']?.toString()??''),
      'barcode':TextEditingController(text:row?['barcode']?.toString()??''),
      'serial_number':TextEditingController(text:row?['serial_number']?.toString()??''),
      'category':TextEditingController(text:row?['category']?.toString()??''),
      'location':TextEditingController(text:row?['location']?.toString()??''),
    };
    Map<String,dynamic> oldMetadata={};
    try {
      final decoded=jsonDecode(row?['data_json']?.toString()??'{}');
      if(decoded is Map) oldMetadata=Map<String,dynamic>.from(decoded);
    } catch (_) {}
    const metadataFields=<String,String>{
      'asset_type':'نوع الأصل / الجهاز',
      'asset_type_other':'اسم الجهاز الآخر (عند اختيار جهاز آخر)',
      'manufacturer':'الشركة المصنعة',
      'model':'الطراز / الموديل',
      'switch_number':'رقم السويتش',
      'switch_managed':'إدارة السويتش: Managed / Unmanaged',
      'switch_ports':'عدد المنافذ',
      'switch_port_speed':'سرعة المنافذ',
      'switch_poe':'دعم PoE',
      'switch_vlan':'دعم VLAN',
      'router_wan':'نوع منفذ WAN',
      'router_lan_ports':'عدد منافذ LAN',
      'router_wireless':'دعم Wi-Fi',
      'router_firmware':'إصدار البرنامج الثابت',
      'printer_type':'نوع الطابعة / البلوتر',
      'printer_color':'ملون / أبيض وأسود',
      'printer_functions':'طباعة / نسخ / مسح / فاكس',
      'printer_connection':'USB / Ethernet / Wi-Fi',
      'printer_ip':'عنوان IP للطابعة',
      'printer_paper_width':'عرض الورق الأقصى',
      'printer_ink_system':'نظام الحبر / التونر',
      'printer_page_counter':'عداد الصفحات / الأمتار',
      'printer_cartridge_models':'موديلات المحابر المتوافقة',
      'processor':'المعالج',
      'cpu_manufacturer':'شركة المعالج',
      'cpu_model':'طراز المعالج',
      'cpu_cores':'عدد أنوية المعالج',
      'ram':'الذاكرة RAM / السعة',
      'ram_type':'نوع الذاكرة RAM',
      'ram_modules':'عدد وحدات الذاكرة',
      'storage':'سعة التخزين',
      'storage_type':'نوع التخزين HDD / SSD',
      'storage_capacity':'سعة القرص الداخلي',
      'storage_location':'داخلي / خارجي',
      'external_drive_type':'نوع القرص الخارجي',
      'external_drive_capacity':'سعة القرص الخارجي',
      'gpu_manufacturer':'شركة كرت الشاشة',
      'gpu_model':'طراز كرت الشاشة',
      'gpu_memory':'ذاكرة كرت الشاشة',
      'monitor_manufacturer':'شركة الشاشة',
      'monitor_model':'موديل الشاشة',
      'monitor_serial':'الرقم التسلسلي للشاشة',
      'monitor_size':'حجم الشاشة',
      'monitor_resolution':'دقة الشاشة',
      'monitor_panel':'نوع لوحة العرض',
      'monitor_inputs':'مداخل الشاشة',
      'projector_technology':'تقنية جهاز العرض',
      'projector_brightness':'سطوع جهاز العرض',
      'projector_resolution':'دقة العرض',
      'projector_lamp_hours':'ساعات تشغيل المصباح',
      'projector_inputs':'مداخل جهاز العرض',
      'projector_wireless':'اتصال لاسلكي',
      'ups_capacity':'استطاعة UPS',
      'ups_type':'نوع UPS',
      'ups_battery_count':'عدد البطاريات',
      'ups_runtime':'مدة التشغيل الاحتياطي',
      'ups_output_voltage':'جهد الخرج',
      'camera_resolution':'دقة الكاميرا',
      'camera_type':'نوع الكاميرا',
      'camera_storage':'وسيط التخزين',
      'phone_type':'نوع الهاتف',
      'phone_imei':'رقم IMEI',
      'phone_os':'نظام تشغيل الهاتف',
      'phone_storage':'سعة تخزين الهاتف',
      'measurement_type':'نوع جهاز القياس',
      'measurement_range':'مجال القياس',
      'measurement_accuracy':'دقة القياس',
      'calibration_date':'تاريخ المعايرة',
      'calibration_due':'موعد المعايرة القادمة',
      'measurement_unit':'وحدة القياس',
      'equipment_power':'الاستطاعة',
      'equipment_voltage':'جهد التشغيل',
      'equipment_capacity':'السعة / القدرة',
      'equipment_safety_check':'فحص السلامة',
      'equipment_condition':'الحالة الفنية',
      'keyboard_manufacturer':'شركة لوحة المفاتيح',
      'keyboard_model':'موديل لوحة المفاتيح',
      'keyboard_serial':'الرقم التسلسلي للوحة المفاتيح',
      'mouse_manufacturer':'شركة الفأرة',
      'mouse_model':'موديل الفأرة',
      'mouse_serial':'الرقم التسلسلي للفأرة',
      'camera':'كاميرا مدمجة / خارجية / لا يوجد',
      'camera_model':'موديل الكاميرا',
      'camera_serial':'الرقم التسلسلي للكاميرا',
      'printer_capability':'إمكانية الطباعة',
      'scanner_capability':'إمكانية المسح الضوئي',
      'operational_status':'حالة التشغيل: يعمل / لا يعمل / قيد الإصلاح / خارج الخدمة',
      'accessories':'الملحقات والمكونات الإضافية',
      'operating_system':'نظام التشغيل',
      'ip_address':'عنوان IP',
      'mac_address':'عنوان MAC',
      'firmware_version':'إصدار البرنامج الثابت / Firmware',
      'firewall_throughput':'قدرة معالجة الجدار الناري',
      'firewall_vpn_users':'عدد اتصالات VPN المدعومة',
      'firewall_interfaces':'عدد واجهات الشبكة',
      'rack_units':'ارتفاع الراك بوحدات U',
      'rack_width':'عرض الراك (مم)',
      'rack_depth':'عمق الراك (مم)',
      'rack_type':'نوع الراك',
      'patch_panel_ports':'عدد منافذ Patch Panel',
      'patch_panel_type':'نوع لوحة Patch Panel',
      'patch_panel_category':'تصنيف كابل Patch Panel',
      'purchase_date':'تاريخ الشراء',
      'warranty_end':'انتهاء الضمان',
      'notes':'ملاحظات فنية',
    };
    final assetTypes=AssetFlowFieldOptions.assetTypes;
    final savedType=oldMetadata['asset_type']?.toString()??'';
    // Keep previously saved/custom type names visible instead of silently replacing them.
    final knownType=savedType.trim().isEmpty?'حاسوب مكتبي':savedType.trim();
    for(final entry in metadataFields.entries) {
      final initial=entry.key=='asset_type'
          ? knownType
          : entry.key=='asset_type_other'
              ? (oldMetadata['asset_type_other']?.toString()??(knownType=='جهاز آخر'?savedType:''))
              : oldMetadata[entry.key]?.toString()??'';
      fields[entry.key]=TextEditingController(text:initial);
    }
    final customSpecs=TextEditingController(text:oldMetadata['custom_specs'] is Map
        ? (oldMetadata['custom_specs'] as Map).entries.map((e)=>'${e.key}: ${e.value}').join('\n')
        : '');
    const labels={'name':'اسم الأصل','asset_number':'رقم الأصل','barcode':'الباركود / قارئ USB','serial_number':'الرقم التسلسلي','category':'الفئة','location':'الموقع / الطابق',...metadataFields};
    final form=GlobalKey<FormState>();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(row==null?'إضافة أصل':'تعديل أصل'),
      content:SizedBox(width:520,child:SingleChildScrollView(child:Form(key:form,child:StatefulBuilder(builder:(formContext,refreshForm){
        final selectedType=fields['asset_type']!.text;
        final typeFields=assetFieldsForType(selectedType);
        final visibleKeys=[...fields.keys.where((key)=>!metadataFields.containsKey(key)),...metadataFields.keys.where((key)=>_assetCommonMetadataKeys.contains(key)||typeFields.contains(key)||(key=='asset_type_other'&&selectedType=='جهاز آخر'))];
        return Column(mainAxisSize:MainAxisSize.min,children:[
          for(final key in visibleKeys)
            Padding(padding:const EdgeInsets.only(bottom:10),child:
              key=='asset_type'
                ?CatalogAutocompleteField(
                  controller:fields[key]!,
                  catalogKey:'asset_types',
                  suggestions:assetTypes,
                  decoration:InputDecoration(labelText:labels[key],hintText:'اختر نوع الأصل أو اكتب نوعاً جديداً غير موجود',border:const OutlineInputBorder()),
                  validator:(value)=>(value?.trim().isEmpty??true)?'نوع الأصل مطلوب':null,
                  onChanged:(_)=>refreshForm((){}),
                )
                :key=='operational_status'
                  ?DropdownButtonFormField<String>(
                    value:['يعمل','لا يعمل','قيد الإصلاح','خارج الخدمة'].contains(fields[key]!.text)?fields[key]!.text:null,
                    decoration:InputDecoration(labelText: labels[key], hintText: assetFlowFieldHint(labels[key]),border:const OutlineInputBorder()),
                    items:['يعمل','لا يعمل','قيد الإصلاح','خارج الخدمة'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),
                    onChanged:(v)=>fields[key]!.text=v??'',
                  )
                  :_assetFieldWidget(
                    key: key,
                    controller: fields[key]!,
                    label: labels[key]!,
                    assetType: selectedType,
                    manufacturer: fields[manufacturerFieldForAssetModel(key)]?.text ?? '',
                    onManufacturerChanged:()=>refreshForm((){}),
                  )
            ),
          Padding(padding:const EdgeInsets.only(bottom:10),child:TextFormField(controller:customSpecs,minLines:3,maxLines:6,decoration:InputDecoration(labelText:'مواصفات إضافية / بيانات جهاز آخر',hintText:'كل سطر: اسم الحقل: القيمة\\nمثال: نوع المنفذ: SFP+',border:OutlineInputBorder()))),
        ]);
      })))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(ctx,true);},child:const Text('حفظ'))],
    ));
    if(ok==true) {
      try {
        final selectedType=fields['asset_type']!.text;
        final retainedMetadata=metadataCompatibleWithAssetType(oldMetadata,selectedType);
        final allowedMetadataKeys=<String>{..._assetCommonMetadataKeys,...assetFieldsForType(selectedType)};
        if(selectedType=='جهاز آخر') allowedMetadataKeys.add('asset_type_other');
        final baseValues=<String,Object?>{
          'name':fields['name']!.text.trim(),
          'asset_number':_nullIfEmpty(fields['asset_number']!.text),
          'barcode':_nullIfEmpty(fields['barcode']!.text),
          'serial_number':_nullIfEmpty(fields['serial_number']!.text),
          'category':_nullIfEmpty(fields['category']!.text),
          'location':_nullIfEmpty(fields['location']!.text),
          'status':row==null?'متاح':row['status'],
          'data_json':jsonEncode({
            ...retainedMetadata,
            for(final entry in metadataFields.entries)
              if(allowedMetadataKeys.contains(entry.key))
                entry.key:_nullIfEmpty(fields[entry.key]!.text),
            'custom_specs':{
              for(final line in customSpecs.text.split('\n'))
                if(line.contains(':') && line.substring(0,line.indexOf(':')).trim().isNotEmpty)
                  line.substring(0,line.indexOf(':')).trim():line.substring(line.indexOf(':')+1).trim(),
            },
            'origin':oldMetadata['origin']??'windows_local',
          }),
        };
        await _repo.save(
          'devices',
          id:row?['id']?.toString()??_uuid.v4(),
          actorId:widget.user.id,
          actorUsername:widget.user.username,
          values:baseValues,
        );
        final catalogValues=<String,String?>{
          'asset_types':selectedType,
          'asset_categories':fields['category']!.text,
        };
        for(final entry in metadataFields.entries){
          final key=entry.key;
          final maker=fields[manufacturerFieldForAssetModel(key)]?.text??'';
          final choices=AssetFlowFieldOptions.suggestionsForField(
            key,
            assetType:selectedType,
            manufacturer:maker,
          );
          final isModelField=key=='model'||key=='processor'||key.endsWith('_model');
          if(choices.isNotEmpty||isModelField){
            catalogValues[AssetFlowFieldOptions.catalogKeyForField(
              key,
              assetType:selectedType,
              manufacturer:maker,
            )]=fields[key]!.text;
          }
        }
        await LocalFieldCatalogService().rememberAll(catalogValues);
        final synced = await _syncCentralResources({'devices'});
        _msg(synced && _centralApi != null
            ? 'تم حفظ الأصل ومزامنته مع الخادم المركزي.'
            : 'تم حفظ الأصل في SQLite على هذا الجهاز.');
        await _reload();
      } catch(e) {_msg('فشل الحفظ: $e');}
    }
    for(final c in fields.values){c.dispose();}
    customSpecs.dispose();
  }
  Future<void> _showDeviceDetails(Map<String,Object?> row) async {
    Map<String,dynamic> meta={};
    try {
      final decoded=jsonDecode(row['data_json']?.toString()??'{}');
      if(decoded is Map) meta=Map<String,dynamic>.from(decoded);
    } catch (_) {}
    final visibleMetadataKeys=visibleAssetMetadataKeysForType(meta['asset_type']?.toString()??'');
    const fields=<String,String>{
      'asset_type':'نوع الأصل / الجهاز',
      'asset_type_other':'اسم الجهاز الآخر (عند اختيار جهاز آخر)',
      'manufacturer':'الشركة المصنعة',
      'model':'الطراز / الموديل',
      'switch_number':'رقم السويتش',
      'switch_managed':'إدارة السويتش: Managed / Unmanaged',
      'switch_ports':'عدد المنافذ',
      'switch_port_speed':'سرعة المنافذ',
      'switch_poe':'دعم PoE',
      'switch_vlan':'دعم VLAN',
      'router_wan':'نوع منفذ WAN',
      'router_lan_ports':'عدد منافذ LAN',
      'router_wireless':'دعم Wi-Fi',
      'router_firmware':'إصدار البرنامج الثابت',
      'printer_type':'نوع الطابعة / البلوتر',
      'printer_color':'ملون / أبيض وأسود',
      'printer_functions':'طباعة / نسخ / مسح / فاكس',
      'printer_connection':'USB / Ethernet / Wi-Fi',
      'printer_ip':'عنوان IP للطابعة',
      'printer_paper_width':'عرض الورق الأقصى',
      'printer_ink_system':'نظام الحبر / التونر',
      'printer_page_counter':'عداد الصفحات / الأمتار',
      'printer_cartridge_models':'موديلات المحابر المتوافقة',
      'processor':'المعالج',
      'cpu_manufacturer':'شركة المعالج',
      'cpu_model':'طراز المعالج',
      'cpu_cores':'عدد أنوية المعالج',
      'ram':'الذاكرة RAM / السعة',
      'ram_type':'نوع الذاكرة RAM',
      'ram_modules':'عدد وحدات الذاكرة',
      'storage':'سعة التخزين',
      'storage_type':'نوع التخزين HDD / SSD',
      'storage_capacity':'سعة القرص الداخلي',
      'storage_location':'داخلي / خارجي',
      'external_drive_type':'نوع القرص الخارجي',
      'external_drive_capacity':'سعة القرص الخارجي',
      'gpu_manufacturer':'شركة كرت الشاشة',
      'gpu_model':'طراز كرت الشاشة',
      'gpu_memory':'ذاكرة كرت الشاشة',
      'monitor_manufacturer':'شركة الشاشة',
      'monitor_model':'موديل الشاشة',
      'keyboard_manufacturer':'شركة لوحة المفاتيح',
      'keyboard_model':'موديل لوحة المفاتيح',
      'mouse_manufacturer':'شركة الفأرة',
      'mouse_model':'موديل الفأرة',
      'camera':'كاميرا مدمجة / خارجية / لا يوجد',
      'printer_capability':'إمكانية الطباعة',
      'scanner_capability':'إمكانية المسح الضوئي',
      'operational_status':'حالة التشغيل: يعمل / لا يعمل / قيد الإصلاح / خارج الخدمة',
      'accessories':'الملحقات والمكونات الإضافية',
      'operating_system':'نظام التشغيل',
      'ip_address':'عنوان IP',
      'mac_address':'عنوان MAC',
      'firmware_version':'إصدار البرنامج الثابت / Firmware',
      'firewall_throughput':'قدرة معالجة الجدار الناري',
      'firewall_vpn_users':'عدد اتصالات VPN المدعومة',
      'firewall_interfaces':'عدد واجهات الشبكة',
      'rack_units':'ارتفاع الراك بوحدات U',
      'rack_width':'عرض الراك (مم)',
      'rack_depth':'عمق الراك (مم)',
      'rack_type':'نوع الراك',
      'patch_panel_ports':'عدد منافذ Patch Panel',
      'patch_panel_type':'نوع لوحة Patch Panel',
      'patch_panel_category':'تصنيف كابل Patch Panel',
      'purchase_date':'تاريخ الشراء',
      'warranty_end':'انتهاء الضمان',
      'notes':'ملاحظات فنية',
    };
    String value(Object? v)=>v?.toString().trim().isNotEmpty==true?v.toString():'—';
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('بطاقة الأصل — ${row['name']??''}'),
      content:SizedBox(width:560,child:SingleChildScrollView(child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,
        mainAxisSize:MainAxisSize.min,
        children:[
          Text('البيانات الأساسية',style:Theme.of(context).textTheme.titleMedium),
          for(final entry in <String,String>{
            'رقم الأصل':value(row['asset_number']),
            'الباركود':value(row['barcode']),
            'الرقم التسلسلي':value(row['serial_number']),
            'الفئة':value(row['category']),
            'الموقع / الطابق':value(row['location']),
            'الحالة':value(row['status']),
            'المستلم':value(row['assigned_employee']),
          }.entries)
            ListTile(dense:true,title:Text(entry.key),subtitle:SelectableText(entry.value)),
          const Divider(),
          Text('المواصفات الفنية',style:Theme.of(context).textTheme.titleMedium),
          for(final entry in fields.entries.where((entry)=>visibleMetadataKeys.contains(entry.key)))
            ListTile(dense:true,title:Text(entry.value),subtitle:SelectableText(value(meta[entry.key]))),
          if(meta['custom_specs'] is Map && (meta['custom_specs'] as Map).isNotEmpty) ...[
            const Divider(),
            Text('مواصفات مخصصة',style:Theme.of(context).textTheme.titleMedium),
            for(final entry in (meta['custom_specs'] as Map).entries)
              ListTile(dense:true,title:Text(entry.key.toString()),subtitle:SelectableText(value(entry.value))),
          ],
        ],
      ))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق'))],
    ));
  }

  Future<void> _showPhoneDirectoryDetails(Map<String,Object?> entry) async {
    Map<String,dynamic> metadata={};
    try {
      final decoded=jsonDecode(entry['data_json']?.toString()??'{}');
      if(decoded is Map) metadata=Map<String,dynamic>.from(decoded);
    } catch (_) {}
    String value(Object? raw) {
      final text=raw?.toString().trim()??'';
      return text.isEmpty?'—':text;
    }
    final phone=value(entry['phone_number']);
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('بطاقة جهة الاتصال — ${value(entry['employee_name'])}'),
      content:SizedBox(width:460,child:SingleChildScrollView(child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,
        mainAxisSize:MainAxisSize.min,
        children:[
          const Text('بيانات الاتصال',style:TextStyle(fontWeight:FontWeight.bold)),
          const SizedBox(height:8),
          ListTile(
            contentPadding:EdgeInsets.zero,
            leading:const Icon(Icons.person_outline),
            title:const Text('اسم الموظف'),
            subtitle:Text(value(entry['employee_name'])),
          ),
          ListTile(
            contentPadding:EdgeInsets.zero,
            leading:const Icon(Icons.phone_outlined),
            title:const Text('رقم الهاتف'),
            subtitle:SelectableText(phone),
            trailing:const Icon(Icons.contact_phone_outlined),
          ),
          const Divider(),
          const Text('بيانات إضافية',style:TextStyle(fontWeight:FontWeight.bold)),
          for(final item in <String,String>{
            'department':'القسم / الإدارة',
            'job_title':'المسمى الوظيفي',
            'notes':'ملاحظات',
          }.entries)
            ListTile(
              contentPadding:EdgeInsets.zero,
              title:Text(item.value),
              subtitle:Text(value(metadata[item.key])),
            ),
        ],
      ))),
      actions:[
        if(_canWrite)TextButton.icon(
          onPressed:(){Navigator.pop(ctx);_editGeneric('phone_directory',_fieldsFor('phone_directory'),entry);},
          icon:const Icon(Icons.edit_outlined),
          label:const Text('تعديل'),
        ),
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق')),
      ],
    ));
  }


  Future<void> _transferEmployeeDepartment(Map<String,Object?> employee) async {
    if (!_canWrite) { _msg('نقل الموظفين يتطلب صلاحية مدير أو فني.'); return; }
    final departments = await _departments.departments(actorId:widget.user.id,actorUsername:widget.user.username);
    if (!mounted) return;
    if (departments.isEmpty) { _msg('أنشئ الأقسام أولاً قبل تنفيذ النقل.'); return; }
    String? destination;
    final reason = TextEditingController();
    final accepted = await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setLocal)=>AlertDialog(
      title:const Text('نقل الموظف إلى قسم آخر'),
      content:SizedBox(width:440,child:Column(mainAxisSize:MainAxisSize.min,children:[
        ListTile(title:const Text('القسم الحالي'),subtitle:Text(employee['department']?.toString()??'غير محدد')),
        DropdownButtonFormField<String>(
          value:destination,isExpanded:true,
          decoration:InputDecoration(labelText: 'القسم الجديد', hintText: assetFlowFieldHint('القسم الجديد'),border:OutlineInputBorder()),
          items:departments.map((d)=>DropdownMenuItem(value:d['id'].toString(),child:Text(d['name'].toString()))).toList(),
          onChanged:(v)=>setLocal(()=>destination=v),
        ),
        const SizedBox(height:12),
        TextField(controller:reason,minLines:2,maxLines:3,decoration:InputDecoration(labelText: 'سبب النقل', hintText: assetFlowFieldHint('سبب النقل'),border:OutlineInputBorder())),
      ])),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>destination==null||reason.text.trim().isEmpty
          ?ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('حدد القسم الجديد واكتب سبب النقل.')))
          :Navigator.pop(ctx,true),child:const Text('تأكيد النقل')),
      ],
    )));
    if(accepted==true){
      try{
        var centralMessage = '';
        final central = _centralApi;
        if (central != null) {
          await central.transferEmployeeDepartment(
            employeeId: employee['id'].toString(),
            departmentId: destination!,
            reason: reason.text.trim(),
          );
          final sync = await AssetFlowSyncService().synchronize(
            central,
            onlyResources: {'departments', 'employees', 'employee-department-movements'},
          );
          centralMessage = sync.hasFailures
              ? ' نُفذت الحركة مركزياً، لكن تعذرت مزامنة بعض البيانات: ${sync.failures.take(2).join('، ')}'
              : ' وتم تسجيل الحركة نفسها على الجهاز والخادم المركزي.';
        } else {
          await _departments.transferEmployee(
            employeeId:employee['id'].toString(),destinationDepartmentId:destination!,
            actorId:widget.user.id,actorUsername:widget.user.username,reason:reason.text.trim(),
          );
          centralMessage = ' وسُجلت الحركة محلياً.';
        }
        await _reload();
        _msg('تم نقل الموظف وتسجيل الحركة في تاريخه.$centralMessage');
      }catch(e){_msg('تعذر نقل الموظف: $e');}
    }
    reason.dispose();
  }

  Future<void> _manageDepartments() async {
    if (!_admin) { _msg('إنشاء الأقسام متاح لمدير النظام فقط.'); return; }
    final code=TextEditingController(),name=TextEditingController();
    final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('إضافة قسم / إدارة'),
      content:SizedBox(width:420,child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:code,decoration:InputDecoration(labelText: 'رمز القسم', hintText: assetFlowFieldHint('رمز القسم'),border:OutlineInputBorder())),
        const SizedBox(height:10),
        TextField(controller:name,decoration:InputDecoration(labelText: 'اسم القسم', hintText: assetFlowFieldHint('اسم القسم'),border:OutlineInputBorder())),
      ])),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>code.text.trim().isEmpty||name.text.trim().isEmpty
          ?ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content:Text('أدخل الرمز واسم القسم.')))
          :Navigator.pop(ctx,true),child:const Text('حفظ القسم')),
      ],
    ));
    if(accepted==true){
      try{
        final departmentId = _uuid.v4();
        await _departments.createDepartment(
          id: departmentId,
          code: code.text.trim(),
          name: name.text.trim(),
          actorId: widget.user.id,
          actorUsername: widget.user.username,
        );
        var message = 'تم إنشاء القسم محلياً.';
        if (_centralApi != null) {
          try {
            await _centralApi!.create('departments', {
              'id': departmentId,
              'code': code.text.trim(),
              'name': name.text.trim(),
              'is_active': 1,
            });
            message = 'تم إنشاء القسم محلياً وعلى الخادم المركزي.';
          } catch (error) {
            message = 'تم إنشاء القسم محلياً، وتعذرت إضافته مركزياً: $error';
          }
        }
        _msg(message);
      }catch(e){_msg('تعذر إنشاء القسم: $e');}
    }
    code.dispose();name.dispose();
  }

  Future<void> _showEmployeeDetails(Map<String,Object?> employee) async {
    final fullName=employee['full_name']?.toString()??'';
    final employeeId=employee['id']?.toString()??'';
    final departmentMovements=await _departments.employeeHistory(employeeId,actorId:widget.user.id,actorUsername:widget.user.username);
    final assigned=employeeAssignedDevicesForId(_devices,employeeId);
    final employeeMovements=employeeCustodyMovementsForId(_moves,employeeId);
    List<Map<String,Object?>> assignedSerialStock=[];
    String? serialStockReadError;
    if(_canWrite || _admin) {
      try {
        final serialRows=await _inventory.serials(
          actorId:widget.user.id,
          actorUsername:widget.user.username,
        );
        assignedSerialStock=serialRows
          .where((row)=>row['assigned_employee_id']?.toString()==employeeId)
          .toList();
      } catch(error) {
        serialStockReadError=error.toString();
      }
    } else {
      serialStockReadError='لا تملك صلاحية الاطلاع على بيانات المخزون المسلسل.';
    }
    const movementLabels=<String,String>{
      'handover':'تسليم عهدة',
      'return':'إرجاع عهدة',
      'transfer':'نقل عهدة',
      'replacement_return':'إرجاع جهاز مستبدل',
      'replacement_handover':'تسليم جهاز بديل',
    };
    String value(Object? v)=>v?.toString().trim().isNotEmpty==true?v.toString():'—';
    String movementSummary(Map<String,Object?> movement) {
      try {
        final decoded=jsonDecode(movement['data_json']?.toString()??'{}');
        if(decoded is! Map) return '';
        final data=Map<String,dynamic>.from(decoded);
        final parts=<String>[];
        final accessories=data['accessories'];
        if(accessories is List && accessories.isNotEmpty) {
          parts.add('الملحقات: ${accessories.map((item)=>item.toString()).join('، ')}');
        } else if(accessories!=null && accessories.toString().trim().isNotEmpty) {
          parts.add('الملحقات: ${accessories.toString()}');
        }
        if(data['condition']!=null && data['condition'].toString().trim().isNotEmpty) {
          parts.add('الحالة: ${data['condition']}');
        }
        if(data['from']!=null || data['to']!=null) {
          parts.add('من: ${value(data['from'])} ← إلى: ${value(data['to'])}');
        }
        return parts.join(' • ');
      } catch (_) {
        return '';
      }
    }
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('ملف الموظف — $fullName'),
      content:SizedBox(width:620,child:SingleChildScrollView(child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,
        children:[
          for(final entry in <String,String>{
            'الرقم الوظيفي':value(employee['employee_number']),
            'القسم / الإدارة':value(employee['department']),
            'المسمى الوظيفي':value(employee['job_title']),
            'الهاتف':value(employee['phone']),
            'البريد الإلكتروني':value(employee['email']),
            'الحالة':value(employee['status']),
          }.entries)
            ListTile(dense:true,title:Text(entry.key),subtitle:SelectableText(entry.value)),
          if(_canWrite || _admin) Align(alignment:Alignment.centerLeft,child:Wrap(spacing:8,children:[
            if(_canWrite) OutlinedButton.icon(onPressed:()=>_transferEmployeeDepartment(employee),icon:const Icon(Icons.swap_horiz),label:const Text('نقل إلى قسم آخر')),
            if(_admin) OutlinedButton.icon(onPressed:_manageDepartments,icon:const Icon(Icons.domain_add),label:const Text('إدارة الأقسام')),
          ])),
          const Divider(),
          Text('سجل الانتقال بين الأقسام (${departmentMovements.length})',style:Theme.of(context).textTheme.titleMedium),
          if(departmentMovements.isEmpty)
            const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد حركات نقل بين الأقسام مسجلة.')),
          for(final movement in departmentMovements)
            ListTile(
              leading:const Icon(Icons.account_tree_outlined),
              title:Text('${value(movement['from_department'])} ← ${value(movement['to_department'])}'),
              subtitle:Text('تاريخ النفاذ: ${value(movement['effective_date'])} • السبب: ${value(movement['reason'])} • المنفذ: ${value(movement['actor_username'])}'),
              isThreeLine:true,
            ),
          const Divider(),
          Text('الأجهزة المسجلة بعهدته (${assigned.length})',style:Theme.of(context).textTheme.titleMedium),
          const Padding(padding:EdgeInsets.symmetric(horizontal:12,vertical:4),child:Text('يُعرض فقط ما يرتبط بمعرّف الموظف؛ السجلات التاريخية غير المعرّفة لا تُنسب بالاسم منعاً لخلط عهدة موظفين متشابهَي الاسم.')),
          if(assigned.isEmpty) const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد أجهزة مسجلة بعهدة هذا الموظف.')),
          for(final device in assigned)
            ListTile(
              leading:const Icon(Icons.devices_outlined),
              title:Text(value(device['name'])),
              subtitle:Text('رقم الأصل: ${value(device['asset_number'])} • تسلسلي: ${value(device['serial_number'])}'),
              onTap:()=>_showDeviceDetails(device),
            ),
          const Divider(),
          Text('القطع التسلسلية المسندة إليه (${assignedSerialStock.length})',style:Theme.of(context).textTheme.titleMedium),
          if(serialStockReadError!=null)
            Padding(padding:const EdgeInsets.all(12),child:Text('تعذر تحميل القطع المسلسلة: $serialStockReadError')),
          if(serialStockReadError==null && assignedSerialStock.isEmpty)
            const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد قطع مخزنية مسلسلة مسندة لهذا الموظف.')),
          for(final serial in assignedSerialStock)
            ListTile(
              leading:const Icon(Icons.memory_outlined),
              title:Text('${value(serial['item_name'])} — ${value(serial['serial_number'])}'),
              subtitle:Text('الحالة: ${value(serial['status'])} • الجهاز المرتبط: ${value(serial['device_name'])}'),
            ),
          const Divider(),
          Text('سجل حركات العهدة (${employeeMovements.length})',style:Theme.of(context).textTheme.titleMedium),
          const Padding(padding:EdgeInsets.symmetric(horizontal:12,vertical:4),child:Text('تُعرض الحركات التي تحتوي معرّف الموظف الثابت؛ الحركات القديمة التي تحمل الاسم فقط قد لا تظهر هنا.')),
          if(employeeMovements.isEmpty)
            const Padding(padding:EdgeInsets.all(12),child:Text('لا توجد حركات عهدة مسجلة لهذا الموظف.')),
          for(final movement in employeeMovements)
            Builder(builder:(context) {
              final type=movement['type']?.toString()??'';
              final device=_devices.where((item)=>item['id']?.toString()==movement['device_id']?.toString()).firstOrNull;
              final summary=movementSummary(movement);
              return ListTile(
                leading:const Icon(Icons.swap_horiz),
                title:Text(movementLabels[type]??(type.isEmpty?'حركة عهدة':type)),
                subtitle:Text([
                  'التاريخ: ${value(movement['date'])}',
                  'رقم المحضر: ${value(movement['reference_number'])}',
                  'الأصل: ${device==null?value(movement['device_id']):'${value(device['name'])} — ${value(device['asset_number'])}'}',
                  if(summary.isNotEmpty) summary,
                ].join(' • ')),
                isThreeLine:true,
              );
            }),
        ],
      ))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق'))],
    ));
  }

  Future<void> _editGeneric(String table, Map<String,String> labels, [Map<String,Object?>? row]) async {
    if (table == 'movements') { _msg('سجل الحركات للقراءة فقط ويُنشأ من عمليات العهدة.'); return; }
    if (!_canWrite) { _msg('لا تملك صلاحية تعديل السجلات.'); return; }
    Map<String,dynamic> existingMetadata={};
    if(table=='phone_directory'){
      try{
        final decoded=jsonDecode(row?['data_json']?.toString()??'{}');
        if(decoded is Map)existingMetadata=Map<String,dynamic>.from(decoded);
      }catch(_){}
    }
    var departmentRows=<Map<String,Object?>>[];
    String? selectedDepartmentId;
    if(table=='employees' && row==null){
      try{
        departmentRows=await _departments.departments(
          actorId:widget.user.id,
          actorUsername:widget.user.username,
        );
      }catch(error){
        _msg('تعذر تحميل قائمة الأقسام: $error');
        return;
      }
    }
    final fields = <String,TextEditingController>{
      for (final entry in labels.entries)
        entry.key: TextEditingController(text: row?[entry.key]?.toString() ?? existingMetadata[entry.key]?.toString() ?? (entry.key == 'status' ? (table == 'pending_requests' ? 'pending' : 'active') : '')),
    };
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(table == 'employees' ? (row == null ? 'إضافة موظف' : 'تعديل بيانات الموظف') : (row == null ? 'إضافة سجل' : 'تعديل سجل')),
      content:SizedBox(
        width:460,
        child:Form(
          key:form,
          child:SingleChildScrollView(
            child:Column(
              mainAxisSize:MainAxisSize.min,
              children:fields.entries.map((e)=>Padding(
                padding:const EdgeInsets.only(bottom:10),
                child:e.key=='device_id'
                    ? DropdownButtonFormField<String>(
                        value:_devices.any((device)=>device['id']?.toString()==e.value.text)
                            ? e.value.text
                            : null,
                        decoration:InputDecoration(labelText: labels[e.key], hintText: assetFlowFieldHint(labels[e.key]),border:const OutlineInputBorder()),
                        items:_devices.map((device)=>DropdownMenuItem<String>(
                          value:device['id'].toString(),
                          child:Text(
                            '${device['name'] ?? 'جهاز'} • ${device['asset_number'] ?? device['id']}',
                            overflow:TextOverflow.ellipsis,
                          ),
                        )).toList(),
                        onChanged:(value)=>e.value.text=value??'',
                        validator:(value)=>(value?.isEmpty??true)?'يرجى اختيار الجهاز':null,
                      )
                    : (table=='employees' && e.key=='department' && row==null)
                        ? DropdownButtonFormField<String?>(
                            value:selectedDepartmentId,
                            isExpanded:true,
                            decoration:InputDecoration(
                              labelText: labels[e.key], hintText: assetFlowFieldHint(labels[e.key]),
                              border:const OutlineInputBorder(),
                              helperText:'اختر القسم من السجل المعتمد؛ يمكن تركه دون قسم.',
                            ),
                            items:[
                              const DropdownMenuItem<String?>(
                                value:null,
                                child:Text('بدون قسم'),
                              ),
                              ...departmentRows.map((department)=>DropdownMenuItem<String?>(
                                value:department['id'].toString(),
                                child:Text(
                                  '${department['name']} • ${department['code']}',
                                  overflow:TextOverflow.ellipsis,
                                ),
                              )),
                            ],
                            onChanged:(value){
                              selectedDepartmentId=value;
                              final selected=departmentRows.where((d)=>d['id']?.toString()==value).toList();
                              e.value.text=selected.isEmpty?'':selected.first['name'].toString();
                            },
                          )
                        : (table=='telecom_networks' && e.key=='type')
                            ? CatalogAutocompleteField(
                                controller:e.value,
                                catalogKey:'network_types',
                                suggestions:AssetFlowFieldOptions.networkTypes,
                                decoration:InputDecoration(labelText:labels[e.key],hintText:'اختر نوع الشبكة أو اكتب نوعاً جديداً',border:const OutlineInputBorder()),
                                validator:(v)=>(v?.trim().isEmpty??true)?'هذا الحقل مطلوب':null,
                              )
                            : TextFormField(
                                controller:e.value,
                                readOnly:table=='employees' && e.key=='department' && row!=null,
                                enabled:!(table=='employees' && e.key=='department' && row!=null),
                                keyboardType:e.key=='ports_count'?TextInputType.number:TextInputType.text,
                                textInputAction:TextInputAction.next,
                                decoration:InputDecoration(labelText: labels[e.key], hintText: assetFlowFieldHint(labels[e.key]),border:const OutlineInputBorder()),
                                validator:(v){
                                  if(table=='employees' && e.key=='department')return null;
                                  return (v?.trim().isEmpty??true)?'هذا الحقل مطلوب':null;
                                },
                              ),
              )).toList(),
            ),
          ),
        ),
      ),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(ctx,true);},child:const Text('حفظ'))],
    ));
    if(ok==true){
      try{
        final Map<String,Object?> values=table=='phone_directory'
            ? <String,Object?>{
                'employee_name':fields['employee_name']!.text.trim(),
                'phone_number':fields['phone_number']!.text.trim(),
                'data_json':jsonEncode({
                  ...existingMetadata,
                  for(final key in ['department','job_title','notes'])
                    key:(fields[key]?.text.trim().isEmpty??true)?null:fields[key]!.text.trim(),
                  'origin':existingMetadata['origin']??'windows_local',
                }),
              }
            : <String,Object?>{
                for(final e in fields.entries)e.key:e.key=='ports_count'?(int.tryParse(e.value.text.trim())??0):e.value.text.trim(),
                if(table=='employees' && row==null)'department_id':selectedDepartmentId,
                'data_json':jsonEncode({'origin':'windows_local'}),
              };
        await _repo.save(table,id:row?['id']?.toString()??_uuid.v4(),actorId:widget.user.id,actorUsername:widget.user.username,values:values);
        if(table=='telecom_networks'){
          await LocalFieldCatalogService().remember('network_types',fields['type']?.text);
        }
        final resources = _centralResourcesForTable(table);
        final synced = resources.isEmpty ? false : await _syncCentralResources(resources);
        if (_centralApi != null && resources.isNotEmpty && synced) {
          _msg(table == 'employees' ? 'تم حفظ بيانات الموظف ومزامنتها مركزياً.' : 'تم حفظ السجل ومزامنته مركزياً.');
        } else {
          _msg(table == 'employees' ? 'تم حفظ بيانات الموظف محلياً.' : 'تم حفظ السجل محلياً.');
        }
        await _reload();
      }catch(e){_msg('تعذر الحفظ: $e');}
    }
    for(final controller in fields.values){controller.dispose();}
  }
  Future<void> _deleteGeneric(String table, Map<String,Object?> row) async {
    if (table == 'movements') { _msg('لا يمكن حذف سجل حركة مرتبط بتاريخ العهدة.'); return; }
    final central = _centralApi;
    if (central != null) {
      if (!_canWrite) { _msg('لا تملك صلاحية طلب حذف السجلات.'); return; }
      try {
        await _submitApprovalRequest(
          table: table,
          action: 'delete',
          entityId: row['id'].toString(),
          details: 'طلب حذف سجل من نوع ' + table,
        );
        await _reload();
        _msg('أُرسل طلب الحذف إلى قائمة الموافقات؛ لن يُحذف السجل قبل اعتماده.');
      } catch (error) {
        _msg('تعذر إرسال طلب الحذف: $error');
      }
      return;
    }
    if (!_canWrite) { _msg('لا تملك صلاحية حذف السجلات.'); return; }
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('تأكيد الحذف'),content:Text(table == 'network_switches' ? 'سيُحذف السويتش وسجل منافذه الفارغة. يجب إلغاء ربط جميع الأجهزة أولاً.' : 'هل تريد حذف هذا السجل؟'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حذف'))],
    ));
    if(yes!=true)return;
    try{
      if(table=='network_switches') {
        await _network.deleteSwitch(switchId:row['id'].toString(),actorId:widget.user.id,username:widget.user.username);
      } else {
        await _repo.delete(table,id:row['id'].toString(),actorId:widget.user.id,actorUsername:widget.user.username);
      }
      await _reload();_msg('تم الحذف.');
    }
    catch(e){_msg('تعذر الحذف: $e');}
  }

  Future<void> _deleteDevice(Map<String,Object?> row) async {
    final central = _centralApi;
    if (central != null) {
      if (!_canWrite) { _msg('لا تملك صلاحية طلب حذف الأصول.'); return; }
      try {
        await _submitApprovalRequest(
          table: 'devices',
          action: 'delete',
          entityId: row['id'].toString(),
          details: 'طلب إخراج أصل من السجل',
        );
        await _reload();
        _msg('أُرسل طلب حذف الأصل إلى قائمة الموافقات؛ سيتحقق الخادم من العهدة والروابط قبل التنفيذ.');
      } catch (error) {
        _msg('تعذر إرسال طلب حذف الأصل: $error');
      }
      return;
    }
    if (!_canWrite) { _msg('لا تملك صلاحية حذف الأصول.'); return; }
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('حذف الأصل'),content:Text('هل تريد حذف ${row['name']}؟'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حذف'))]));
    if(yes!=true)return;
    try{await _repo.delete('devices',id:row['id'].toString(),actorId:widget.user.id,actorUsername:widget.user.username);await _reload();_msg('تم الحذف.');}catch(e){_msg('تعذر الحذف: $e');}
  }
  @override
  Widget build(BuildContext context) {
    final tabs = localWorkspaceTabsForRole(widget.user.role);
    return Directionality(textDirection:TextDirection.rtl,child:Scaffold(
      appBar:AppBar(title:const Text('نظام إدارة الأصول والعهدة'),actions:[
        if (_centralSyncing)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: _centralSyncProgress))),
          ),
        if (_centralApi != null)
          IconButton(
            onPressed: _centralSyncing ? null : _syncWithCentralServer,
            tooltip: _centralSyncing ? (_centralSyncProgress ?? 'المزامنة جارية') : 'مزامنة مع الخادم المركزي',
            icon: const Icon(Icons.sync),
          ),
        if(widget.user.role=='viewer')IconButton(onPressed:_requestNewRecord,tooltip:'طلب إضافة سجل للموافقة',icon:const Icon(Icons.post_add_outlined)),
        IconButton(onPressed:_reload,tooltip:'تحديث',icon:const Icon(Icons.refresh)),
        PopupMenuButton<String>(onSelected:(v)async{
          if(v=='centralConnect') await _connectToCentralServer();
          if(v=='centralSync') await _syncWithCentralServer();
          if(v=='centralDisconnect') await _disconnectCentralServer();
          if(v=='logout')await _logout();
          if(v=='password')await _changePassword();
          if(v=='recovery')await _setBackupPassword();
          if(v=='backup'){
            final password = await _backupPasswordDialog(confirm: true);
            if(password == null)return;
            try {
              final path = await _backup.exportDatabase(password: password, actorId: widget.user.id, actorUsername: widget.user.username);
              if(path != null) _msg('تم حفظ النسخة الاحتياطية المشفرة: $path');
            } catch(e) {
              _msg('فشل النسخ الاحتياطي: $e');
            }
          }
          if(v=='restore'){
            final confirmed=await showDialog<bool>(
              context:context,
              builder:(ctx)=>AlertDialog(
                title:const Text('تأكيد استعادة النسخة'),
                content:const Text('ستستبدل هذه العملية قاعدة البيانات الحالية وجميع المرفقات بالبيانات الموجودة في النسخة المختارة. أنشئ نسخة احتياطية من بياناتك الحالية أولاً إذا كنت تحتاج إليها.'),
                actions:[
                  TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
                  FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('متابعة الاستعادة')),
                ],
              ),
            );
            if(confirmed!=true)return;
            final password = await _backupPasswordDialog(confirm: false);
            if(password == null)return;
            try{
              final restored=await _backup.restoreDatabase(password: password, actorId: widget.user.id, actorUsername: widget.user.username);
              if(restored&&mounted){
                await showDialog<void>(
                  context:context,
                  builder:(ctx)=>AlertDialog(
                    title:const Text('اكتملت الاستعادة'),
                    content:const Text('تمت استعادة البيانات. سيتم تسجيل خروجك الآن؛ سجّل الدخول باستخدام حساب موجود في النسخة المستعادة.'),
                    actions:[FilledButton(onPressed:()=>Navigator.pop(ctx),child:const Text('موافق'))],
                  ),
                );
                widget.onLogout();
              }
            }catch(e){_msg('فشلت الاستعادة: $e');}
          }
        },itemBuilder:(_)=>[
          PopupMenuItem(enabled:false,child:Text('${widget.user.displayName} — ${widget.user.username}')),
          const PopupMenuItem(value:'centralConnect',child:Text('ربط أو تغيير الخادم المركزي')),
          if (_centralApi != null) const PopupMenuItem(value:'centralSync',child:Text('مزامنة البيانات مع الخادم')),
          if (_centralApi != null) const PopupMenuItem(value:'centralDisconnect',child:Text('فصل الخادم المركزي')),
          const PopupMenuItem(value:'password',child:Text('تغيير كلمة المرور')),
          if(_admin)const PopupMenuItem(value:'recovery',child:Text('إعداد كلمة المرور الاحتياطية')),
          if(_admin)const PopupMenuItem(value:'backup',child:Text('نسخ احتياطي محلي')),
          if(_admin)const PopupMenuItem(value:'restore',child:Text('استعادة نسخة محلية')),
          const PopupMenuItem(value:'logout',child:Text('تسجيل الخروج')),
        ]),
      ]),
      body:Row(children:[
        SizedBox(
          width:220,
          child:Material(
            color:Theme.of(context).colorScheme.surface,
            child:Column(children:[
              Padding(
                padding:const EdgeInsets.fromLTRB(12,12,12,8),
                child:Row(children:[
                  Icon(Icons.menu_open,color:Theme.of(context).colorScheme.primary),
                  const SizedBox(width:8),
                  const Expanded(child:Text('القائمة الرئيسية',style:TextStyle(fontWeight:FontWeight.bold))),
                ]),
              ),
              const Divider(height:1),
              Expanded(
                child:Scrollbar(
                  thumbVisibility:true,
                  child:ListView.builder(
                    primary:false,
                    padding:const EdgeInsets.symmetric(vertical:8,horizontal:8),
                    itemCount:tabs.length,
                    itemBuilder:(context,index){
                      final item=tabs[index];
                      final selected=_tab==index;
                      return Padding(
                        padding:const EdgeInsets.symmetric(vertical:2),
                        child:Material(
                          color:selected
                              ?Theme.of(context).colorScheme.secondaryContainer
                              :Colors.transparent,
                          borderRadius:BorderRadius.circular(10),
                          child:ListTile(
                            dense:true,
                            visualDensity:const VisualDensity(vertical:1),
                            shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),
                            selected:selected,
                            leading:Icon(item.icon,color:selected
                                ?Theme.of(context).colorScheme.onSecondaryContainer
                                :Theme.of(context).colorScheme.onSurfaceVariant),
                            title:Text(
                              item.title,
                              maxLines:1,
                              overflow:TextOverflow.ellipsis,
                              style:TextStyle(
                                fontWeight:selected?FontWeight.w700:FontWeight.w500,
                                color:selected?Theme.of(context).colorScheme.onSecondaryContainer:null,
                              ),
                            ),
                            onTap:()=>setState(()=>_tab=index),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const Divider(height:1),
              Padding(
                padding:const EdgeInsets.all(8),
                child:Text(
                  'نسخة محلية — SQLite',
                  style:Theme.of(context).textTheme.labelSmall,
                  textAlign:TextAlign.center,
                ),
              ),
            ]),
          ),
        ),
        const VerticalDivider(width:1),
        Expanded(child:_loading?const Center(child:CircularProgressIndicator()):_error!=null?Center(child:Text('خطأ: $_error')):_body(tabs.length)),
      ]),
      floatingActionButton:_canWrite&&((_tab>=1&&_tab<=7&&_tab!=3&&_tab!=4)||_tab==tabs.length-2)?FloatingActionButton.extended(
        onPressed:(){
          if(_tab==tabs.length-2){
            _editGeneric('employees',_fieldsFor('employees'));
            return;
          }
          switch(_tab){
            case 1:_editDevice();break;
            case 2:_editGeneric('custody_cards',_fieldsFor('custody_cards'));break;
            case 4:_editGeneric('maintenance_tickets',_fieldsFor('maintenance_tickets'));break;
            case 5:_editGeneric('phone_directory',_fieldsFor('phone_directory'));break;
            case 6:_editGeneric('telecom_networks',_fieldsFor('telecom_networks'));break;
            case 7:_editGeneric('network_switches',_fieldsFor('network_switches'));break;
          }
        },
        icon:const Icon(Icons.add),label:Text(_tab==tabs.length-2?'إضافة موظف':'إضافة سجل')):null,
    ));
  }
  Widget _body(int tabCount) {
    if(_tab==0)return ListView(padding:const EdgeInsets.all(24),children:[
      Text('مرحباً ${widget.user.displayName}',style:Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height:8),const Text('نسخة محلية بالكامل. البيانات تحفظ على هذا الكمبيوتر ولا يتطلب تشغيلها اتصالاً بالإنترنت.'),
      const SizedBox(height:20),Wrap(spacing:12,runSpacing:12,children:[
        _stat('الأصول',_devices.length,Icons.devices),_stat('العهد',_cards.length,Icons.assignment_ind),_stat('الحركات',_moves.length,Icons.swap_horiz),_stat('الصيانة',_tickets.length,Icons.build),
      ]),
      const SizedBox(height:20),
      Text('اختصارات الوصول السريع',style:Theme.of(context).textTheme.titleLarge),
      const SizedBox(height:10),
      Wrap(spacing:10,runSpacing:10,children:[
        for(final shortcut in <({String title,IconData icon,int index})>[
          (title:'الأصول والأجهزة',icon:Icons.devices_outlined,index:1),
          (title:'العهد',icon:Icons.assignment_ind_outlined,index:2),
          (title:'الصيانة',icon:Icons.build_outlined,index:4),
          (title:'دليل الهواتف',icon:Icons.contact_phone_outlined,index:5),
          (title:'الشبكات',icon:Icons.settings_input_antenna,index:6),
          (title:'السويتشات',icon:Icons.settings_ethernet,index:7),
          (title:'منافذ السويتشات',icon:Icons.cable_outlined,index:8),
          (title:'إدارة العهدة',icon:Icons.assignment_turned_in_outlined,index:9),
          (title:'التقارير',icon:Icons.assessment_outlined,index:10),
          (title:'خريطة الشبكة',icon:Icons.account_tree_outlined,index:11),
          (title:'دليل الموظفين',icon:Icons.badge_outlined,index:tabCount-2),
        ])
          SizedBox(width:190,child:Card(child:InkWell(
            borderRadius:BorderRadius.circular(12),
            onTap:()=>setState(()=>_tab=shortcut.index),
            child:Padding(padding:const EdgeInsets.all(14),child:Row(children:[
              Icon(shortcut.icon),
              const SizedBox(width:10),
              Expanded(child:Text(shortcut.title)),
              const Icon(Icons.arrow_forward_ios,size:14),
            ])),
          ))),
      ]),
      const SizedBox(height:24),const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('حقوق النشر والنسخ © 2026 إبراهيم زينب\nوزارة الطوارئ وإدارة الكوارث — المركز الوطني للأرصاد الجوية — دائرة الاتصالات وتقانة المعلومات\nذكر الجهات للتعريف فقط ولا يعني اعتماداً رسمياً.'))),
    ]);
    if(_tab==1)return _list('الأصول والأجهزة',_devices,table:'devices',editable:true);
    if(_tab==2)return _list('العهد',_cards,table:'custody_cards',editable:true);
    if(_tab==3)return _list('الحركات',_moves,table:'movements',editable:false);
    if(_tab==4)return LocalMaintenanceScreen(user:widget.user, centralApi:_centralApi);
    if(_tab==5)return _list('دليل الهواتف',_phones,table:'phone_directory',editable:true);
    if(_tab==6)return _list('الشبكات',_networks,table:'telecom_networks',editable:true);
    if(_tab==7)return _list('السويتشات',_switches,table:'network_switches',editable:true);
    if(_tab==8)return LocalNetworkPortsScreen(user:widget.user);
    if(_tab==9)return LocalCustodyScreen(user:widget.user, centralApi:_centralApi);
    if(_tab==10)return LocalReportsScreen(user:widget.user, centralApi:_centralApi);
    if(_tab==11)return LocalNetworkMapScreen(user:widget.user);
    if(_tab==12)return LocalNetworkInfrastructureScreen(user:widget.user, centralApi:_centralApi);
    if(_admin&&_tab==13)return _list('سجل التدقيق',_auditLogs,table:'audit_logs');
    if(_admin&&_tab==14)return _list('طلبات الموافقة',_requests,table:'pending_requests');
    if(_admin&&_tab==15)return LocalUserAdministrationScreen(administrator:widget.user, centralApi:_centralApi);
    if(_canWrite&&_tab==(_admin?16:13))return LocalAssetComponentsScreen(user:widget.user, centralApi:_centralApi);
    if(_canWrite&&_tab==(_admin?17:14))return LocalInventoryScreen(user:widget.user, centralApi:_centralApi);
    if(_admin&&_tab==18)return LocalSettingsScreen(user:widget.user);
    if(_tab==tabCount-2)return _list('دليل الموظفين',_employees,table:'employees',editable:true);
    if(_tab==tabCount-1)return const LocalHelpScreen();
    return const Center(child:Text('القسم غير متاح'));
  }
  Map<String,String> _fieldsFor(String table){
    switch(table){
      case 'employees':return {'employee_number':'الرقم الوظيفي','full_name':'اسم الموظف','department':'القسم / الإدارة','job_title':'المسمى الوظيفي','phone':'رقم الهاتف','email':'البريد الإلكتروني','status':'الحالة'};
      case 'custody_cards':return {'card_number':'رقم بطاقة العهدة','employee_name':'اسم الموظف','status':'الحالة'};
      case 'movements':return {
        'reference_number':'رقم الحركة',
        'type':'نوع الحركة',
        'device_id':'معرّف الجهاز المرتبط',
        'date':'التاريخ',
      };
      case 'maintenance_tickets':return {
        'ticket_number':'رقم طلب الصيانة',
        'device_id':'معرّف الجهاز المرتبط',
        'status':'الحالة',
        'report_date':'تاريخ البلاغ',
      };
      case 'phone_directory':return {'employee_name':'اسم الموظف','phone_number':'رقم الهاتف','department':'القسم / الإدارة','job_title':'المسمى الوظيفي','notes':'ملاحظات'};
      case 'telecom_networks':return {'name':'اسم الشبكة','type':'نوع الاتصال'};
      case 'network_switches':return {'switch_number':'رقم السويتش','name':'اسم السويتش','ports_count':'عدد المنافذ'};
      default:return {'request_type':'نوع الطلب','entity_type':'نوع السجل','entity_id':'معرّف السجل','requested_by':'مقدم الطلب','status':'الحالة'};
    }
  }
  Widget _stat(String label,int count,IconData icon)=>SizedBox(width:210,child:Card(child:Padding(padding:const EdgeInsets.all(18),child:Row(children:[Icon(icon,size:30),const SizedBox(width:12),Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$count',style:Theme.of(context).textTheme.headlineMedium),Text(label)])]))));
  void _onDeviceSearchSubmitted(String rawCode) {
    final matches = findDeviceRowsByScannedIdentifier(_devices, rawCode);
    if (rawCode.trim().isEmpty) return;

    if (matches.length == 1) {
      final device = matches.single;
      _msg(
        'تم العثور على الأصل: ${device['name'] ?? 'جهاز'}'
        ' • رقم الأصل: ${device['asset_number'] ?? 'غير محدد'}',
      );
      return;
    }
    if (matches.length > 1) {
      _msg('الرمز مطابق لأكثر من أصل. راجع أرقام الباركود والأصول لمنع الالتباس.');
      return;
    }
    _msg('لم يُعثر على تطابق دقيق؛ تحقق من الرمز أو استخدم البحث النصي.');
  }

  Future<void> _scanWithCamera() async {
    var detected = false;
    final code = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => Dialog(
        child: SizedBox(
          width: 560,
          height: 500,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    const Expanded(child: Text('مسح باركود الأصل بالكاميرا', style: TextStyle(fontWeight: FontWeight.bold))),
                    IconButton(onPressed: () => Navigator.pop(dialogContext), icon: const Icon(Icons.close)),
                  ],
                ),
              ),
              Expanded(
                child: MobileScanner(
                  onDetect: (capture) {
                    if (detected) return;
                    for (final barcode in capture.barcodes) {
                      final value = barcode.rawValue?.trim();
                      if (value != null && value.isNotEmpty) {
                        detected = true;
                        Navigator.of(dialogContext).pop(value);
                        break;
                      }
                    }
                  },
                ),
              ),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('وجّه الكاميرا نحو باركود أو رمز QR الخاص بالأصل.'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    _deviceSearchController.text = code.trim();
    _deviceSearchController.selection = TextSelection.collapsed(offset: code.trim().length);
    _onDeviceSearchSubmitted(code);
  }

  String _deviceDisplay(Object? id) {
    for (final device in _devices) {
      if (device['id']?.toString() == id?.toString()) {
        final name = device['name']?.toString() ?? 'جهاز';
        final number = device['asset_number']?.toString().trim() ?? '';
        return number.isEmpty ? name : '$name — $number';
      }
    }
    return id == null ? 'جهاز غير محدد' : 'جهاز غير موجود ($id)';
  }

  Widget _list(String title,List<Map<String,Object?>> rows,{required String table,bool editable=false}) {
    final searchController = table == 'devices'
        ? _deviceSearchController
        : table == 'employees'
            ? _employeeSearchController
            : table == 'phone_directory'
                ? _phoneSearchController
                : null;
    final query = searchController?.text.trim().toLowerCase() ?? '';
    final visibleRows = query.isEmpty ? rows : rows.where((row) {
      final List<Object?> fields;
      if (table == 'employees') {
        fields = [
          row['employee_number'], row['full_name'], row['department'],
          row['job_title'], row['phone'], row['email'], row['status'],
        ];
      } else if (table == 'phone_directory') {
        Map<String,dynamic> metadata={};
        try{
          final decoded=jsonDecode(row['data_json']?.toString()??'{}');
          if(decoded is Map)metadata=Map<String,dynamic>.from(decoded);
        }catch(_){}
        fields = [
          row['employee_name'], row['phone_number'], metadata['department'],
          metadata['job_title'], metadata['notes'],
        ];
      } else {
        fields = [
          row['name'], row['asset_number'], row['barcode'], row['serial_number'],
          row['category'], row['location'], row['assigned_employee'], row['status'],
        ];
      }
      return fields.any((value) =>
          value?.toString().toLowerCase().contains(query) ?? false);
    }).toList();
    return Column(children:[
    Padding(padding:const EdgeInsets.fromLTRB(20,20,20,12),child:Row(children:[Expanded(child:Text(title,style:Theme.of(context).textTheme.headlineSmall)),if(editable)Text('${rows.length} سجل')])),
    if (table == 'employees' || table == 'phone_directory')
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: TextField(
          controller: searchController,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: table == 'employees'
                ? 'بحث بالاسم أو الرقم الوظيفي أو القسم أو الهاتف'
                : 'بحث بالاسم أو رقم الهاتف أو القسم',
            hintText: table == 'employees'
                ? 'اكتب اسم الموظف أو رقمه أو اسم القسم أو هاتفه'
                : 'اكتب اسم الشخص أو رقم هاتفه أو القسم',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(
              tooltip: 'مسح البحث',
              onPressed: () => setState(() => searchController?.clear()),
              icon: const Icon(Icons.clear),
            ),
            border: const OutlineInputBorder(),
          ),
        ),
      ),
    if(table=='devices')
      Padding(
        padding: const EdgeInsets.fromLTRB(20,0,20,12),
        child: Row(children:[
          Expanded(child:TextField(
            controller:_deviceSearchController,
            focusNode:_deviceSearchFocus,
            textInputAction:TextInputAction.search,
            onChanged:(_)=>setState((){}),
            onSubmitted:_onDeviceSearchSubmitted,
            decoration:InputDecoration(
              labelText:'بحث أو مسح باركود الأصل',
              hintText:'امسح الرمز بقارئ USB أو اكتب الاسم / الرقم التسلسلي',
              prefixIcon:const Icon(Icons.qr_code_scanner),
              suffixIcon:IconButton(
                tooltip:'مسح البحث',
                onPressed:()=>setState(()=>_deviceSearchController.clear()),
                icon:const Icon(Icons.clear),
              ),
              border:const OutlineInputBorder(),
            ),
          )),
          const SizedBox(width:8),
          IconButton.filledTonal(
            tooltip:'تفعيل حقل قارئ الباركود USB',
            onPressed:()=>_deviceSearchFocus.requestFocus(),
            icon:const Icon(Icons.center_focus_strong),
          ),
          if (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)
            IconButton.filledTonal(
              tooltip: 'المسح بالكاميرا',
              onPressed: _scanWithCamera,
              icon: const Icon(Icons.photo_camera_outlined),
            ),
        ]),
      ),
    Expanded(child:visibleRows.isEmpty?Center(child:Text(query.isEmpty?'لا توجد سجلات بعد.':table=='devices'?'لا توجد أصول تطابق البحث أو الباركود.':'لا توجد سجلات تطابق البحث.')):ListView.separated(itemCount:visibleRows.length,separatorBuilder:(_,__)=>const Divider(height:1),itemBuilder:(_,i){
      final r=visibleRows[i];
      final name=table=='pending_requests'?'${r['request_type']??'طلب'} — ${r['entity_type']??'سجل'}':r['name']??r['employee_name']??r['reference_number']??r['ticket_number']??r['action']??'سجل';
      final detail=(table=='audit_logs'?[r['username'],r['entity_type'],r['entity_id'],r['created_at']]:table=='pending_requests'?[r['status'],r['requested_by'],r['entity_id'],r['created_at']]:table=='employees'?[r['employee_number'],r['department'],r['job_title'],r['phone'],r['status']]:table=='movements'?[r['type'],_deviceDisplay(r['device_id']),r['date']]:table=='maintenance_tickets'?[r['ticket_number'],r['status'],_deviceDisplay(r['device_id']),r['report_date']]:table=='phone_directory'?[
        r['phone_number'],
        (() {
          try {
            final decoded=jsonDecode(r['data_json']?.toString()??'{}');
            if(decoded is Map){
              final metadata=Map<String,dynamic>.from(decoded);
              return [metadata['department'],metadata['job_title']].where((v)=>v!=null&&v.toString().trim().isNotEmpty).join(' • ');
            }
          } catch (_) {}
          return '';
        })(),
      ]:table=='telecom_networks'?[r['type']]:table=='network_switches'?[r['switch_number'],'${r['ports_count']??0} منفذ']:table=='custody_cards'?[r['card_number'],r['status']]:[r['asset_number'],r['barcode'],r['location'],r['status']]).where((v)=>v!=null&&v.toString().isNotEmpty).join(' • ');
      return ListTile(
        onTap:table=='devices'?()=>_showDeviceDetails(r):table=='employees'?()=>_showEmployeeDetails(r):table=='phone_directory'?()=>_showPhoneDirectoryDetails(r):null,
        leading:const CircleAvatar(child:Icon(Icons.inventory_2_outlined)),
        title:Text(name.toString()),
        subtitle:detail.isEmpty?null:Text(detail),
        trailing:(editable&&(_canWrite||widget.user.role=='viewer'))||(table=='pending_requests'&&_admin&&r['status']=='pending')?PopupMenuButton<String>(onSelected:(v)async{
          if(v=='edit_request')_requestRecordAction(table,r,'upsert');
          if(v=='delete_request')_requestRecordAction(table,r,'delete');
          if(v=='edit'&&_canWrite){if(table=='devices')_editDevice(r);else _editGeneric(table,_fieldsFor(table),r);}
          if(v=='delete'&&_canWrite){if(table=='devices')_deleteDevice(r);else _deleteGeneric(table,r);}
          if(v=='attach'&&table=='devices'&&_canWrite){
            try{final added=await _attachments.addFiles(entityType:'device',entityId:r['id'].toString(),actorId:widget.user.id,actorUsername:widget.user.username);if(_centralApi!=null){await _uploadDeviceAttachments(added,r['id'].toString());}else{_msg('تم حفظ ${added.length} مرفق محلياً.');}}
            catch(e){_msg('تعذرت إضافة المرفق: $e');}
          }
          if((v=='approve'||v=='reject')&&table=='pending_requests'){
            var reason='';
            if(v=='approve'){
              final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
                title:const Text('مراجعة وتنفيذ طلب التعديل'),
                content:SizedBox(width:520,child:SingleChildScrollView(child:SelectableText(_approvalPreview(r)))),
                actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('اعتماد وتنفيذ'))],
              ));
              if(accepted!=true)return;
            } else {
              final controller=TextEditingController();
              final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
                title:const Text('رفض طلب الموافقة'),
                content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  SelectableText(_approvalPreview(r)),
                  const SizedBox(height:12),
                  TextField(controller:controller,maxLines:3,decoration:InputDecoration(labelText: 'سبب الرفض', hintText: assetFlowFieldHint('سبب الرفض'),border:OutlineInputBorder())),
                ]),
                actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأكيد الرفض'))],
              ));
              reason=controller.text.trim();controller.dispose();if(accepted!=true)return;
            }
            try{
              final central = _centralApi;
              if (central != null) {
                await central.reviewApproval(
                  r['id'].toString(),
                  decision: v == 'approve' ? 'approved' : 'rejected',
                  reason: reason,
                );
                if (v == 'approve') {
                  final resources = _centralResourcesForTable(
                    r['entity_type']?.toString() ?? '',
                  );
                  if (resources.isNotEmpty) {
                    await AssetFlowSyncService().synchronize(
                      central,
                      onlyResources: resources,
                    );
                  }
                }
              } else {
                await _approvals.review(
                  requestId: r['id'].toString(),
                  administratorId: widget.user.id,
                  administratorUsername: widget.user.username,
                  approve: v == 'approve',
                  reason: reason,
                );
              }
              _msg(v=='approve'
                  ? (central != null ? 'تم اعتماد الطلب وتنفيذ التعديل على الخادم المركزي.' : 'تم اعتماد الطلب وتنفيذ التعديل محلياً.')
                  : 'تم رفض الطلب.');
              await _reload();
            }catch(e){_msg('تعذرت مراجعة الطلب: $e');}
          }
          if(v=='view_attach'&&table=='devices'){
            try{
              final items=await _loadDeviceAttachments(r['id'].toString());
              if(!mounted)return;
              showDialog(context:context,builder:(ctx)=>AlertDialog(
                title:Text('مرفقات الأصل — ${r['name']??r['asset_number']??''}'),
                content:SizedBox(width:460,child:items.isEmpty
                  ?const Text('لا توجد مرفقات لهذا الأصل.')
                  :SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:items.map((a)=>ListTile(
                    leading:const Icon(Icons.attach_file),
                    title:Text(a.originalName),
                    subtitle:Text('${a.sizeBytes} bytes'),
                    trailing:widget.user.role=='viewer'?null:IconButton(
                      tooltip:'حذف المرفق',
                      icon:const Icon(Icons.delete_outline),
                      onPressed:()async{
                        try{
                          // Persist the local deletion tombstone first so an
                          // offline or interrupted request can be replayed.
                          await _attachments.delete(
                            a.id,
                            actorId: widget.user.id,
                            actorUsername: widget.user.username,
                          );
                          var queuedForSync = _centralApi == null;
                          final central = _centralApi;
                          if (central != null) {
                            try {
                              await central.deleteAttachment(a.id);
                            } on AssetFlowApiException catch (error) {
                              if (error.statusCode != 404) queuedForSync = true;
                            } catch (_) {
                              queuedForSync = true;
                            }
                          }
                          if(ctx.mounted)Navigator.pop(ctx);
                          _msg(
                            queuedForSync
                                ? 'حُذف المرفق محلياً، وحُفظ طلب الحذف لإرساله عند عودة الاتصال.'
                                : 'تم حذف المرفق محلياً ومركزياً.',
                          );
                        }catch(error){_msg('تعذر حذف المرفق محلياً: $error');}
                      },
                    ),
                  )).toList())),
                ),
                actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق'))],
              ));
            }catch(e){_msg('تعذر عرض المرفقات: $e');}
          }
        },itemBuilder:(_)=>[
          if(table=='pending_requests'&&_admin&&r['status']=='pending')const PopupMenuItem(value:'approve',child:Text('اعتماد وتنفيذ')),
          if(table=='pending_requests'&&_admin&&r['status']=='pending')const PopupMenuItem(value:'reject',child:Text('رفض الطلب')),
          if(table!='pending_requests'&&widget.user.role=='viewer')const PopupMenuItem(value:'edit_request',child:Text('طلب تعديل')),
          if(table!='pending_requests'&&widget.user.role=='viewer')const PopupMenuItem(value:'delete_request',child:Text('طلب حذف')),
          if(table=='devices'&&_canWrite)const PopupMenuItem(value:'attach',child:Text('إضافة مرفق')),
          if(table=='devices')const PopupMenuItem(value:'view_attach',child:Text('عرض المرفقات')),
          if(table!='pending_requests'&&_canWrite)const PopupMenuItem(value:'edit',child:Text('تعديل')),
          if(table!='pending_requests'&&_canWrite)const PopupMenuItem(value:'delete',child:Text('حذف')),
        ]):null,
      );
    })),
  ]);
  }
}
