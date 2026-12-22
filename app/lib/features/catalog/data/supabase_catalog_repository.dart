import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/domain/catalog_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Reads go straight to the tables under row-level security; every change goes
/// through a database function.
class SupabaseCatalogRepository implements CatalogRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  static void _nothing(Object? _) {}

  PostgrestFilterBuilder<List<Json>> get _subjects => _gateway.client
      .from('subjects')
      .select(
        'id, name, grade, teacher_user_id, '
        'subject_prices(id, model, amount_piasters, sessions_count, '
        'validity_days), '
        'subject_groups(id, name), '
        'schedule_slots(id, group_id, weekday, starts_at, duration_minutes)',
      )
      .isFilter('deleted_at', null)
      .isFilter('subject_prices.valid_to', null)
      .isFilter('subject_groups.deleted_at', null);

  @override
  Future<Result<List<Subject>>> subjects() => _gateway.guard(
    () async => [
      for (final row
          in await _subjects
              .order('name', ascending: true)
              .order('id', ascending: true)
              .limit(500))
        Subject.fromJson(row),
    ],
  );

  @override
  Future<Result<Subject>> subject(String id) => _gateway.guard(
    () async => Subject.fromJson(await _subjects.eq('id', id).single()),
  );

  @override
  Future<Result<List<TeacherOption>>> teachers() => _gateway.rpc(
    'center_teachers',
    parse: (data) => jsonList(
      data,
      (j) => (
        id: j['teacher_user_id']! as String,
        name: j['full_name']! as String,
      ),
    ),
  );

  @override
  Future<Result<String>> saveSubject({
    required String name,
    String? grade,
    String? teacherId,
    String? id,
  }) => _gateway.rpc(
    'save_subject',
    params: {
      'p_name': name,
      'p_grade': grade,
      'p_teacher_user_id': teacherId,
      'p_subject_id': id,
    },
    parse: (data) => data! as String,
  );

  @override
  Future<Result<void>> archiveSubject(String id) => _gateway.rpc(
    'archive_subject',
    params: {'p_subject_id': id},
    parse: _nothing,
  );

  @override
  Future<Result<void>> setPrice(String subjectId, SubjectPrice price) =>
      _gateway.rpc(
        'set_subject_price',
        params: {
          'p_subject_id': subjectId,
          'p_model': price.model.wire,
          'p_amount_piasters': price.amount.piasters,
          'p_sessions_count': price.sessions,
          'p_validity_days': price.validityDays,
        },
        parse: _nothing,
      );

  @override
  Future<Result<void>> removePrice(String subjectId, SubjectPrice price) =>
      _gateway.rpc(
        'set_subject_price',
        params: {
          'p_subject_id': subjectId,
          'p_model': price.model.wire,
          'p_amount_piasters': null,
          'p_sessions_count': price.sessions,
        },
        parse: _nothing,
      );

  @override
  Future<Result<void>> saveGroup(String subjectId, String name, {String? id}) =>
      _gateway.rpc(
        'save_subject_group',
        params: {'p_subject_id': subjectId, 'p_name': name, 'p_group_id': id},
        parse: _nothing,
      );

  @override
  Future<Result<void>> archiveGroup(String id) => _gateway.rpc(
    'archive_subject_group',
    params: {'p_group_id': id},
    parse: _nothing,
  );

  @override
  Future<Result<bool>> addSlot(
    String subjectId, {
    required int weekday,
    required String startsAt,
    required int minutes,
    String? groupId,
  }) => _gateway.rpc(
    'add_schedule_slot',
    params: {
      'p_subject_id': subjectId,
      'p_weekday': weekday,
      'p_starts_at': startsAt,
      'p_duration_minutes': minutes,
      'p_group_id': groupId,
    },
    parse: (data) => ((data! as List).single as Json)['teacher_busy']! as bool,
  );

  @override
  Future<Result<void>> removeSlot(String id) => _gateway.rpc(
    'remove_schedule_slot',
    params: {'p_slot_id': id},
    parse: _nothing,
  );

  @override
  Future<Result<List<Package>>> packages() => _gateway.guard(
    () async => [
      for (final row
          in await _gateway.client
              .from('packages')
              .select(
                'id, name, package_versions!inner(id, price_piasters, '
                'validity_days, package_subjects(subject_id, share_bp))',
              )
              .isFilter('deleted_at', null)
              .isFilter('package_versions.valid_to', null)
              .order('name', ascending: true)
              .order('id', ascending: true)
              .limit(200))
        Package.fromJson(row),
    ],
  );

  @override
  Future<Result<void>> savePackage({
    required String name,
    required Money price,
    required int validityDays,
    required List<PackageItem> items,
    String? id,
  }) => _gateway.rpc(
    'save_package',
    params: {
      'p_name': name,
      'p_price_piasters': price.piasters,
      'p_validity_days': validityDays,
      'p_items': [
        for (final i in items)
          {'subject_id': i.subjectId, 'share_bp': i.shareBp},
      ],
      'p_package_id': id,
    },
    parse: _nothing,
  );

  @override
  Future<Result<void>> archivePackage(String id) => _gateway.rpc(
    'archive_package',
    params: {'p_package_id': id},
    parse: _nothing,
  );
}
