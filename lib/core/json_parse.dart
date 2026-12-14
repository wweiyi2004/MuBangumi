/// Lightweight JSON/error parsing helpers shared across models and parsers.
Map<String, dynamic> jsonMap(Object? value) {
  if (value is Map<String, dynamic>) return Map<String, dynamic>.from(value);
  if (value is Map) return value.map((k, v) => MapEntry(k.toString(), v));
  return <String, dynamic>{};
}

Map<String, dynamic>? jsonMapOrNull(Object? value, {bool nonEmpty = false}) {
  if (value is! Map) return null;
  final map = jsonMap(value);
  return nonEmpty && map.isEmpty ? null : map;
}

List<dynamic> jsonList(Object? value) => value is List ? value : const [];

List<Map<String, dynamic>> jsonMapList(Object? value) =>
    jsonList(value).map(jsonMapOrNull).whereType<Map<String, dynamic>>().toList();

String jsonString(Object? value, {String fallback = '', bool trim = true}) {
  if (value == null) return fallback;
  final raw = value.toString();
  final text = trim ? raw.trim() : raw;
  return text.isEmpty ? fallback : text;
}

int jsonInt(Object? value, {int fallback = 0}) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

double jsonDouble(Object? value, {double fallback = 0}) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? fallback;
}

DateTime? jsonDateTime(Object? value) {
  if (value is num) {
    final raw = value.toInt();
    if (raw <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(raw < 100000000000 ? raw * 1000 : raw);
  }
  if (value is String && value.trim().isNotEmpty) {
    final text = value.trim();
    final numeric = num.tryParse(text);
    if (numeric != null) return jsonDateTime(numeric);
    return DateTime.tryParse(text);
  }
  return null;
}

/// Strips leading `Exception:` / `FooException:` wrappers for user display.
String cleanErrorMessage(Object error, {String fallback = ''}) {
  final text = error.toString().replaceFirst(RegExp(r'^[A-Za-z0-9_]*Exception:\s*'), '').trim();
  return text.isEmpty ? fallback : text;
}
