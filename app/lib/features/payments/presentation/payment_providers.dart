import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/domain/payment_repository.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:intl/intl.dart';

abstract final class PaymentRoutes {
  static const mine = '/money/mine';
  static const receipts = '/money/receipts';
  static const dues = '/money/dues';
  static const renewals = '/money/renewals';
  static String account(String studentId) => '/money/student/$studentId';

  /// [renew] is a subscription to repeat, or [subject] what he needs now.
  static String sell(String studentId, {String? renew, String? subject}) =>
      '${account(studentId)}/sell'
      '${renew == null ? '' : '?renew=$renew'}'
      '${subject == null ? '' : '?subject=$subject'}';
  static String receipt(List<String> ids) => '$receipts/${ids.join(',')}';
  static String receiptsOf(String studentId) =>
      '${account(studentId)}/receipts';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final paymentRepositoryProvider = Provider<PaymentRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// Overridden like the repository.
final receiptOutputProvider = Provider<ReceiptOutput>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// Null is the signed-in student himself.
final FutureProviderFamily<Result<StudentAccount>, String?> accountProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(paymentRepositoryProvider).account(id),
    );

/// Receipt ids joined with commas, as in the route.
final FutureProviderFamily<Result<List<Receipt>>, String> receiptProvider =
    FutureProvider.autoDispose.family(
      (ref, ids) =>
          ref.watch(paymentRepositoryProvider).receipts(ids.split(',')),
    );

/// Goes up after every payment or sale, so open lists load again.
final moneyVersionProvider = NotifierProvider<MoneyVersion, int>(
  MoneyVersion.new,
);

class MoneyVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

void moneyChanged(WidgetRef ref) {
  ref.read(moneyVersionProvider.notifier).bump();
  ref
    ..invalidate(accountProvider)
    ..invalidate(receiptProvider);
}

/// Who may open a student's account.
bool canSeeAccount(WidgetRef ref) =>
    canDo(ref, StaffPermission.paymentsCollect) ||
    canDo(ref, StaffPermission.paymentsVoid) ||
    canDo(ref, StaffPermission.accountingView);

extension MoneyText on AppLocalizations {
  String money(Money amount) => amount.format(locale: localeName);

  /// A calendar day of the center, `yyyy-MM-dd`.
  String day(String date) =>
      DateFormat.yMMMd(localeName).format(DateTime.parse(date));

  String method(PaymentMethod m) => switch (m) {
    PaymentMethod.cash => methodCash,
    PaymentMethod.wallet => methodWallet,
    PaymentMethod.bank => methodBank,
    PaymentMethod.other => methodOther,
  };
}
