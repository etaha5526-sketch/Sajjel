import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:material_ui/material_ui.dart';

/// Scrolling list that loads the next page as the end comes near. Give it a
/// new key (for example the search text) to start over.
class PagedList<T> extends StatefulWidget {
  const new({
    required this.load,
    required this.pageSize,
    required this.itemBuilder,
    this.emptyMessage,
    super.key,
  });

  /// Loads the rows after [T], or the first page for null.
  final Future<Result<List<T>>> Function(T? after) load;

  /// A shorter page is the last one.
  final int pageSize;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final String? emptyMessage;

  @override
  State<PagedList<T>> createState() => PagedListState<T>();
}

class PagedListState<T> extends State<PagedList<T>> {
  List<T> _items = [];
  bool _loading = false;
  bool _done = false;
  Failure? _failure;
  int _round = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_next());
  }

  /// Starts again from the first page, for example after a change.
  Future<void> refresh() {
    _round++;
    _loading = false;
    _done = false;
    return _next(reset: true);
  }

  Future<void> _next({bool reset = false}) async {
    if (_loading || _done) return;
    _loading = true;
    final round = _round;
    setState(() => _failure = null);
    final result = await widget.load(
      reset || _items.isEmpty ? null : _items.last,
    );
    // An answer that belongs to an older round is dropped.
    if (!mounted || round != _round) return;
    setState(() {
      _loading = false;
      switch (result) {
        case Ok(:final value):
          _items = reset ? value : [..._items, ...value];
          _done = value.length < widget.pageSize;
        case Err(:final failure):
          _failure = failure;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final failure = _failure;
    if (_items.isEmpty) {
      if (failure != null) {
        return Center(
          child: ErrorView(failure: failure, onRetry: _next),
        );
      }
      return _done
          ? Center(child: EmptyView(message: widget.emptyMessage))
          : const Skeleton(rows: 7);
    }
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: _items.length + (_done ? 0 : 1),
        itemBuilder: (context, i) {
          if (i < _items.length) return widget.itemBuilder(context, _items[i]);
          if (failure != null) {
            return ErrorView(failure: failure, onRetry: _next);
          }
          // Reached the end: fetch after this frame.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_next());
          });
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        },
      ),
    );
  }
}

/// Search box that reports after the user stops typing.
class SearchField extends StatefulWidget {
  const new({required this.label, required this.onChanged, super.key});

  final String label;
  final ValueChanged<String> onChanged;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    child: TextField(
      autocorrect: false,
      textInputAction: TextInputAction.search,
      inputFormatters: const [WesternDigits()],
      decoration: InputDecoration(
        labelText: widget.label,
        prefixIcon: const Icon(Icons.search),
      ),
      onChanged: (text) {
        _debounce?.cancel();
        _debounce = Timer(
          const Duration(milliseconds: 400),
          () => widget.onChanged(text.trim()),
        );
      },
    ),
  );
}
