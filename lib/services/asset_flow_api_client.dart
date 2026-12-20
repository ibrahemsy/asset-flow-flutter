import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Authenticated, platform-neutral HTTP client for the shared Asset Flow API.
/// The base URL is supplied at build/runtime; no environment-specific URL or
/// credential is embedded in the application bundle.
class AssetFlowApiClient {
  /// Optional deployment URL injected at build time. It contains no
  /// credentials; each installation still authenticates its own user.
  static const String configuredBaseUrl =
      String.fromEnvironment('ASSETFLOW_API_BASE_URL');

  AssetFlowApiClient({
    required this.baseUrl,
    http.Client? httpClient,
    FlutterSecureStorage? secureStorage,
    this.timeout = const Duration(seconds: 25),
  })  : _http = httpClient ?? http.Client(),
        _storage = secureStorage ?? const FlutterSecureStorage();

  static Future<AssetFlowApiClient?> fromSavedCredentials({
    required String localUsername,
    required String localRole,
  }) async {
    const secureStorage = FlutterSecureStorage();
    final url = await secureStorage.read(key: 'asset_flow.central_api_url');
    final boundUsername = await secureStorage.read(key: 'asset_flow.central_api_username');
    if (url == null || url.trim().isEmpty || boundUsername != localUsername) return null;
    final client = AssetFlowApiClient(baseUrl: url.trim(), secureStorage: secureStorage);
    try {
      if (!await client.isAuthenticated) {
        await client.close();
        return null;
      }
      final remote = await client.currentUser();
      if (remote['username'] != localUsername || remote['role'] != localRole) {
        await client.close();
        return null;
      }
      return client;
    } catch (_) {
      await client.close();
      return null;
    }
  }

  static const String _tokenKey = 'asset_flow.api.access_token';
  final String baseUrl;
  final http.Client _http;
  final FlutterSecureStorage _storage;
  final Duration timeout;

