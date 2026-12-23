import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/guardians/domain/message_models.dart';
import 'package:centers_app/features/guardians/domain/message_repository.dart';

class SupabaseMessageRepository implements MessageRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  @override
  Future<Result<MessagesHome>> home() => _gateway.rpc(
    'whatsapp_home',
    parse: (data) => MessagesHome.fromJson(data! as Json),
  );

  @override
  Future<Result<void>> saveSwitches(MessageSwitches switches) => _gateway.rpc(
    'save_whatsapp_settings',
    params: {
      'p_weekly': switches.weekly,
      'p_absence': switches.absence,
      'p_ending': switches.ending,
    },
    parse: (_) {},
  );

  @override
  Future<Result<List<ConsentRow>>> consents(
    ConsentState state, {
    ConsentRow? after,
  }) => _gateway.rpc(
    'consent_list',
    params: {
      'p_state': state.wire,
      'p_after_number': after?.number,
      'p_limit': MessageRepository.pageSize,
    },
    parse: (data) => jsonList(data, ConsentRow.fromJson),
  );

  @override
  Future<Result<List<MessageRow>>> log(
    MessageFilter? filter, {
    MessageRow? after,
  }) => _gateway.rpc(
    'message_log',
    params: {
      'p_status': filter?.name,
      'p_before': after?.createdAt,
      'p_before_id': after?.id,
      'p_limit': MessageRepository.pageSize,
    },
    parse: (data) => jsonList(data, MessageRow.fromJson),
  );

  @override
  Future<Result<void>> retry(String id) =>
      _gateway.rpc('retry_message', params: {'p_id': id}, parse: (_) {});

  @override
  Future<Result<String?>> preview(String? studentId) => _gateway.rpc(
    'preview_weekly_report',
    params: {'p_student_id': studentId},
    parse: (data) => (data as Json?)?['text'] as String?,
  );
}
