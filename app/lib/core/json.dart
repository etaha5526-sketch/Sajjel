/// A row or object as the server returns it.
typedef Json = Map<String, Object?>;

/// Parses a JSON list; null counts as empty.
List<T> jsonList<T>(Object? value, T Function(Json) parse) => [
  for (final item in value as List? ?? const []) parse(item as Json),
];

/// Added to answers kept on the phone.
const savedAtKey = '_saved_at';

/// When this answer was kept; null for one that just came from the server.
DateTime? savedAt(Json json) => switch (json[savedAtKey]) {
  final String at => DateTime.parse(at),
  _ => null,
};
