import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// A page showing one loaded value as a list: pull to refresh, loading,
/// error and empty states.
class DataPage<T> extends StatelessWidget {
  const new({
    required this.title,
    required this.value,
    required this.onRefresh,
    required this.builder,
    this.isEmpty,
    this.emptyMessage,
    this.actions,
    this.addLabel,
    this.onAdd,
    this.header,
    super.key,
  });

  final String title;
  final AsyncValue<Result<T>> value;
  final VoidCallback onRefresh;
  final List<Widget> Function(BuildContext context, T data) builder;
  final bool Function(T data)? isEmpty;
  final String? emptyMessage;
  final List<Widget>? actions;
  final String? addLabel;

  /// Shows the add button when set.
  final VoidCallback? onAdd;

  /// Stays above the list, whatever it shows.
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final add = onAdd;
    final loaded = value.value;
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      floatingActionButton: add == null
          ? null
          : FloatingActionButton.extended(
              onPressed: add,
              icon: const Icon(Icons.add),
              label: Text(addLabel ?? ''),
            ),
      body: SafeArea(
        child: Column(
          children: [
            ?header,
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async => onRefresh(),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  // Room for the add button under the last row.
                  padding: const EdgeInsets.only(bottom: 96),
                  children:
                      loaded is Ok<T> && !(isEmpty?.call(loaded.value) ?? false)
                      ? builder(context, loaded.value)
                      : [
                          AsyncResultView(
                            value: value,
                            onRetry: onRefresh,
                            isEmpty: isEmpty,
                            empty: EmptyView(message: emptyMessage),
                            builder: (_, _) => const SizedBox.shrink(),
                          ),
                        ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
