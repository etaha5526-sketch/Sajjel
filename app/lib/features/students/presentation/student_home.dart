import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/catalog/presentation/schedule_text.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// The student's start: his card to show at the door, and his subjects.
class StudentHome extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AsyncResultView(
      value: ref.watch(studentHomeProvider),
      onRetry: () => ref.invalidate(studentHomeProvider),
      builder: (context, home) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                spacing: 8,
                children: [
                  Text(home.centerName, style: theme.textTheme.titleMedium),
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
                  Text(l10n.studentNumberLabel),
                  Text(
                    '${home.card.number}',
                    style: theme.textTheme.displaySmall,
                  ),
                  ?switch (home.card.grade) {
                    final g? => Text(g),
                    null => null,
                  },
                ],
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.how_to_reg),
              title: Text(l10n.myAttendance),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AttendanceRoutes.mine),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.insights),
              title: Text(l10n.myGrades),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(ExamRoutes.mine),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.receipt_long),
              title: Text(l10n.myAccount),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(PaymentRoutes.mine),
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
    );
  }
}
