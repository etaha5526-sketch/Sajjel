import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The loading, error and empty states every screen must have (CLAUDE.md
/// §11). Data already on screen stays while it reloads.
class AsyncResultView<T> extends StatelessWidget {
  const new({
    required this.value,
    required this.onRetry,
    required this.builder,
    this.isEmpty,
    this.empty,
    super.key,
  });

  final AsyncValue<Result<T>> value;
  final VoidCallback onRetry;
  final Widget Function(BuildContext context, T data) builder;
  final bool Function(T data)? isEmpty;

  /// Shown when [isEmpty] says so, usually an [EmptyView].
  final Widget? empty;

  @override
  Widget build(BuildContext context) => switch (value) {
    AsyncValue(value: Ok(value: final data)) =>
      (isEmpty?.call(data) ?? false)
          ? empty ?? const EmptyView()
          : builder(context, data),
    AsyncValue(value: Err(:final failure)) => ErrorView(
      failure: failure,
      onRetry: onRetry,
    ),
    AsyncError() => ErrorView(
      failure: const UnexpectedFailure(),
      onRetry: onRetry,
    ),
    _ => const Center(child: CircularProgressIndicator()),
  };
}

class ErrorView extends StatelessWidget {
  const new({required this.failure, required this.onRetry, super.key});

  final Failure failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _StateColumn(
      icon: failure is NetworkFailure ? Icons.wifi_off : Icons.error_outline,
      text: failureMessage(l10n, failure),
      action: OutlinedButton(onPressed: onRetry, child: Text(l10n.retry)),
    );
  }
}

class EmptyView extends StatelessWidget {
  const new({this.message, this.action, super.key});

  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => _StateColumn(
    icon: Icons.inbox_outlined,
    text: message ?? AppLocalizations.of(context).emptyList,
    action: action,
  );
}

class _StateColumn extends StatelessWidget {
  const new({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        Icon(icon, size: 40, color: Theme.of(context).colorScheme.outline),
        Semantics(
          liveRegion: true,
          child: Text(text, textAlign: TextAlign.center),
        ),
        ?action,
      ],
    ),
  );
}
