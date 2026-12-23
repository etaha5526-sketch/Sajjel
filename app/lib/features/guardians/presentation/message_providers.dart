import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/guardians/domain/message_models.dart';
import 'package:centers_app/features/guardians/domain/message_repository.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

abstract final class MessageRoutes {
  static const home = '/messages';
  static const log = '$home/log';
  static const preview = '$home/preview';
  static String consents(ConsentState state) => '$home/consents/${state.name}';
  static String previewOf(String studentId) => '$preview?student=$studentId';
}

/// Overridden in `main_public.dart`, and in tests with a fake.
final messageRepositoryProvider = Provider<MessageRepository>(
  (ref) => throw UnimplementedError('Overridden in main_public'),
);

final FutureProvider<Result<MessagesHome>> messagesHomeProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(messageRepositoryProvider).home(),
    );

/// By student; null is any student who attended lately.
final FutureProviderFamily<Result<String?>, String?> weeklyPreviewProvider =
    FutureProvider.autoDispose.family(
      (ref, id) => ref.watch(messageRepositoryProvider).preview(id),
    );

extension MessageText on AppLocalizations {
  String messageKind(MessageKind kind) => switch (kind) {
    MessageKind.weekly => kindWeekly,
    MessageKind.absence => kindAbsence,
    MessageKind.ending => kindEnding,
    MessageKind.expired => kindExpired,
  };

  String messageFilter(MessageFilter filter) => switch (filter) {
    MessageFilter.waiting => messagesWaiting,
    MessageFilter.sent => messagesSent,
    MessageFilter.failed => messagesFailed,
    MessageFilter.skipped => messagesSkipped,
  };

  String consentState(ConsentState state) => switch (state) {
    ConsentState.agreed => consentAgreed,
    ConsentState.waiting => consentWaiting,
    ConsentState.noGuardian => consentNoGuardian,
  };

  String messageStatus(MessageRow m) => switch (m.status) {
    MessageStatus.pending || MessageStatus.sending => statusWaiting,
    MessageStatus.sent => statusSent,
    MessageStatus.delivered => statusDelivered,
    MessageStatus.read => statusRead,
    MessageStatus.dead when m.mayHaveArrived => whyUnknown,
    MessageStatus.dead => statusFailed(_why(m.error)),
    MessageStatus.skipped => statusSkipped(_why(m.error)),
  };

  String _why(String? code) => switch (code) {
    'bad_number' => whyBadNumber,
    // Meta: the message cannot be delivered to this number.
    '131026' => whyNoWhatsapp,
    'no_consent' => whyNoConsent,
    'too_late' => whyTooLate,
    'student_left' || 'no_longer_true' || 'no_data' => whyChanged,
    'turned_off' => whyOff,
    _ => whyOther(code ?? '-'),
  };
}
