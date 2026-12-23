import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';

/// Which messages the center wants to send.
typedef MessageSwitches = ({bool weekly, bool absence, bool ending});

/// The state of the add-on, the consents, and this month's figures.
final class MessagesHome {
  new fromJson(Json j)
    : enabled = j['enabled']! as bool,
      ready = j['ready']! as bool,
      switches = (
        weekly: j['weekly']! as bool,
        absence: j['absence']! as bool,
        ending: j['ending']! as bool,
      ),
      weekday = j['weekday']! as int,
      time = j['time']! as String,
      price = Money.fromPiasters(j['price']! as int),
      consents = {
        for (final s in ConsentState.values)
          s: (j['consents']! as Json)[s.wire]! as int,
      },
      month = MessageCounts.fromJson(j['month']! as Json);

  /// Switched on by the platform manager.
  final bool enabled;

  /// WhatsApp approved every text.
  final bool ready;
  final MessageSwitches switches;

  /// 0 is Sunday, as in the database.
  final int weekday;
  final String time;
  final Money price;
  final Map<ConsentState, int> consents;
  final MessageCounts month;
}

final class MessageCounts {
  new fromJson(Json j)
    : waiting = j['waiting']! as int,
      sent = j['sent']! as int,
      delivered = j['delivered']! as int,
      failed = j['failed']! as int,
      skipped = j['skipped']! as int,
      cost = Money.fromPiasters(j['cost']! as int);

  final int waiting;
  final int sent;
  final int delivered;
  final int failed;
  final int skipped;
  final Money cost;
}

/// Students by what their guardians said.
enum ConsentState {
  agreed('agreed'),
  waiting('waiting'),
  noGuardian('no_guardian');

  new(this.wire);

  final String wire;
}

final class ConsentRow {
  new fromJson(Json j)
    : studentId = j['student_id']! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      guardian = j['guardian_name'] as String?,
      phone = j['guardian_phone'] as String?,
      stoppedAt = switch (j['stopped_at']) {
        final String at => DateTime.parse(at),
        _ => null,
      };

  final String studentId;
  final int number;
  final String name;
  final String? guardian;
  final String? phone;

  /// When the guardian withdrew the consent.
  final DateTime? stoppedAt;
}

enum MessageKind {
  weekly('weekly_report'),
  absence('absence_alert'),
  ending('subscription_ending'),
  expired('subscription_expired');

  new(this.wire);

  final String wire;

  static MessageKind parse(Object? wire) =>
      values.firstWhere((k) => k.wire == wire);
}

/// The filters of the log; the wire value is what the server expects.
enum MessageFilter { waiting, sent, failed, skipped }

enum MessageStatus {
  pending,
  sending,
  sent,
  delivered,
  read,
  skipped,
  dead;

  static MessageStatus parse(Object? wire) =>
      values.firstWhere((s) => s.name == wire);
}

final class MessageRow {
  new fromJson(Json j)
    : id = j['id']! as String,
      createdAt = j['created_at']! as String,
      student = j['student_name']! as String,
      guardian = j['guardian_name']! as String,
      kind = MessageKind.parse(j['kind']),
      status = MessageStatus.parse(j['status']),
      error = j['error_code'] as String?,
      cost = Money.fromPiasters(j['cost_piasters'] as int? ?? 0),
      canRetry = j['can_retry']! as bool;

  final String id;

  /// Kept as the server wrote it: it is also the page cursor, to the
  /// microsecond.
  final String createdAt;
  final String student;
  final String guardian;
  final MessageKind kind;
  final MessageStatus status;
  final String? error;
  final Money cost;
  final bool canRetry;

  /// WhatsApp did not answer: it may have arrived.
  bool get mayHaveArrived => error == 'unknown_result';
}
