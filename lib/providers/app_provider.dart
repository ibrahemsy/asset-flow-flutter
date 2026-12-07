import 'dart:async';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import '../models/models.dart';
import '../services/catalog_service.dart';
import '../services/excel_service.dart';
import '../services/local_database_service.dart';
import '../utils/local_workspace_policy.dart';

class AppProvider extends ChangeNotifier {
  final LocalDatabaseService _local = LocalDatabaseService();
  final CatalogService catalog = CatalogService();
  final ExcelService _excel = ExcelService();

  LocalUser? currentUser;
  UserRoleType currentRole = LocalWorkspacePolicy.currentRole;
  String headEmail = '';
  String departmentName = 'دائرة الاتصالات - وزارة الطوارئ وإدارة الكوارث';
  bool isLoading = true, isSyncing = false, isOffline = true, needsInitialAdmin = false;
  String? loadError;
  bool _isAdmin = true;
  String activeTab = 'dashboard';
  bool requestOpenAddDevice = false;

  List<Device> devices = [];
  List<CustodyCard> custodyCards = [];
  List<Movement> movements = [];
  List<MaintenanceTicket> tickets = [];
  List<AuditLog> auditLogs = [];
  List<PhoneDirectoryEntry> phoneDirectory = [];
  List<TelecomNetworkInfo> telecomNetworks = [];
  List<Map<String, dynamic>> networkSwitches = [];
  List<PendingRequest> pendingRequests = [];
  List<LocalUser> localUsers = [];

  bool get isLoggedIn => true;
  String get currentUserName => currentUser?.displayName ?? 'مستخدم مشترك';
  bool get isHeadOfDept => LocalWorkspacePolicy.isHeadOfDept;
  bool get isSystemAdmin => LocalWorkspacePolicy.isSystemAdmin;
  bool get isSharedWorkstation => LocalWorkspacePolicy.isSharedWorkstation;
  bool get isSupabaseBackend => false;
  String get storageModeLabel => 'قاعدة بيانات محلية SQLite';

  AppProvider() { _init(); }
  void openAddDevice() { requestOpenAddDevice = true; activeTab = 'devices'; notifyListeners(); }
  void clearOpenAddDevice() { requestOpenAddDevice = false; }
  void setActiveTab(String tab) { activeTab = tab; notifyListeners(); }