  bool get isConfigured {
    final uri = Uri.tryParse(baseUrl.trim());
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  Future<bool> get isAuthenticated async =>
      (await _storage.read(key: _tokenKey))?.isNotEmpty == true;

  Future<void> close() async => _http.close();

  Future<Map<String, dynamic>> bootstrap({
    required String username,
    required String displayName,
    required String password,
  }) async {
    final result = await _send(
      'POST',
      '/api/v1/auth/bootstrap',
      body: {
        'username': username,
        'displayName': displayName,
        'password': password,
      },
      authenticated: false,
    );
    await _saveToken(result);
    return result;
  }

  Future<Map<String, dynamic>> signIn({
    required String username,
    required String password,
  }) async {
    final result = await _send(
      'POST',
      '/api/v1/auth/login',
      body: {'username': username, 'password': password},
      authenticated: false,
    );
    await _saveToken(result);
    return result;
  }

  Future<Map<String, dynamic>> currentUser() async =>
      _asMap(await _send('GET', '/api/v1/auth/me'));

  Future<void> signOut() => _storage.delete(key: _tokenKey);

  Future<List<Map<String, dynamic>>> resources() async {
    final result = await _send('GET', '/api/v1/meta/resources');
    if (result is! List) throw const AssetFlowApiException('Invalid resources response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> schema(String resource) async =>
      _asMap(await _send('GET', '/api/v1/meta/resources/${Uri.encodeComponent(resource)}/schema'));

  Future<List<Map<String, dynamic>>> list(
    String resource, {
    int limit = 100,
    int offset = 0,
  }) async {
    final result = _asMap(await _send(
      'GET',
      '/api/v1/data/${Uri.encodeComponent(resource)}?limit=$limit&offset=$offset',
    ));
    final rows = result['items'];
    if (rows is! List) throw const AssetFlowApiException('Invalid list response.');
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> get(String resource, String id) async =>
      _asMap(await _send(
        'GET',
        '/api/v1/data/${Uri.encodeComponent(resource)}/${Uri.encodeComponent(id)}',
      ));

  Future<Map<String, dynamic>> create(
    String resource,
    Map<String, Object?> values,
  ) async =>
      _asMap(await _send(
        'POST',
        '/api/v1/data/${Uri.encodeComponent(resource)}',
        body: values,
      ));

  Future<Map<String, dynamic>> update(
    String resource,
    String id,
    Map<String, Object?> values,
  ) async =>
      _asMap(await _send(
        'PUT',
        '/api/v1/data/${Uri.encodeComponent(resource)}/${Uri.encodeComponent(id)}',
        body: values,
      ));

  Future<List<Map<String, dynamic>>> users() async {
    final result = await _send('GET', '/api/v1/users/');
    if (result is! List) throw const AssetFlowApiException('Invalid users response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> createUser({
    required String username,
    required String displayName,
    required String password,
    required String role,
  }) async =>
      _asMap(await _send('POST', '/api/v1/users/', body: {
        'username': username,
        'displayName': displayName,
        'password': password,
        'role': role,
      }));

  Future<List<Map<String, dynamic>>> approvals({int limit = 100}) async {
    final result = await _send('GET', '/api/v1/approvals/?limit=$limit');
    if (result is! List) throw const AssetFlowApiException('Invalid approvals response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> createApproval({
    required String requestType,
    required String entityType,
    String? entityId,
    Map<String, Object?> data = const {},
  }) async =>
      _asMap(await _send('POST', '/api/v1/approvals/', body: {
        'requestType': requestType,
        'entityType': entityType,
        'entityId': entityId,
        'data': data,
      }));

  Future<Map<String, dynamic>> reviewApproval(
    String id, {
    required String decision,
    String? reason,
  }) async =>
      _asMap(await _send(
        'POST',
        '/api/v1/approvals/${Uri.encodeComponent(id)}/review',
        body: {'decision': decision, 'reason': reason},
      ));

  Future<List<Map<String, dynamic>>> deviceComponents({
    String? deviceId,
    String? status,
  }) async {
    final query = <String, String>{};
    if (deviceId != null) query['deviceId'] = deviceId;
    if (status != null) query['status'] = status;
    final suffix = query.isEmpty ? '' : '?${Uri(queryParameters: query).query}';
    final result = await _send('GET', '/api/v1/components/$suffix');
    if (result is! List) throw const AssetFlowApiException('Invalid device components response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> registerDeviceComponent({
    required String deviceId,
    required String componentType,
    required String name,
    String? componentNumber,
    String? manufacturer,
    String? model,
    String? serialNumber,
    String? partNumber,
    String? condition,
    String? initialStatus,
    Map<String, Object?> specifications = const {},
    String? reason,
    String? id,
  }) async =>
      _asMap(await _send('POST', '/api/v1/components/', body: {
        'id': id,
        'deviceId': deviceId,
        'componentType': componentType,
        'name': name,
        'componentNumber': componentNumber,
        'manufacturer': manufacturer,
        'model': model,
        'serialNumber': serialNumber,
        'partNumber': partNumber,
        'condition': condition,
        'initialStatus': initialStatus,
        'specifications': specifications,
        'reason': reason,
      }));

  Future<List<Map<String, dynamic>>> componentHistory(String id) async {
    final result = await _send('GET', '/api/v1/components/${Uri.encodeComponent(id)}/history');
    if (result is! List) throw const AssetFlowApiException('Invalid component history response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> componentAction(
    String id, {
    required String action,
    required String reason,
    String? deviceId,
    String? replacementComponentId,
    String? condition,
  }) async =>
      _asMap(await _send(
        'POST',
        '/api/v1/components/${Uri.encodeComponent(id)}/actions',
        body: {
          'action': action,
          'reason': reason,
          'deviceId': deviceId,
          'replacementComponentId': replacementComponentId,
          'condition': condition,
        },
      ));

  Future<List<Map<String, dynamic>>> accessories({
    String? status,
    String? deviceId,
    String? employeeId,
  }) async {
    final query = <String, String>{};
    if (status != null) query['status'] = status;
    if (deviceId != null) query['deviceId'] = deviceId;
    if (employeeId != null) query['employeeId'] = employeeId;
    final suffix = query.isEmpty ? '' : '?${Uri(queryParameters: query).query}';
    final result = await _send('GET', '/api/v1/accessories/$suffix');
    if (result is! List) throw const AssetFlowApiException('Invalid accessory response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<List<Map<String, dynamic>>> accessoryHistory(String id) async {
    final result = await _send('GET', '/api/v1/accessories/${Uri.encodeComponent(id)}/history');
    if (result is! List) throw const AssetFlowApiException('Invalid accessory history response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> accessoryAction(
    String id, {
    required String action,
    required String reason,
    String? deviceId,
    String? employeeId,
    String? warehouseId,
    String? replacementAccessoryId,
    String? condition,
  }) async =>
      _asMap(await _send(
        'POST',
        '/api/v1/accessories/${Uri.encodeComponent(id)}/actions',
        body: {
          'action': action,
          'reason': reason,
          'deviceId': deviceId,
          'employeeId': employeeId,
          'warehouseId': warehouseId,
          'replacementAccessoryId': replacementAccessoryId,
          'condition': condition,
        },
      ));

  Future<Map<String, dynamic>> createRouteSegment(
    String routeId, Map<String, Object?> segment
  ) async =>
      _asMap(await _send(
        'POST',
        '/api/v1/network/cable-routes/${Uri.encodeComponent(routeId)}/segments',
        body: segment,
      ));

  Future<Map<String, dynamic>> removeRouteSegment(
    String id, {
    required String reason,
    num recoveredLengthMeters = 0,
    String? recoveredStockItemId,
    String? recoveryWarehouseId,
  }) async =>
      _asMap(await _send(
        'POST',
        '/api/v1/network/cable-routes/segments/${Uri.encodeComponent(id)}/remove',
        body: {
          'reason': reason,
          'recoveredLengthMeters': recoveredLengthMeters,
          'recoveredStockItemId': recoveredLengthMeters > 0 ? recoveredStockItemId : null,
          'recoveryWarehouseId': recoveredLengthMeters > 0 ? recoveryWarehouseId : null,
        },
      ));

  Future<List<Map<String, dynamic>>> inventoryBalances({
    String? warehouseId,
    String? itemId,
  }) async {
    final query = <String, String>{};
    if (warehouseId != null) query['warehouseId'] = warehouseId;
    if (itemId != null) query['itemId'] = itemId;
    final result = await _send(
      'GET',
      '/api/v1/inventory/balances${query.isEmpty ? '' : '?${Uri(queryParameters: query).query}'}',
    );
    if (result is! List) throw const AssetFlowApiException('Invalid inventory balance response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<List<Map<String, dynamic>>> stockSerials(
    String itemId, {String? warehouseId, String? status}
  ) async {
    final query = <String, String>{};
    if (warehouseId != null) query['warehouseId'] = warehouseId;
    if (status != null) query['status'] = status;
    final suffix = query.isEmpty ? '' : '?${Uri(queryParameters: query).query}';
    final result = await _send(
      'GET',
      '/api/v1/inventory/items/${Uri.encodeComponent(itemId)}/serials$suffix',
    );
    if (result is! List) throw const AssetFlowApiException('Invalid serial number response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> transferEmployeeDepartment({
    required String employeeId,
    required String departmentId,
    required String reason,
    String? effectiveDate,
  }) async =>
      _asMap(await _send(
        'POST',
        '/api/v1/employees/${Uri.encodeComponent(employeeId)}/department-transfer',
        body: {
          'departmentId': departmentId,
          'reason': reason,
          'effectiveDate': effectiveDate,
        },
      ));

  Future<Map<String, dynamic>> createInventoryMovement({
    required String movementType,
    required String itemId,
    required num quantity,
    String? sourceWarehouseId,
    String? destinationWarehouseId,
    String? referenceNumber,
    required String reason,
    List<String> serialNumbers = const [],
    String? deviceId,
    String? employeeId,
    String? notes,
  }) async =>
      _asMap(await _send('POST', '/api/v1/inventory/movements', body: {
        'movementType': movementType,
        'itemId': itemId,
        'quantity': quantity,
        'sourceWarehouseId': sourceWarehouseId,
        'destinationWarehouseId': destinationWarehouseId,
        'referenceNumber': referenceNumber,
        'reason': reason,
        'serialNumbers': serialNumbers,
        'deviceId': deviceId,
        'employeeId': employeeId,
        'notes': notes,
      }));

  Future<List<Map<String, dynamic>>> networkCables({
    String? status,
    String? usageType,
    int limit = 200,
  }) async {
    final query = <String, String>{'limit': limit.toString()};
    if (status != null) query['status'] = status;
    if (usageType != null) query['usageType'] = usageType;
    final result = await _send('GET', '/api/v1/network/cables/?' + Uri(queryParameters: query).query);
    if (result is! List) throw const AssetFlowApiException('Invalid network cable response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> createNetworkCable(Map<String, Object?> cable) async =>
      _asMap(await _send('POST', '/api/v1/network/cables/', body: cable));

  Future<Map<String, dynamic>> updateNetworkCable(String id, Map<String, Object?> cable) async =>
      _asMap(await _send('PUT', '/api/v1/network/cables/${Uri.encodeComponent(id)}', body: cable));

  Future<Map<String, dynamic>> removeNetworkCable(
    String id, {required String reason, bool recoverStock = true}
  ) async => _asMap(await _send(
    'POST',
    '/api/v1/network/cables/${Uri.encodeComponent(id)}/remove',
    body: {'reason': reason, 'recoverStock': recoverStock},
  ));

  Future<List<Map<String, dynamic>>> custodyDocuments({int limit = 100}) async {
    final result = await _send('GET', '/api/v1/custody/?limit=$limit');
    if (result is! List) throw const AssetFlowApiException('Invalid custody response.');
    return result.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> custodyDocument(String id) async =>
      _asMap(await _send('GET', '/api/v1/custody/${Uri.encodeComponent(id)}'));

  Future<Map<String, dynamic>> handoverAssets({
    required String employeeToId,
    required List<String> deviceIds,
    String? conditionOnIssue,
    String? notes,
    String? accessories,
    Map<String, String> accessoriesByDevice = const {},
    String? operationId,
  }) async => _asMap(await _send('POST', '/api/v1/custody/handover', body: {
    'operationId': operationId,
    'employeeToId': employeeToId,
    'deviceIds': deviceIds,
    'conditionOnIssue': conditionOnIssue,
    'notes': notes,
    'accessories': accessories,
    'accessoriesByDevice': accessoriesByDevice,
  }));

  Future<Map<String, dynamic>> returnAssets({
    required String employeeFromId,
    required List<String> deviceIds,
    String? conditionOnReturn,
    String? notes,
    String? accessories,
    Map<String, String> accessoriesByDevice = const {},
    String? operationId,
  }) async => _asMap(await _send('POST', '/api/v1/custody/return', body: {
    'operationId': operationId,
    'employeeFromId': employeeFromId,
    'deviceIds': deviceIds,
    'conditionOnReturn': conditionOnReturn,
    'notes': notes,
    'accessories': accessories,
    'accessoriesByDevice': accessoriesByDevice,
  }));

  Future<Map<String, dynamic>> transferAssets({
    required String employeeFromId,
    required String employeeToId,
    required List<String> deviceIds,
    String? conditionOnIssue,
    String? notes,
    String? accessories,
    Map<String, String> accessoriesByDevice = const {},
    String? operationId,
  }) async => _asMap(await _send('POST', '/api/v1/custody/transfer', body: {
    'operationId': operationId,
    'employeeFromId': employeeFromId,
    'employeeToId': employeeToId,
    'deviceIds': deviceIds,
    'conditionOnIssue': conditionOnIssue,
    'notes': notes,
    'accessories': accessories,
    'accessoriesByDevice': accessoriesByDevice,
  }));

  Future<Map<String, dynamic>> replaceAsset({
    required String employeeToId,
    required String oldDeviceId,
    required String newDeviceId,
    String? conditionOnIssue,
    String? conditionOnReturn,
    String? notes,
    String? oldAccessories,
    String? newAccessories,
    String? accessories,
    String? operationId,
  }) async => _asMap(await _send('POST', '/api/v1/custody/replacement', body: {
    'operationId': operationId,
    'employeeToId': employeeToId,
    'oldDeviceId': oldDeviceId,
    'newDeviceId': newDeviceId,
    'conditionOnIssue': conditionOnIssue,
    'conditionOnReturn': conditionOnReturn,
    'notes': notes,
    'oldAccessories': oldAccessories,
    'newAccessories': newAccessories,
    'accessories': accessories,
  }));

  Future<Map<String, dynamic>> replayCustodyOperation({
    required String operationType,
    required Map<String, dynamic> request,
  }) async {
    final operationId = request['operationId']?.toString();
    if (operationId == null || operationId.isEmpty) {
      throw const AssetFlowApiException('A stable custody operation ID is required.');
    }
    final deviceIds = (request['deviceIds'] as List? ?? const [])
        .map((value) => value.toString())
        .toList(growable: false);
    final accessoryMap = request['accessoriesByDevice'];
    final accessoriesByDevice = <String, String>{
      if (accessoryMap is Map)
        for (final entry in accessoryMap.entries)
          entry.key.toString(): entry.value.toString(),
    };
    switch (operationType) {
      case 'handover':
        return handoverAssets(
          employeeToId: request['employeeToId'].toString(),
          deviceIds: deviceIds,
          conditionOnIssue: request['conditionOnIssue']?.toString(),
          notes: request['notes']?.toString(),
          accessories: request['accessories']?.toString(),
          accessoriesByDevice: accessoriesByDevice,
          operationId: operationId,
        );
      case 'return':
        return returnAssets(
          employeeFromId: request['employeeFromId'].toString(),
          deviceIds: deviceIds,
          conditionOnReturn: request['conditionOnReturn']?.toString(),
          notes: request['notes']?.toString(),
          accessories: request['accessories']?.toString(),
          accessoriesByDevice: accessoriesByDevice,
          operationId: operationId,
        );
      case 'transfer':
        return transferAssets(
          employeeFromId: request['employeeFromId'].toString(),
          employeeToId: request['employeeToId'].toString(),
          deviceIds: deviceIds,
          conditionOnIssue: request['conditionOnIssue']?.toString(),
          notes: request['notes']?.toString(),
          accessories: request['accessories']?.toString(),
          accessoriesByDevice: accessoriesByDevice,
          operationId: operationId,
        );
      case 'replacement':
        return replaceAsset(
          employeeToId: request['employeeToId'].toString(),
          oldDeviceId: request['oldDeviceId'].toString(),
          newDeviceId: request['newDeviceId'].toString(),
          conditionOnIssue: request['conditionOnIssue']?.toString(),
          conditionOnReturn: request['conditionOnReturn']?.toString(),
          notes: request['notes']?.toString(),
          oldAccessories: request['oldAccessories']?.toString(),
          newAccessories: request['newAccessories']?.toString(),
          accessories: request['accessories']?.toString(),
          operationId: operationId,
        );
      default:
        throw AssetFlowApiException('Unsupported custody operation: $operationType');
    }
  }

  Future<Map<String, dynamic>> setUserRole(String id, String role) async =>
      _asMap(await _send('PUT', '/api/v1/users/${Uri.encodeComponent(id)}/role', body: {'role': role}));

  Future<Map<String, dynamic>> setUserActive(String id, bool isActive) async =>
      _asMap(await _send('PUT', '/api/v1/users/${Uri.encodeComponent(id)}/active', body: {'isActive': isActive}));

  Future<Map<String, dynamic>> resetUserPassword(String id, String newPassword) async =>
      _asMap(await _send('PUT', '/api/v1/users/${Uri.encodeComponent(id)}/reset-password', body: {'newPassword': newPassword}));

  Future<Map<String, dynamic>> changePassword(String currentPassword, String newPassword) async =>
      _asMap(await _send('PUT', '/api/v1/auth/change-password', body: {
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      }));

  Uri _resolveApiPath(String path) {
    final base = Uri.parse(baseUrl.trim());
    final basePath = base.path.replaceAll(RegExp(r'/+$'), '');
    final requestPath = [
      basePath,
      path.replaceFirst(RegExp(r'^/+'), ''),
    ].where((part) => part.isNotEmpty).join('/');
    return base.replace(path: '/$requestPath', query: null, fragment: null);
  }

  Future<String> _requiredAccessToken() async {
    final token = await _storage.read(key: _tokenKey);
    if (token == null || token.isEmpty) {
      throw const AssetFlowApiException('Authentication is required.', statusCode: 401);
    }
    return token;
  }

  Future<List<Map<String, dynamic>>> allAttachments({
    int limit = 500,
    int offset = 0,
  }) async {
    final result = await _send(
      'GET',
      '/api/v1/attachments/all?limit=$limit&offset=$offset',
    );
    if (result is! List) {
      throw const AssetFlowApiException('Invalid attachment metadata response.');
    }
    return result
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<List<Map<String, dynamic>>> listAttachments({
    required String entityType,
    required String entityId,
  }) async {
    final uri = _resolveApiPath('/api/v1/attachments/').replace(
      queryParameters: {'entityType': entityType, 'entityId': entityId},
    );
    final response = await _http.get(uri, headers: {
      'Accept': 'application/json',
      'Authorization': 'Bearer ${await _requiredAccessToken()}',
    }).timeout(timeout);
    final payload = _decodeResponse(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AssetFlowApiException(
        _errorMessage(payload),
        statusCode: response.statusCode,
        payload: payload,
      );
    }
    if (payload is! List) {
      throw const AssetFlowApiException('Invalid attachment list response.');
    }
    return payload
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<Map<String, dynamic>> uploadAttachment({
    required String id,
    required String entityType,
    required String entityId,
    required String fileName,
    required String mimeType,
    required List<int> bytes,
  }) async {
    final request = http.Request(
      'POST',
      _resolveApiPath(
        '/api/v1/attachments/${Uri.encodeComponent(entityType)}/${Uri.encodeComponent(entityId)}',
      ),
    );
    request.headers.addAll({
      'Accept': 'application/json',
      'Authorization': 'Bearer ${await _requiredAccessToken()}',
      'Content-Type': mimeType,
      'X-File-Name': Uri.encodeComponent(fileName),
      'X-AssetFlow-Attachment-Id': id,
    });
    request.bodyBytes = bytes;
    final streamed = await _http.send(request).timeout(timeout);
    final response = await http.Response.fromStream(streamed).timeout(timeout);
    final payload = _decodeResponse(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AssetFlowApiException(
        _errorMessage(payload),
        statusCode: response.statusCode,
        payload: payload,
      );
    }
    if (payload is! Map) {
      throw const AssetFlowApiException('Invalid attachment upload response.');
    }
    return Map<String, dynamic>.from(payload);
  }

  Future<Uint8List> downloadAttachmentBytes(String id) async {
    final response = await _http.get(
      _resolveApiPath('/api/v1/attachments/${Uri.encodeComponent(id)}/content'),
      headers: {
        'Accept': 'application/octet-stream',
        'Authorization': 'Bearer ${await _requiredAccessToken()}',
      },
    ).timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final payload = _decodeResponse(response);
      throw AssetFlowApiException(
        _errorMessage(payload),
        statusCode: response.statusCode,
        payload: payload,
      );
    }
    return Uint8List.fromList(response.bodyBytes);
  }

  Future<void> deleteAttachment(String id) async {
    final request = http.Request(
      'DELETE',
      _resolveApiPath('/api/v1/attachments/${Uri.encodeComponent(id)}'),
    );
    request.headers['Authorization'] =
        'Bearer ${await _requiredAccessToken()}';
    final streamed = await _http.send(request).timeout(timeout);
    final response = await http.Response.fromStream(streamed).timeout(timeout);
    final payload = _decodeResponse(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AssetFlowApiException(
        _errorMessage(payload),
        statusCode: response.statusCode,
        payload: payload,
      );
    }
  }

  dynamic _decodeResponse(http.Response response) {
    if (response.body.trim().isEmpty) return null;
    try {
      return jsonDecode(response.body);
    } on FormatException {
      return response.body;
    }
  }

  String _errorMessage(dynamic payload) => payload is Map
      ? (payload['message'] ?? payload['title'] ?? payload['detail'] ?? 'Request failed').toString()
      : (payload?.toString().isNotEmpty == true
          ? payload.toString()
          : 'Request failed');

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    bool authenticated = true,
  }) async {
    if (!isConfigured) {
      throw const AssetFlowApiException('Asset Flow API URL is not configured.');
    }

    final uri = _resolveApiPath(path);
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json';
    if (authenticated) {
      headers['Authorization'] = 'Bearer ${await _requiredAccessToken()}';
    }

    final encodedBody = body == null ? null : jsonEncode(body);
    late final http.Response response;
    if (method == 'GET') {
      response = await _http.get(uri, headers: headers).timeout(timeout);
    } else if (method == 'POST') {
      response = await _http.post(uri, headers: headers, body: encodedBody).timeout(timeout);
    } else if (method == 'PUT') {
      response = await _http.put(uri, headers: headers, body: encodedBody).timeout(timeout);
    } else if (method == 'DELETE') {
      response = await _http.delete(uri, headers: headers).timeout(timeout);
    } else {
      throw AssetFlowApiException('Unsupported HTTP method: $method');
    }

    final payload = _decodeResponse(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (response.statusCode == 401) await signOut();
      throw AssetFlowApiException(
        _errorMessage(payload),
        statusCode: response.statusCode,
        payload: payload,
      );
    }
    return payload;
  }

  Future<void> _saveToken(Map<String, dynamic> result) async {
    final token = result['accessToken'];
    if (token is! String || token.isEmpty) {
      throw const AssetFlowApiException('The API did not return an access token.');
    }
    await _storage.write(key: _tokenKey, value: token);
  }

  Map<String, dynamic> _asMap(dynamic value) {
    if (value is! Map) {
      throw const AssetFlowApiException('Invalid API object response.');
    }
    return Map<String, dynamic>.from(value);
  }
}

class AssetFlowApiException implements Exception {
  const AssetFlowApiException(this.message, {this.statusCode, this.payload});
  final String message;
  final int? statusCode;
  final Object? payload;

  @override
  String toString() =>
      statusCode == null ? message : '$message (HTTP $statusCode)';
}
