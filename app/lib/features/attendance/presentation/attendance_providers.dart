import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/domain/attendance_repository.dart';
import 'package:centers_app/features/attendance/domain/offline_attendance.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

abstract final class AttendanceRoutes {
  static String day(String centerId) => '/attendance/center/$centerId';
  static String report(String centerId) => '${day(centerId)}/report';
  static String session(String id) => '/attendance/session/$id';
  static String scan(String sessionId) => '${session(sessionId)}/scan';
  static String student(String id) => '/attendance/student/$id';
  static const mine = '/attendance/mine';
  static const unsent = '/attendance/unsent';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final attendanceRepositoryProvider = Provider<AttendanceRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// Overridden in `main_public.dart` when the phone can keep data safely.
final offlineAttendanceProvider = Provider<OfflineAttendance>(
  (ref) => const NoOfflineAttendance(),
);

/// What waits on this phone, and whether there is internet.
typedef Outbox = ({bool offline, List<LocalRecord> records});

final outboxProvider = NotifierProvider<OutboxNotifier, Outbox>(
  OutboxNotifier.new,
);

class OutboxNotifier extends Notifier<Outbox> {
  @override
  Outbox build() {
    final source = ref.watch(offlineAttendanceProvider);
    // Records belong to a user.
    ref.watch(
      authStatusProvider.select((s) => s is SignedIn ? s.userId : null),
    );
    Outbox now() => (offline: source.offline, records: source.records);
    final sub = source.changes.listen((_) => state = now());
    ref.onDispose(sub.cancel);
    return now();
  }
}

/// Loads again when the internet goes or comes back.
void _followInternet(Ref ref) =>
    ref.watch(outboxProvider.select((o) => o.offline));

/// A null date is today, with earlier sessions nobody closed.
typedef DayQuery = ({String centerId, String? date});

final FutureProviderFamily<Result<List<DaySession>>, DayQuery> dayProvider =
    FutureProvider.autoDispose.family((ref, q) {
      _followInternet(ref);
      return ref
          .watch(attendanceRepositoryProvider)
          .day(q.centerId, date: q.date);
    });

final FutureProviderFamily<Result<SessionSheet>, String> sheetProvider =
    FutureProvider.autoDispose.family((ref, id) {
      _followInternet(ref);
      return ref.watch(attendanceRepositoryProvider).sheet(id);
    });

typedef MonthQuery = ({String? studentId, Month month});

final FutureProviderFamily<Result<StudentMonth>, MonthQuery>
studentMonthProvider = FutureProvider.autoDispose.family(
  (ref, q) =>
      ref.watch(attendanceRepositoryProvider).student(q.studentId, q.month),
);

typedef TotalsQuery = ({
  String centerId,
  Month month,
  String? subjectId,
  bool absentOnly,
});

final FutureProviderFamily<Result<List<StudentTotals>>, TotalsQuery>
totalsProvider = FutureProvider.autoDispose.family(
  (ref, q) => ref
      .watch(attendanceRepositoryProvider)
      .totals(
        q.centerId,
        q.month,
        subjectId: q.subjectId,
        absentOnly: q.absentOnly,
      ),
);

/// The subjects the user may choose from: all of his center's, or a teacher's
/// own ones there.
List<Subject> attendanceSubjects(WidgetRef ref, String centerId) =>
    ref.watch(centerIdProvider) == centerId
    ? loadedOrEmpty(ref.watch(subjectsProvider))
    : switch (ref.watch(teacherOverviewProvider).value) {
        Ok(:final value) => [
          for (final c in value.centers)
            if (c.id == centerId) ...c.subjects,
        ],
        _ => const [],
      };

String sessionTime(AppLocalizations l10n, ClassSession s) {
  final time = CenterTime();
  return l10n.sessionTime(
    time.time(s.startsAt, l10n.localeName),
    time.time(s.endsAt, l10n.localeName),
  );
}

String statusText(AppLocalizations l10n, AttendanceStatus? status) =>
    switch (status) {
      AttendanceStatus.present => l10n.attendancePresent,
      AttendanceStatus.absent => l10n.attendanceAbsent,
      AttendanceStatus.excused => l10n.attendanceExcused,
      null => l10n.notRecorded,
    };

String countsText(AppLocalizations l10n, AttendanceCounts c) => [
  l10n.presentCount(c.present),
  l10n.absentCount(c.absent),
  if (c.excused > 0) l10n.excusedCount(c.excused),
].join(' · ');
