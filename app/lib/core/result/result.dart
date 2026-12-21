import 'package:centers_app/core/error/failure.dart';

/// Outcome of a repository call: a value or a typed [Failure]. Repositories
/// never throw to the UI (CLAUDE.md §3).
sealed class Result<T> {
  const new();
}

final class Ok<T> extends Result<T> {
  const new(this.value);

  final T value;
}

final class Err<T> extends Result<T> {
  const new(this.failure);

  final Failure failure;
}
