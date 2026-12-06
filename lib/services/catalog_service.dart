import '../models/models.dart';
import 'local_database_service.dart';

/// Adds a trimmed catalog value only when an equivalent value is not present.
/// Matching is case-insensitive while preserving the first entered spelling.
bool addCatalogValueIfAbsent(Set<String> values, String rawValue) {
  final value = rawValue.trim();
  if (value.isEmpty) return false;
  final normalized = value.toLowerCase();
  if (values.any((existing) => existing.trim().toLowerCase() == normalized)) {
    return false;
  }
  values.add(value);
  return true;
}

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
    models.clear();
    for (final value in [...defaultModels, ...await _database.loadCatalog('models')]) {
      addCatalogValueIfAbsent(models, value);
    }
    manufacturers.clear();
    for (final value in [...defaultManufacturers, ...await _database.loadCatalog('manufacturers')]) {
      addCatalogValueIfAbsent(manufacturers, value);
    }
    itemNames.clear();
    for (final value in await _database.loadCatalog('item_names')) {
      addCatalogValueIfAbsent(itemNames, value);
    }
  }

  Future<void> _persist() async {
    await _database.saveCatalog('models', models);
    await _database.saveCatalog('manufacturers', manufacturers);
    await _database.saveCatalog('item_names', itemNames);
  }

  /// عند حفظ جهاز: إضافة الشركة والموديل للكتالوج
  Future<void> learnFromDevice(Device d) async {
    var changed = false;
    if (addCatalogValueIfAbsent(models, d.model)) changed = true;
    if (addCatalogValueIfAbsent(manufacturers, d.manufacturer)) changed = true;
    if (changed) await _persist();
  }

  /// عند حفظ مادة عهدة
  Future<void> learnFromItemName(String name) async {
    if (addCatalogValueIfAbsent(itemNames, name)) await _persist();
  }

  /// Rebuilds item-name suggestions from all saved custody cards.
  Future<void> syncFromCustodyCards(List<CustodyCard> cards) async {
    var changed = false;
    for (final card in cards) {
      for (final item in card.items) {
        final name = item.name.trim();
        if (addCatalogValueIfAbsent(itemNames, name)) changed = true;
      }
    }
    if (changed) await _persist();
  }

  /// مزامنة من قائمة أجهزة موجودة
  Future<void> syncFromDevices(List<Device> devices) async {
    var changed = false;
    for (final d in devices) {
      if (addCatalogValueIfAbsent(models, d.model)) changed = true;
      if (addCatalogValueIfAbsent(manufacturers, d.manufacturer)) changed = true;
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
