import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/domain/teacher_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

abstract final class TeacherRoutes {
  static String center(String id) => '/teacher/centers/$id';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final teacherRepositoryProvider = Provider<TeacherRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

typedef CenterTeaching = ({
  List<TeacherInvitation> invitations,
  List<Agreement> agreements,
});

/// Invitations and shares of the signed-in user's center.
final FutureProvider<Result<CenterTeaching>> centerTeachingProvider =
    FutureProvider.autoDispose((ref) async {
      final centerId = ref.watch(centerIdProvider);
      if (centerId == null) return const Err(UnauthorizedFailure());
      final repo = ref.watch(teacherRepositoryProvider);
      final (invitations, agreements) = await (
        repo.invitations(centerId),
        repo.agreements(centerId),
      ).wait;
      return switch ((invitations, agreements)) {
        (Ok(value: final i), Ok(value: final a)) => Ok((
          invitations: i,
          agreements: a,
        )),
        (Err(:final failure), _) || (_, Err(:final failure)) => Err(failure),
      };
    });

/// The signed-in teacher's centers and open invitations.
final FutureProvider<Result<TeacherOverview>> teacherOverviewProvider =
    FutureProvider.autoDispose((ref) {
      final userId = ref.watch(
        authStatusProvider.select((s) => s is SignedIn ? s.userId : null),
      );
      return userId == null
          ? Future.syncValue(const Err(UnauthorizedFailure()))
          : ref.watch(teacherRepositoryProvider).overview(userId);
    });

String centerToday() => CenterTime().businessDate(DateTime.now());
