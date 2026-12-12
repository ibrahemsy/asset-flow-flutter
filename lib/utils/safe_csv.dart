/// CSV cell encoder that prevents spreadsheet formula execution.
/// Prefixes potentially executable leading characters with an apostrophe,
/// then applies RFC 4180 quote escaping.
String encodeSafeCsvCell(String value) {
  final safe = RegExp(r'^\\s*[=+\\-@\\t\\r]').hasMatch(value)
      ? "'$value"
      : value;
  return '""' + safe.replaceAll('"', '""') + '"';
}
