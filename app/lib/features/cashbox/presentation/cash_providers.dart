import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/cashbox/domain/cash_models.dart';
import 'package:centers_app/features/cashbox/domain/cash_repository.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

abstract final class CashRoutes {
  static const box = '/cashbox';
  static const entries = '$box/entries';
  static const close = '$box/close';
  static const days = '$box/days';
  static const report = '$box/report';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final cashRepositoryProvider = Provider<CashRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// Loads again after every payment and every entry.
final FutureProvider<Result<CashToday>> cashTodayProvider =
    FutureProvider.autoDispose<Result<CashToday>>((ref) {
      ref.watch(moneyVersionProvider);
      return ref.watch(cashRepositoryProvider).today();
    });

/// By the day to close.
final FutureProviderFamily<Result<CashDrawer>, String> closePreviewProvider =
    FutureProvider.autoDispose.family((ref, day) {
      ref.watch(moneyVersionProvider);
      return ref.watch(cashRepositoryProvider).preview(day);
    });

final FutureProviderFamily<Result<CashReport>, (String, String)>
cashReportProvider = FutureProvider.autoDispose.family((ref, days) {
  ref.watch(moneyVersionProvider);
  return ref.watch(cashRepositoryProvider).report(days.$1, days.$2);
});

extension CashText on AppLocalizations {
  String cashKind(CashKind kind) => switch (kind) {
    CashKind.payment => cashPayments,
    CashKind.income => cashOtherIncome,
    CashKind.expense => cashExpenses,
    CashKind.payout => cashPayouts,
    CashKind.transfer => cashTransfers,
  };

  String cashDifference(Money difference) => difference.isZero
      ? cashExact
      : difference.isNegative
      ? cashShort(money(-difference))
      : cashOver(money(difference));

  /// Keeps the minus sign in front of the number in Arabic text.
  String signed(Money amount) =>
      amount.isNegative ? '\u200E${money(amount)}' : money(amount);

  String cashType(CashType type) => switch (type) {
    CashType.expense => addExpense,
    CashType.income => addIncome,
    CashType.putIn => putCashIn,
    CashType.takeOut => takeCashOut,
  };
}
