import '../models/models.dart';
import 'local_database_service.dart';

/// كتالوج الموديلات والشركات — يُحدَّث تلقائياً عند إدخال موديل جديد
class CatalogService {
  static final CatalogService _instance = CatalogService._internal();
  factory CatalogService() => _instance;
  CatalogService._internal();

  final LocalDatabaseService _database = LocalDatabaseService();

  final Set<String> models = {};
  final Set<String> manufacturers = {};
  final Set<String> itemNames = {};

  /// قيم أولية شائعة
  static const List<String> defaultManufacturers = [
    'HP',
    'Dell',
    'Lenovo',
    'Cisco',
    'Huawei',
    'MikroTik',
    'Ubiquiti',
    'Samsung',
    'Canon',
    'Epson',
    'APC',
    'TP-Link',
    'D-Link',
    'Microsoft',
    'Apple',
  ];

  static const List<String> defaultModels = [
    'OptiPlex 7090',
    'Latitude 5520',
    'ThinkCentre M90',
    'ProBook 450 G8',
    'Catalyst 2960',
    'ISR 4331',
    'RB4011',
    'UniFi AP AC Pro',
    'LaserJet Pro M404',
    'Smart-UPS 1500',
  ];

  Future<void> load() async {
    models
      ..clear()
      ..addAll(defaultModels)
      ..addAll(await _database.loadCatalog('models'));
    manufacturers
      ..clear()
      ..addAll(defaultManufacturers)
      ..addAll(await _database.loadCatalog('manufacturers'));
    itemNames
      ..clear()
      ..addAll(await _database.loadCatalog('item_names'));
  }

  Future<void> _persist() async {
    await _database.saveCatalog('models', models);
    await _database.saveCatalog('manufacturers', manufacturers);
    await _database.saveCatalog('item_names', itemNames);
  }

  /// عند حفظ جهاز: إضافة الشركة والموديل للكتالوج
  Future<void> learnFromDevice(Device d) async {
    var changed = false;
    if (d.model.trim().isNotEmpty && models.add(d.model.trim())) changed = true;
    if (d.manufacturer.trim().isNotEmpty && manufacturers.add(d.manufacturer.trim())) {
      changed = true;
    }
    if (changed) await _persist();
  }

  /// عند حفظ مادة عهدة
  Future<void> learnFromItemName(String name) async {
    if (name.trim().isEmpty) return;
    if (itemNames.add(name.trim())) await _persist();
  }

  /// Rebuilds item-name suggestions from all saved custody cards.
  Future<void> syncFromCustodyCards(List<CustodyCard> cards) async {
    var changed = false;
    for (final card in cards) {
      for (final item in card.items) {
        final name = item.name.trim();
        if (name.isNotEmpty && itemNames.add(name)) changed = true;
      }
    }
    if (changed) await _persist();
  }

  /// مزامنة من قائمة أجهزة موجودة
  Future<void> syncFromDevices(List<Device> devices) async {
    var changed = false;
    for (final d in devices) {
      if (d.model.trim().isNotEmpty && models.add(d.model.trim())) changed = true;
      if (d.manufacturer.trim().isNotEmpty && manufacturers.add(d.manufacturer.trim())) {
        changed = true;
      }
    }
    if (changed) await _persist();
  }

  List<String> suggestModels(String query) {
    final q = query.trim().toLowerCase();
    final list = models.toList()..sort();
    if (q.isEmpty) return list.take(20).toList();
    return list.where((m) => m.toLowerCase().contains(q)).take(20).toList();
  }

  List<String> suggestManufacturers(String query) {
    final q = query.trim().toLowerCase();
    final list = manufacturers.toList()..sort();
    if (q.isEmpty) return list.take(20).toList();
    return list.where((m) => m.toLowerCase().contains(q)).take(20).toList();
  }

  List<String> suggestItemNames(String query) {
    final q = query.trim().toLowerCase();
    final list = itemNames.toList()..sort();
    if (q.isEmpty) return list.take(20).toList();
    return list.where((m) => m.toLowerCase().contains(q)).take(20).toList();
  }
}