  Future<void> _init() async {
    try {
      await catalog.load();
      currentUser = _local.currentUser;
      needsInitialAdmin = false;
      if (currentUser != null) await _loadSettingsAndData();
    } catch (e, st) {
      loadError = 'تعذر تهيئة قاعدة البيانات المحلية: $e';
      debugPrint('$e\n$st');
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshData() async {
    if (currentUser == null || isLoading || isSyncing) return;
    await _loadSettingsAndData();
  }

  Future<void> _loadSettingsAndData() async {
    isLoading = true; loadError = null; notifyListeners();
    try {
      final results = await Future.wait([
        _local.isSystemAdmin(), _local.fetchDevices(),
        _local.fetchCustodyCards(), _local.fetchMovements(), _local.fetchTickets(),
        _local.fetchAuditLogs(), _local.fetchPhones(), _local.fetchNetworks(),
        _local.fetchPendingRequests(), _local.fetchNetworkSwitches(), _local.fetchUsers(),
      ]);
      _isAdmin = results[0] as bool;
      currentRole = LocalWorkspacePolicy.currentRole;
      devices = results[1] as List<Device>;
      custodyCards = results[2] as List<CustodyCard>;
      movements = results[3] as List<Movement>;
      tickets = results[4] as List<MaintenanceTicket>;
      auditLogs = results[5] as List<AuditLog>;
      phoneDirectory = results[6] as List<PhoneDirectoryEntry>;
      telecomNetworks = results[7] as List<TelecomNetworkInfo>;
      pendingRequests = results[8] as List<PendingRequest>;
      networkSwitches = results[9] as List<Map<String, dynamic>>;
      localUsers = results[10] as List<LocalUser>;
      await catalog.load();
      await catalog.syncFromDevices(devices);
      await catalog.syncFromCustodyCards(custodyCards);
    } catch (e, st) {
      loadError = 'تعذر قراءة البيانات من قاعدة SQLite المحلية: $e';
      debugPrint('$e\n$st');
    } finally {
      isLoading = false; notifyListeners();
    }
  }

  Future<void> createInitialAdmin({required String email, required String password, required String displayName}) async {
    isSyncing = true; notifyListeners();
    try {
      await _local.createInitialAdmin(email: email, password: password, displayName: displayName);
      currentUser = _local.currentUser; needsInitialAdmin = false;
      await _loadSettingsAndData();
    } finally { isSyncing = false; notifyListeners(); }
  }

  Future<void> loginWithEmail(String email, String password) async {
    isSyncing = true; notifyListeners();
    try {
      await _local.signInWithEmail(email.trim(), password);
      currentUser = _local.currentUser; needsInitialAdmin = false;
      await _loadSettingsAndData();
    } finally { isSyncing = false; notifyListeners(); }
  }

  Future<void> loginWithGoogle() async => throw UnsupportedError('تسجيل الدخول عبر Google غير متاح في وضع قاعدة البيانات المحلية.');

  Future<void> logout() async {
    // Shared workstation mode has no login session to end.
    await _local.signOut();
    currentUser = _local.currentUser;
    _isAdmin = true;
    notifyListeners();
  }

  Future<String?> _run(Future<void> Function() action, {String success = 'تم إرسال الطلب للاعتماد'}) async {
    isSyncing = true; notifyListeners();
    try {
      await action(); await _loadSettingsAndData();
      return _isAdmin ? null : success;
    } catch (e) { return 'خطأ: $e'; }
    finally { isSyncing = false; notifyListeners(); }
  }

  Future<String?> saveDevice(Device d) => _run(() => _local.saveDevice(d));
  Future<String?> deleteDevice(String id) {
    final d = devices.where((x) => x.id == id).firstOrNull;
    return _run(() => _local.deleteDevice(id, d?.name ?? id));
  }
  Future<String?> saveCustodyCard(CustodyCard c) => _run(() => _local.saveCustodyCard(c));
  Future<String?> deleteCustodyCard(String id) {
    final c = custodyCards.where((x) => x.id == id).firstOrNull;
    return _run(() => _local.deleteCustodyCard(id, c?.cardNumber ?? id));
  }
  Future<String?> saveMovement(Movement m) => _run(() => _local.saveMovement(m));
  Future<String?> deleteMovement(String id) {
    final movement = movements.where((item) => item.id == id).firstOrNull;
    return _run(() => _local.deleteMovement(id, movement?.referenceNumber ?? id));
  }
  Future<String?> saveTicket(MaintenanceTicket t) => _run(() => _local.saveTicket(t));
  Future<String?> deleteTicket(String id) {
    final t = tickets.where((x) => x.id == id).firstOrNull;
    return _run(() => _local.deleteTicket(id, t?.ticketNumber ?? id));
  }
  Future<String?> savePhoneEntry(PhoneDirectoryEntry e) => _run(() => _local.savePhone(e));
  Future<String?> deletePhoneEntry(String id) {
    final e = phoneDirectory.where((x) => x.id == id).firstOrNull;
    return _run(() => _local.deletePhone(id, e?.employeeName ?? id));
  }
  Future<String?> saveTelecomNetwork(TelecomNetworkInfo n) => _run(() => _local.saveNetwork(n));
  Future<String?> saveNetworkSwitch(Map<String, dynamic> item) => _run(() => _local.saveNetworkSwitch(item));
  Future<String?> deleteNetworkSwitch(String id, String name) => _run(() => _local.deleteNetworkSwitch(id, name));
  Future<String?> deleteTelecomNetwork(String id) {
    final n = telecomNetworks.where((x) => x.id == id).firstOrNull;
    return _run(() => _local.deleteNetwork(id, n?.name ?? id));
  }

  Future<void> createLocalUser({required String email, required String password, required String displayName, String role = 'technician'}) async {
    await _local.createLocalUser(email: email, password: password, displayName: displayName, role: role);
    await _loadSettingsAndData();
  }
  Future<void> deleteLocalUser(String id) async {
    await _local.deleteLocalUser(id);
    await _loadSettingsAndData();
  }

  Future<void> approveRequest(PendingRequest req) async {
    if (!_isAdmin) throw Exception('صلاحية مدير النظام فقط');
    await _local.approveRequest(req); await _loadSettingsAndData();
  }
  Future<void> rejectRequest(String id, String reason) async {
    if (!_isAdmin) throw Exception('صلاحية مدير النظام فقط');
    await _local.rejectRequest(id, reason); await _loadSettingsAndData();
  }

  Future<String?> requestAdminHandover({required String proposedAdminEmail, required String targetProjectRef}) async =>
      'تسليم الإدارة إلى مشروع سحابي غير متاح لأن البرنامج يعمل محلياً. أنشئ حساباً محلياً جديداً من إدارة المستخدمين.';

  Future<void> updateHeadEmail(String email) async =>
      throw UnsupportedError('إدارة المستخدمين المحلية لا تعتمد على إعدادات Supabase.');

  Future<String?> exportDevicesExcel() async {
    try { return await _excel.exportDevices(devices); } catch (e) { return 'خطأ التصدير: $e'; }
  }
  Future<String?> exportCustodyExcel() async {
    try { return await _excel.exportCustodyCards(custodyCards); } catch (e) { return 'خطأ التصدير: $e'; }
  }
  Future<String?> exportAuditLogsExcel() async {
    try { return await _excel.exportAuditLogs(auditLogs); } catch (e) { return 'خطأ تصدير سجل التدقيق: $e'; }
  }
  Future<String?> exportMovementsExcel() async {
    try { return await _excel.exportMovements(movements); } catch (e) { return 'خطأ تصدير الحركات: $e'; }
  }
  Future<String?> exportTicketsExcel() async {
    try { return await _excel.exportTickets(tickets); } catch (e) { return 'خطأ تصدير بلاغات الصيانة: $e'; }
  }
  Future<String?> exportPhonesExcel() async {
    try { return await _excel.exportPhones(phoneDirectory); } catch (e) { return 'خطأ تصدير دليل الهواتف: $e'; }
  }
  Future<String?> exportNetworksExcel() async {
    try { return await _excel.exportNetworks(telecomNetworks); } catch (e) { return 'خطأ تصدير الشبكات: $e'; }
  }
  Future<String?> exportNetworkSwitchesExcel() async {
    try {
      return await _excel.exportNetworkSwitches(networkSwitches, devices: devices);
    } catch (e) {
      return 'خطأ تصدير السويتشات والمنافذ: $e';
    }
  }
  Future<String?> exportFullExcel() async {
    try {
      return await _excel.exportFullReport(devices: devices, cards: custodyCards, movements: movements, tickets: tickets, phones: phoneDirectory, networks: telecomNetworks, networkSwitches: networkSwitches);
    } catch (e) { return 'خطأ التصدير: $e'; }
  }
  Future<ImportResult<Device>> importDevicesExcel() => _excel.importDevicesFromFile();
  Future<ImportResult<CustodyCard>> importCustodyExcel() => _excel.importCustodyCardsFromFile();
  Future<ImportResult<Movement>> importMovementsExcel() async {
    final result = await _pickExcelBytes();
    return result == null
        ? ImportResult(success: false, message: 'لم يتم اختيار ملف أو تعذرت قراءته', items: [])
        : _excel.importMovementsFromBytes(result);
  }
  Future<ImportResult<MaintenanceTicket>> importTicketsExcel() async {
    final result = await _pickExcelBytes();
    return result == null
        ? ImportResult(success: false, message: 'لم يتم اختيار ملف أو تعذرت قراءته', items: [])
        : _excel.importTicketsFromBytes(result);
  }
  Future<Uint8List?> _pickExcelBytes() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'xls'],
      withData: true,
    );
    return result?.files.isNotEmpty == true ? result!.files.first.bytes : null;
  }
  Future<String> importDevices(List<Device> items) => _importRecordsAtomically(
        'devices',
        items.map((item) => <String, dynamic>{'id': item.id, ...item.toMap()}).toList(),
      );

  Future<ImportResult<PhoneDirectoryEntry>> importPhonesExcel() async {
    final bytes = await _pickExcelBytes();
    return bytes == null
        ? ImportResult(success: false, message: 'لم يتم اختيار ملف أو تعذرت قراءته', items: [])
        : _excel.importPhonesFromBytes(bytes);
  }
  Future<ImportResult<TelecomNetworkInfo>> importNetworksExcel() async {
    final bytes = await _pickExcelBytes();
    return bytes == null
        ? ImportResult(success: false, message: 'لم يتم اختيار ملف أو تعذرت قراءته', items: [])
        : _excel.importNetworksFromBytes(bytes);
  }

  Future<String> importMovements(List<Movement> items) => _importRecordsAtomically(
        'movements',
        items.map((item) => <String, dynamic>{'id': item.id, ...item.toMap()}).toList(),
      );

  Future<String> importPhones(List<PhoneDirectoryEntry> items) => _importRecordsAtomically(
        'phone_directory',
        items.map((item) => <String, dynamic>{'id': item.id, ...item.toMap()}).toList(),
      );

  Future<ImportResult<Map<String, dynamic>>> importNetworkSwitchesExcel() async {
    final bytes = await _pickExcelBytes();
    return bytes == null
        ? ImportResult(success: false, message: 'لم يتم اختيار ملف أو تعذرت قراءته', items: [])
        : _excel.importNetworkSwitchesFromBytes(bytes);
  }

  Future<String> importNetworkSwitches(List<Map<String, dynamic>> items) =>
      _importRecordsAtomically('network_switches', items);

  Future<String> importNetworks(List<TelecomNetworkInfo> items) => _importRecordsAtomically(
        'telecom_networks',
        items.map((item) => <String, dynamic>{'id': item.id, ...item.toMap()}).toList(),
      );

  Future<String> importTickets(List<MaintenanceTicket> items) => _importRecordsAtomically(
        'maintenance_tickets',
        items.map((item) => <String, dynamic>{'id': item.id, ...item.toMap()}).toList(),
      );

  Future<String> importCustodyCards(List<CustodyCard> items) => _importRecordsAtomically(
        'custody_cards',
        items.map((item) => <String, dynamic>{'id': item.id, ...item.toMap()}).toList(),
      );

  Future<String> _importRecordsAtomically(
    String bucket,
    List<Map<String, dynamic>> records,
  ) async {
    if (records.isEmpty) return 'لا توجد سجلات صالحة للاستيراد.';
    if (isSyncing) return 'هناك عملية أخرى قيد التنفيذ؛ حاول بعد انتهائها.';
    isSyncing = true;
    notifyListeners();
    try {
      await _local.importRecordsAtomically(bucket: bucket, records: records);
      await _loadSettingsAndData();
      return 'تم استيراد ${records.length} سجل بنجاح وبعملية واحدة. لم تُحفظ أي سجلات جزئية.';
    } catch (e) {
      return 'أُلغي الاستيراد بالكامل ولم تُحفظ سجلات جزئية: $e';
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }



  @override
  void dispose() { super.dispose(); }
}
