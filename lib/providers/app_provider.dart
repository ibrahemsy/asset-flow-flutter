import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/models.dart';
import '../services/catalog_service.dart';
import '../services/excel_service.dart';
import '../services/sheets_service.dart';
import '../services/local_database_service.dart';

class AppProvider extends ChangeNotifier {
  final LocalDatabaseService _local = LocalDatabaseService();
  final CatalogService catalog = CatalogService();
  final ExcelService _excel = ExcelService();
  final SheetsService _sheets = SheetsService();

  LocalUser? currentUser;
  UserRoleType currentRole = UserRoleType.technician;
  String headEmail = '';
  String departmentName = 'دائرة الاتصالات - وزارة الطوارئ وإدارة الكوارث';
  bool isLoading = true, isSyncing = false, isOffline = true, needsInitialAdmin = false;
  String? loadError;
  bool _isAdmin = false;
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

  bool get isLoggedIn => currentUser != null;
  String get currentUserName => currentUser?.displayName ?? 'مستخدم';
  bool get isHeadOfDept => _isAdmin;
  bool get isSystemAdmin => _isAdmin;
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
      needsInitialAdmin = await _local.needsInitialAdmin();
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
        _local.currentAppRole(), _local.isSystemAdmin(), _local.fetchDevices(),
        _local.fetchCustodyCards(), _local.fetchMovements(), _local.fetchTickets(),
        _local.fetchAuditLogs(), _local.fetchPhones(), _local.fetchNetworks(),
        _local.fetchPendingRequests(), _local.fetchNetworkSwitches(), _local.fetchUsers(),
      ]);
      final role = results[0] as String?;
      _isAdmin = results[1] as bool;
      currentRole = role == 'admin' ? UserRoleType.director : UserRoleType.technician;
      devices = results[2] as List<Device>;
      custodyCards = results[3] as List<CustodyCard>;
      movements = results[4] as List<Movement>;
      tickets = results[5] as List<MaintenanceTicket>;
      auditLogs = results[6] as List<AuditLog>;
      phoneDirectory = results[7] as List<PhoneDirectoryEntry>;
      telecomNetworks = results[8] as List<TelecomNetworkInfo>;
      pendingRequests = results[9] as List<PendingRequest>;
      networkSwitches = results[10] as List<Map<String, dynamic>>;
      localUsers = results[11] as List<LocalUser>;
      catalog.syncFromDevices(devices);
    } catch (e, st) {
      loadError = 'تعذر قراءة البيانات من قاعدة SQLite المحلية: $e';
      debugPrint('$e\n$st');
    } finally {
      isLoading = false; notifyListeners();
    }
  }

  void _clearData() {
    devices = []; custodyCards = []; movements = []; tickets = [];
    auditLogs = []; phoneDirectory = []; telecomNetworks = [];
    networkSwitches = []; pendingRequests = []; localUsers = [];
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
    await _local.signOut(); currentUser = null; _isAdmin = false; _clearData(); notifyListeners();
  }

  Future<String?> _run(Future<void> Function() action, {String success = 'تم إرسال الطلب للاعتماد'}) async {
    if (currentUser == null) return 'يجب تسجيل الدخول';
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
  Future<String?> exportFullExcel() async {
    try {
      return await _excel.exportFullReport(devices: devices, cards: custodyCards, movements: movements, tickets: tickets, phones: phoneDirectory, networks: telecomNetworks);
    } catch (e) { return 'خطأ التصدير: $e'; }
  }
  Future<ImportResult<Device>> importDevicesExcel() => _excel.importDevicesFromFile();
  Future<ImportResult<CustodyCard>> importCustodyExcel() => _excel.importCustodyCardsFromFile();
  Future<String> importDevices(List<Device> items) => _importRecords<Device>(items, _local.saveDevice);
  Future<String> importCustodyCards(List<CustodyCard> items) => _importRecords<CustodyCard>(items, _local.saveCustodyCard);

  Future<String> _importRecords<T>(List<T> items, Future<void> Function(T) save) async {
    if (currentUser == null) return 'يجب تسجيل الدخول قبل الاستيراد.';
    if (items.isEmpty) return 'لا توجد سجلات صالحة للاستيراد.';
    if (isSyncing) return 'هناك عملية أخرى قيد التنفيذ؛ حاول بعد انتهائها.';
    final wasAdmin = _isAdmin; var succeeded = 0; final failures = <String>[];
    isSyncing = true; notifyListeners();
    try {
      for (var i = 0; i < items.length; i++) {
        try { await save(items[i]); succeeded++; }
        catch (e) { failures.add('السجل ' + (i + 1).toString() + ': $e'); }
      }
      if (succeeded > 0) await _loadSettingsAndData();
      final result = wasAdmin ? 'تم حفظ $succeeded من أصل \${items.length} سجل.' : 'تم إرسال $succeeded من أصل \${items.length} طلباً للاعتماد.';
      if (failures.isEmpty) return result;
      return result + ' فشل ' + failures.length.toString() + '. ' + failures.take(3).join('؛ ');
    } finally { isSyncing = false; notifyListeners(); }
  }

  Future<SheetsExportResult> exportToGoogleSheets() => _sheets.exportInventoryToGoogleSheets(
    title: 'جرد الأصول والعهدة - دائرة الاتصالات', devices: devices, custodyCards: custodyCards,
  );
  Future<SheetsExportResult> exportFullToGoogleSheets() => _sheets.exportFullReportToSheets(
    title: 'تقرير الأصول والعهدة', devices: devices, cards: custodyCards, movements: movements, tickets: tickets,
  );

  @override
  void dispose() { super.dispose(); }
}
