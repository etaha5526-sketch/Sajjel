import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/hub.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/widgets/account_menu.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

final FutureProvider<Result<Profile>> profileProvider =
    FutureProvider.autoDispose<Result<Profile>>(
      (ref) => ref.watch(authRepositoryProvider).myProfile(),
    );

/// The first page of every role: a green top with the name and the day, then
/// what the role needs first.
class HomePage extends ConsumerWidget {
  const new({
    required this.title,
    required this.onRefresh,
    required this.children,
    this.lines = const [],
    this.header,
    super.key,
  });

  final String title;
  final VoidCallback onRefresh;

  /// Under the name.
  final List<String> lines;

  /// Below [lines], still on green.
  final Widget Function(Profile? profile)? header;

  /// Each keeps its own distance from the edges.
  final List<Widget> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(profileProvider);
    final profile = switch (value.value) {
      Ok(:final value) => value,
      _ => null,
    };
    final failed = value.hasError || value.value is Err;
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: const [AccountMenu()]),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(profileProvider);
          onRefresh();
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            HomeHeader(
              hello: DateFormat.MMMMEEEEd(l10n.localeName)
                  .format(CenterTime().local(DateTime.now())),
              title: profile == null ? '' : l10n.helloName(profile.displayName),
              lines: lines,
              child: header?.call(profile),
            ),
            if (failed)
              AsyncResultView(
                value: value,
                onRetry: () => ref.invalidate(profileProvider),
                builder: (_, _) => const SizedBox.shrink(),
              ),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// A code on the green top, copied with one tap.
class CodeChip extends StatelessWidget {
  const new({
    required this.label,
    required this.code,
    required this.onCopy,
    required this.tooltip,
    super.key,
  });

  final String label;
  final String code;
  final VoidCallback onCopy;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: Colors.white.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onCopy,
          child: Tooltip(
            message: tooltip,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    label,
                    style: text.bodyMedium?.copyWith(color: Colors.white),
                  ),
                  Text(
                    code,
                    textDirection: TextDirection.ltr,
                    style: text.titleMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const Icon(Icons.copy_rounded, color: Colors.white, size: 18),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
