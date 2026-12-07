/// Parses the row returned by public.get_my_pending_admin_handover().
/// The RPC intentionally returns at most one row for the authenticated email.
Map<String, dynamic>? decodeMyPendingAdminHandover(dynamic value) {
  if (value is! List || value.isEmpty) return null;
  final first = value.first;
  if (first is! Map) {
    throw const FormatException('بيانات طلب تسليم الإدارة غير صالحة');
  }
  final row = Map<String, dynamic>.from(first);
  final requestId = (row['request_id'] ?? '').toString().trim();
  if (requestId.isEmpty) {
    throw const FormatException('طلب تسليم الإدارة لا يحتوي على معرّف');
  }
  row['request_id'] = requestId;
  return row;
}
