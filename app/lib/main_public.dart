import 'package:centers_app/app/background_sync.dart';
import 'package:centers_app/app/bootstrap.dart';
import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/offline/local_store.dart';
import 'package:centers_app/features/accounting/data/supabase_accounting_repository.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/attendance/data/offline_attendance_repository.dart';
import 'package:centers_app/features/attendance/data/supabase_attendance_repository.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/billing/data/supabase_billing_repository.dart';
import 'package:centers_app/features/billing/presentation/billing_providers.dart';
import 'package:centers_app/features/cashbox/data/supabase_cash_repository.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/catalog/data/supabase_catalog_repository.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/data/supabase_center_repository.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/dashboards/data/supabase_dashboard_repository.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/exams/data/supabase_exam_repository.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/guardians/data/supabase_message_repository.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/payments/data/receipt_pdf.dart';
import 'package:centers_app/features/payments/data/supabase_payment_repository.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/data/device_files.dart';
import 'package:centers_app/features/students/data/supabase_student_repository.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/features/teachers/data/supabase_teacher_repository.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

/// Entrypoint of the public flavor. Must never import `features/admin/`.
Future<void> main() => bootstrap(
  flavor: AppFlavor.public,
  routerProvider: publicRouterProvider,
  offline: true,
  overrides: (gateway, store) => [
    centerRepositoryProvider.overrideWithValue(
      SupabaseCenterRepository(gateway, onRecorder: _prepare),
    ),
    catalogRepositoryProvider.overrideWithValue(
      SupabaseCatalogRepository(gateway),
    ),
    teacherRepositoryProvider.overrideWithValue(
      SupabaseTeacherRepository(gateway, onRecorder: _prepare),
    ),
    studentRepositoryProvider.overrideWithValue(
      SupabaseStudentRepository(gateway),
    ),
    ..._attendance(SupabaseAttendanceRepository(gateway), store),
    studentFilesProvider.overrideWithValue(const DeviceFiles()),
    paymentRepositoryProvider.overrideWithValue(
      SupabasePaymentRepository(gateway),
    ),
    accountingRepositoryProvider.overrideWithValue(
      SupabaseAccountingRepository(gateway),
    ),
    cashRepositoryProvider.overrideWithValue(SupabaseCashRepository(gateway)),
    dashboardRepositoryProvider.overrideWithValue(
      SupabaseDashboardRepository(gateway),
    ),
    billingRepositoryProvider.overrideWithValue(
      SupabaseBillingRepository(gateway),
    ),
    messageRepositoryProvider.overrideWithValue(
      SupabaseMessageRepository(gateway),
    ),
    examRepositoryProvider.overrideWithValue(SupabaseExamRepository(gateway)),
    receiptOutputProvider.overrideWithValue(const DeviceReceiptOutput()),
  ],
);

OfflineAttendanceRepository? _offline;

/// Keeps the sessions and students of a center the user records in.
void _prepare(String centerId) => _offline?.prepare(centerId).ignore();

List<Override> _attendance(
  SupabaseAttendanceRepository online,
  LocalStore? store,
) {
  if (store == null) {
    return [attendanceRepositoryProvider.overrideWithValue(online)];
  }
  final offline = _offline = OfflineAttendanceRepository(
    online,
    store,
    loadPack: online.offlinePack,
    send: online.sync,
    runLater: BackgroundSync.schedule,
  );
  BackgroundSync.start(offline.sync);
  return [
    attendanceRepositoryProvider.overrideWithValue(offline),
    offlineAttendanceProvider.overrideWithValue(offline),
  ];
}
