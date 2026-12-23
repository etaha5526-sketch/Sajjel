import 'package:centers_app/core/money/percent.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:centers_app/features/attendance/presentation/offline_bar.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/dashboards/presentation/teacher_dashboard.dart';
import 'package:centers_app/features/home/presentation/home_page.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The teacher's start: what waits for an answer, then the day.
class TeacherHome extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return HomePage(
      title: l10n.roleTeacher,
      onRefresh: () => ref
        ..invalidate(teacherOverviewProvider)
        ..invalidate(teacherDashboardProvider),
      header: (profile) => switch (profile?.teacherCode) {
        final code? => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            CodeChip(
              label: l10n.teacherIdLabel,
              code: code,
              tooltip: l10n.copy,
              onCopy: () => copyText(context, code),
            ),
            Text(
              l10n.teacherIdHint,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AppColors.white),
            ),
          ],
        ),
        null => const SizedBox.shrink(),
      },
      children: [
        const OfflineBar(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: AsyncResultView(
            value: ref.watch(teacherOverviewProvider),
            onRetry: () => ref.invalidate(teacherOverviewProvider),
            builder: (context, overview) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final c in overview.centers)
                  if (overview.changedShares.contains(c.id))
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.info_outline),
                        title: Text(l10n.shareChanged(c.name)),
                        onTap: () => context.push(TeacherRoutes.center(c.id)),
                      ),
                    ),
                if (overview.changedShares.isNotEmpty)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      onPressed: () async {
                        final id = overview.lastNoticeId;
                        if (id == null) return;
                        await ref
                            .read(teacherRepositoryProvider)
                            .markNoticesRead(id);
                        ref.invalidate(teacherOverviewProvider);
                      },
                      child: Text(l10n.understood),
                    ),
                  ),
                if (overview.invitations.isNotEmpty)
                  SectionTitle(l10n.invitationsTitle),
                for (final i in overview.invitations) _Invitation(i),
                if (overview.centers.isEmpty)
                  EmptyView(message: l10n.noMyCenters)
                else
                  const TeacherDashboardView(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The centers the teacher works with; each opens its own pages.
class TeacherCentersPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return DataPage<TeacherOverview>(
      title: l10n.myCenters,
      value: ref.watch(teacherOverviewProvider),
      onRefresh: () => ref.invalidate(teacherOverviewProvider),
      isEmpty: (o) => o.centers.isEmpty,
      emptyMessage: l10n.noMyCenters,
      builder: (context, overview) => [
        const SizedBox(height: 10),
        for (final (i, c) in overview.centers.indexed)
          Entrance(
            index: i,
            child: Card(
              margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.all(12),
                leading: const IconBadge(
                  Icons.storefront_rounded,
                  AppAccent.green,
                ),
                title: Text(c.name),
                subtitle: Text(l10n.subjectsCount(c.subjects.length)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(TeacherRoutes.center(c.id)),
              ),
            ),
          ),
      ],
    );
  }
}

class _Invitation extends ConsumerStatefulWidget {
  const new(this.invitation);

  final TeacherInvitation invitation;

  @override
  ConsumerState<_Invitation> createState() => _InvitationState();
}

class _InvitationState extends ConsumerState<_Invitation> {
  bool _busy = false;

  Future<void> _respond({required bool accept}) async {
    final l10n = AppLocalizations.of(context);
    final i = widget.invitation;
    final action = accept ? l10n.accept : l10n.reject;
    final sure = await confirmAction(
      context,
      title: action,
      body: accept
          ? l10n.acceptBody(i.centerName, _terms(l10n))
          : l10n.rejectBody(i.centerName),
      action: action,
    );
    if (!sure || !mounted || _busy) return;
    setState(() => _busy = true);
    final result = await ref
        .read(teacherRepositoryProvider)
        .respond(i.id, accept: accept);
    if (!mounted) return;
    setState(() => _busy = false);
    reportResult(context, result, l10n.saved, conflict: l10n.invitationClosed);
    ref.invalidate(teacherOverviewProvider);
  }

  String _terms(AppLocalizations l10n) => switch (widget.invitation.shareBp) {
    final int share => l10n.shareLine(percentText(share)),
    null => l10n.noShareYet,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(
              widget.invitation.centerName,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(_terms(l10n)),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _respond(accept: false),
                  child: Text(l10n.reject),
                ),
                FilledButton(
                  onPressed: _busy ? null : () => _respond(accept: true),
                  child: Text(l10n.accept),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
