import 'package:centers_app/app/bootstrap.dart';
import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/features/attendance/data/supabase_attendance_repository.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/catalog/data/supabase_catalog_repository.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/data/supabase_center_repository.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/students/data/device_files.dart';
import 'package:centers_app/features/students/data/supabase_student_repository.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/features/teachers/data/supabase_teacher_repository.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';

/// Entrypoint of the public flavor. Must never import `features/admin/`.
Future<void> main() => bootstrap(
  flavor: AppFlavor.public,
  routerProvider: publicRouterProvider,
  overrides: (gateway) => [
    centerRepositoryProvider.overrideWithValue(
      SupabaseCenterRepository(gateway),
    ),
    catalogRepositoryProvider.overrideWithValue(
      SupabaseCatalogRepository(gateway),
    ),
    teacherRepositoryProvider.overrideWithValue(
      SupabaseTeacherRepository(gateway),
    ),
    studentRepositoryProvider.overrideWithValue(
      SupabaseStudentRepository(gateway),
    ),
    attendanceRepositoryProvider.overrideWithValue(
      SupabaseAttendanceRepository(gateway),
    ),
    studentFilesProvider.overrideWithValue(const DeviceFiles()),
  ],
);
