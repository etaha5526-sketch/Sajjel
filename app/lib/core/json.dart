/// A row or object as the server returns it.
typedef Json = Map<String, Object?>;

/// Parses a JSON list; null counts as empty.
List<T> jsonList<T>(Object? value, T Function(Json) parse) => [
  for (final item in value as List? ?? const []) parse(item as Json),
];
