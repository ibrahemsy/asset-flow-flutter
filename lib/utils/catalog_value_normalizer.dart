/// Shared normalization for catalog values persisted by Asset Flow.
///
/// Trims surrounding whitespace, ignores empty values, and compares values
/// case-insensitively while preserving the spelling of the first occurrence.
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
