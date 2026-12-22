import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';

/// Dashboards in memory. Records every call in [calls].
class FakeDashboards implements DashboardRepository {
  final calls = <String>[];
  Failure? failNext;

  Json centerJson = {
    'by_month': false,
    'now': {
      'students': 120,
      'teachers': 8,
      'subjects': 14,
      'subscriptions': 95,
    },
    'renewals': 7,
    'attendance': {
      'sessions': 30,
      'present': 270,
      'absent': 30,
      'days': [
        {'day': '2026-12-20', 'present': 100, 'absent': 10},
        {'day': '2026-12-21', 'present': 80, 'absent': 15},
        {'day': '2026-12-22', 'present': 90, 'absent': 5},
      ],
      'subjects': [
        {'name': 'كيمياء · تالتة ثانوي', 'present': 60, 'absent': 20},
      ],
    },
    'new': {'students': 6, 'subscriptions': 41},
    'money': {
      'income': 900000,
      'expenses': 100000,
      'payouts': 300000,
      'difference': -500,
      'days': [
        {'day': '2026-12-20', 'income': 500000, 'spent': 100000},
        {'day': '2026-12-22', 'income': 400000, 'spent': 300000},
      ],
    },
    'dues': {'owed': 250000, 'teachers': 3, 'waiting': 1},
    'lockouts': 2,
  };

  Json teacherJson = {
    'students': 64,
    'today': [
      {
        'id': 'cs1',
        'center_id': 'c1',
        'center': 'سنتر النور',
        'subject': 'فيزياء · تالتة ثانوي',
        'group': 'مجموعة السبت',
        'starts_at': '2026-12-22T14:00:00Z',
        'status': 'scheduled',
        'expected': 20,
        'present': 12,
      },
      {
        'id': 'cs2',
        'center_id': 'c1',
        'center': 'سنتر النور',
        'subject': 'فيزياء · تانية ثانوي',
        'starts_at': '2026-12-22T16:00:00Z',
        'status': 'cancelled',
        'expected': 0,
        'present': 0,
      },
    ],
    'subjects': [
      {
        'subject': 'فيزياء · تالتة ثانوي',
        'center': 'سنتر النور',
        'students': 40,
        'present': 180,
        'absent': 20,
      },
      {
        'subject': 'فيزياء · تانية ثانوي',
        'center': 'سنتر النور',
        'students': 0,
        'present': 0,
        'absent': 0,
      },
    ],
    'exams': [
      {
        'id': 'ex1',
        'title': 'امتحان الباب الأول',
        'subject': 'فيزياء · تالتة ثانوي',
        'center': 'سنتر النور',
        'max_score': 20,
        'published': false,
        'graded': 18,
        'average': 14.5,
      },
    ],
    'dues': {'month': 120000, 'balance': 450000},
  };

  Stream<Result<T>> _answer<T>(String call, T Function() value) {
    calls.add(call);
    final failure = failNext;
    failNext = null;
    return Stream.value(failure == null ? Ok(value()) : Err(failure));
  }

  @override
  Stream<Result<CenterDashboard>> center(String from, String to) =>
      _answer('center $from $to', () => CenterDashboard.fromJson(centerJson));

  @override
  Stream<Result<TeacherDashboard>> teacher() =>
      _answer('teacher', () => TeacherDashboard.fromJson(teacherJson));
}
