import 'dart:async';

import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show StreamProviderFamily;

abstract final class DashboardRoutes {
  static const center = '/dashboard';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final dashboardRepositoryProvider = Provider<DashboardRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// By first and last day.
final StreamProviderFamily<Result<CenterDashboard>, (String, String)>
centerDashboardProvider = StreamProvider.autoDispose.family((ref, days) {
  ref
    ..watch(moneyVersionProvider)
    // Never the figures of the one who was signed in before.
    ..watch(authStatusProvider.select((s) => s is SignedIn ? s.userId : null));
  // Going back and forth between the main pages asks the server once a minute.
  final keep = ref.keepAlive();
  final timer = Timer(const Duration(minutes: 1), keep.close);
  ref.onDispose(timer.cancel);
  return ref.watch(dashboardRepositoryProvider).center(days.$1, days.$2);
});

final StreamProvider<Result<TeacherDashboard>> teacherDashboardProvider =
    StreamProvider.autoDispose(
      (ref) => ref.watch(dashboardRepositoryProvider).teacher(),
    );
