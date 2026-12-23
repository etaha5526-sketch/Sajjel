import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:centers_app/core/widgets/stat_grid.dart';
import 'package:centers_app/core/widgets/stat_tiles.dart';
import 'package:centers_app/features/catalog/presentation/schedule_text.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/home/presentation/home_page.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// The student's start: his card to show at the door, and his subjects.
class StudentHome extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final time = CenterTime();
    return HomePage(
      title: l10n.roleStudent,
      onRefresh: () => ref.invalidate(studentHomeProvider),
      children: [
        AsyncResultView(
          value: ref.watch(studentHomeProvider),
          onRetry: () => ref.invalidate(studentHomeProvider),
          builder: (context, home) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SavedNote(home.saved),
              Entrance(child: _MyCard(home)),
              if (attendanceRate(home.present, home.absent) case final rate?)
                Card(
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      spacing: 16,
                      children: [
                        RateRing(
                          percent: rate,
                          label: gradePercent(rate),
                          size: 72,
                        ),
                        Expanded(
                          child: Text(
                            l10n.attendanceCounts(home.present, home.absent),
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              SectionTitle(l10n.nextSessions),
              if (home.nextSessions.isEmpty)
                ListTile(title: Text(l10n.noNextSessions)),
              for (final s in home.nextSessions)
                ListTile(
                  leading: const Icon(Icons.schedule),
                  title: Text(s.subject),
                  subtitle: Text(
                    '${time.date(s.startsAt, l10n.localeName)} · '
                    '${time.time(s.startsAt, l10n.localeName)}',
                  ),
                ),
              SectionTitle(l10n.mySubscriptions),
              if (home.subscriptions.isEmpty)
                ListTile(title: Text(l10n.noLiveSubscriptions)),
              for (final s in home.subscriptions)
                ListTile(
                  leading: Icon(
                    s.ending ? Icons.warning_amber : Icons.verified,
                  ),
                  title: Text(s.title),
                  subtitle: Text(
                    [
                      if (s.ending) l10n.endingSoon,
                      if (s.sessionsLeft case final n?) l10n.sessionsLeft(n),
                      l10n.endsOnLine(l10n.day(s.endsOn)),
                    ].join('\n'),
                  ),
                ),
              if (home.grades.isNotEmpty) SectionTitle(l10n.lastGrades),
              for (final g in home.grades)
                ListTile(
                  title: Text('${g.subject} · ${g.title}'),
                  subtitle: g.rank == null
                      ? null
                      : Text(rankText(l10n, (rank: g.rank!, tied: g.tied))),
                  trailing: Text(
                    g.score == null
                        ? l10n.didNotSit
                        : '${scoreText(g.score!)} / ${scoreText(g.max)}',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              SectionTitle(l10n.mySubjects),
              if (home.subjects.isEmpty)
                ListTile(title: Text(l10n.mySubjectsEmpty)),
              for (final s in home.subjects)
                ListTile(
                  title: Text(s.name),
                  subtitle: Text(
                    [
                      [?s.teacher, ?s.group].join(' · '),
                      for (final slot in s.slots) slotText(l10n, slot),
                    ].where((line) => line.isNotEmpty).join('\n'),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The same card the center prints, large enough to be read from the screen.
class _MyCard extends StatelessWidget {
  const new(this.home);

  final StudentHomeData home;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                colors: [AppColors.primary, AppColors.primaryBright],
              ),
              border: Border(
                bottom: BorderSide(color: AppColors.accent, width: 3),
              ),
            ),
            child: Row(
              spacing: 12,
              children: [
                const Icon(Icons.storefront_rounded, color: AppColors.accent),
                Expanded(
                  child: Text(
                    home.centerName,
                    style: text.titleMedium?.copyWith(
                      color: AppColors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              spacing: 12,
              children: [
                Text(
                  home.card.name,
                  textAlign: TextAlign.center,
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                if (home.card.grade case final grade?) Text(grade),
                Semantics(
                  label: l10n.myCardQr,
                  image: true,
                  container: true,
                  excludeSemantics: true,
                  child: QrImageView(
                    data: home.card.qr,
                    size: 220,
                    backgroundColor: Colors.white,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                  ),
                ),
                MergeSemantics(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.tint,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Wrap(
                      spacing: 12,
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(l10n.studentNumberLabel),
                        Text(
                          '${home.card.number}',
                          style: text.headlineMedium?.copyWith(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
