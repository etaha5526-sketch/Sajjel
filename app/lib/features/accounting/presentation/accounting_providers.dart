import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/accounting/domain/accounting_models.dart';
import 'package:centers_app/features/accounting/domain/accounting_repository.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

abstract final class AccountingRoutes {
  static const center = '/accounts';
  static String teacher(String id) => '$center/teacher/$id';
  static const mine = '/my-accounts';
  static String mineIn(String centerId) => '$mine/$centerId';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final accountingRepositoryProvider = Provider<AccountingRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// Days are `yyyy-MM-dd`.
typedef ReportQuery = ({
  String centerId,
  String teacherId,
  String from,
  String to,
});

/// By the first day of the month. Loads again after every payment.
final FutureProviderFamily<Result<CenterMonth>, String> centerMonthProvider =
    FutureProvider.autoDispose.family((ref, month) {
      ref.watch(moneyVersionProvider);
      return ref.watch(accountingRepositoryProvider).centerMonth(month);
    });

final FutureProviderFamily<Result<MyDues>, String> myDuesProvider =
    FutureProvider.autoDispose.family(
      (ref, month) => ref.watch(accountingRepositoryProvider).myDues(month),
    );

final FutureProviderFamily<Result<CalcReport>, ReportQuery> reportProvider =
    FutureProvider.autoDispose.family((ref, q) {
      ref.watch(moneyVersionProvider);
      return ref
          .watch(accountingRepositoryProvider)
          .report(q.centerId, q.teacherId, from: q.from, to: q.to);
    });
