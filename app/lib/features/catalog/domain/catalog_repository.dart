import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';

/// Subjects, prices, groups, timetable and packages of the user's center.
abstract interface class CatalogRepository {
  Future<Result<List<Subject>>> subjects();
  Future<Result<Subject>> subject(String id);
  Future<Result<List<TeacherOption>>> teachers();

  /// Returns the subject's id.
  Future<Result<String>> saveSubject({
    required String name,
    String? grade,
    String? teacherId,
    String? id,
  });
  Future<Result<void>> archiveSubject(String id);

  /// Sold subscriptions keep the price they were sold with.
  Future<Result<void>> setPrice(String subjectId, SubjectPrice price);
  Future<Result<void>> removePrice(String subjectId, SubjectPrice price);

  Future<Result<void>> saveGroup(String subjectId, String name, {String? id});
  Future<Result<void>> archiveGroup(String id);

  /// True when the teacher has another subject at that time.
  Future<Result<bool>> addSlot(
    String subjectId, {
    required int weekday,
    required String startsAt,
    required int minutes,
    String? groupId,
  });
  Future<Result<void>> removeSlot(String id);

  Future<Result<List<Package>>> packages();
  Future<Result<void>> savePackage({
    required String name,
    required Money price,
    required int validityDays,
    required List<PackageItem> items,
    String? id,
  });
  Future<Result<void>> archivePackage(String id);
}
