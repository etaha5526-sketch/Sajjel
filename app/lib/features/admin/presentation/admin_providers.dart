import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/domain/admin_repository.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

/// Overridden in `main_admin.dart`, and in tests with a fake.
final adminRepositoryProvider = Provider<AdminRepository>(
  (ref) => throw UnimplementedError('Overridden in main_admin'),
);

final FutureProvider<Result<DashboardStats>> dashboardProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(adminRepositoryProvider).dashboard(),
    );

final FutureProvider<Result<List<JobProblem>>> problemsProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(adminRepositoryProvider).problems(),
    );

final FutureProvider<Result<List<DeletionRequest>>> deletionsProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(adminRepositoryProvider).deletions(),
    );

final FutureProvider<Result<PlatformRevenue>> adminBillingProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(adminRepositoryProvider).billing(),
    );

final FutureProviderFamily<Result<Invoice>, String> adminInvoiceProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(adminRepositoryProvider).invoice(id),
    );

final FutureProvider<Result<WhatsappOverview>> whatsappProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(adminRepositoryProvider).whatsapp(),
    );

final FutureProviderFamily<Result<CenterDetails>, String> centerProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(adminRepositoryProvider).center(id),
    );

final FutureProviderFamily<Result<StudentDetails>, String> studentProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(adminRepositoryProvider).student(id),
    );

final FutureProvider<Result<List<PlatformPlan>>> plansProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(adminRepositoryProvider).plans(),
    );
