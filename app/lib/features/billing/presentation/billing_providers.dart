import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/billing/domain/billing_models.dart';
import 'package:centers_app/features/billing/domain/billing_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

abstract final class BillingRoutes {
  static const home = '/billing';
  static const invoices = '$home/invoices';
  static String invoice(String id) => '$invoices/$id';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final billingRepositoryProvider = Provider<BillingRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

final FutureProvider<Result<BillingDue>> billingDueProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(billingRepositoryProvider).due(),
    );

final FutureProvider<Result<BillingMonth>> billingMonthProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(billingRepositoryProvider).month(),
    );

final FutureProviderFamily<Result<Invoice>, String> invoiceProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(billingRepositoryProvider).invoice(id),
    );
