import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/guardians/domain/message_models.dart';

/// WhatsApp messages to guardians, for who has `guardians.manage`.
abstract interface class MessageRepository {
  Future<Result<MessagesHome>> home();
  Future<Result<void>> saveSwitches(MessageSwitches switches);
  Future<Result<List<ConsentRow>>> consents(
    ConsentState state, {
    ConsentRow? after,
  });

  /// Newest first.
  Future<Result<List<MessageRow>>> log(
    MessageFilter? filter, {
    MessageRow? after,
  });
  Future<Result<void>> retry(String id);

  /// The weekly report as it would read now, of one student or of any who
  /// attended lately; null when there is nobody to show.
  Future<Result<String?>> preview(String? studentId);

  static const pageSize = 50;
}
