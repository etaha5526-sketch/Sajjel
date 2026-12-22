import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/students/domain/student_files.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/domain/student_repository.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

abstract final class StudentRoutes {
  static const list = '/center/students';
  static const scan = '/center/scan';
  static const cards = '/center/cards';
  static const import = '/center/import';
  static String student(String id) => '$list/$id';
  static String teacher(String centerId) =>
      '/teacher/centers/$centerId/students';
  static const teacherScan = '/teacher/scan';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final studentRepositoryProvider = Provider<StudentRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

/// Overridden like the repository.
final studentFilesProvider = Provider<StudentFiles>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

final FutureProviderFamily<Result<StudentDetails>, String> studentProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(studentRepositoryProvider).details(id),
    );

final StreamProvider<Result<StudentHomeData>> studentHomeProvider =
    StreamProvider.autoDispose(
      (ref) => ref.watch(studentRepositoryProvider).myHome(),
    );

/// Goes up after every change to a student, so an open list loads again.
final studentsVersionProvider = NotifierProvider<StudentsVersion, int>(
  StudentsVersion.new,
);

class StudentsVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

void studentChanged(WidgetRef ref, [String? id]) {
  ref.read(studentsVersionProvider.notifier).bump();
  if (id != null) ref.invalidate(studentProvider(id));
}

/// Fixed card texts for the signed-in user's center; null if it cannot load.
Future<CardTexts?> cardTexts(WidgetRef ref, AppLocalizations l10n) async =>
    switch (await ref.read(centerAccessProvider.future)) {
      Ok(value: CenterAccess(:final settings)) => (
        center: settings.name,
        centerCode: settings.code,
        centerCodeLabel: l10n.centerCodeLabel,
        numberLabel: l10n.studentNumberLabel,
        activationLabel: l10n.activationCodeLabel,
      ),
      _ => null,
    };
