import 'package:centers_app/app/bootstrap.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/data/supabase_admin_repository.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/payments/data/receipt_pdf.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';

/// Entrypoint of the admin flavor (distributed privately, never on stores).
Future<void> main() => bootstrap(
  flavor: AppFlavor.admin,
  routerProvider: adminRouterProvider,
  overrides: (gateway, _) => [
    adminRepositoryProvider.overrideWithValue(SupabaseAdminRepository(gateway)),
    receiptOutputProvider.overrideWithValue(const DeviceReceiptOutput()),
  ],
);
