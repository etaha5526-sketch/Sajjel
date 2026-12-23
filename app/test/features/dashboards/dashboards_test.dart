import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/offline/json_cache.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/core/widgets/stat_tiles.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/dashboards/presentation/pair_chart.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/domain/teacher_models.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../../support/fake_auth_repository.dart';
import '../../support/fake_center.dart';
import '../../support/fake_dashboards.dart';
import '../../support/fake_students.dart';
import '../../support/pump_app.dart';

class _Cache implements JsonCache {
  final kept = <String, Json>{};

  @override
  Json? read(String key) => kept[key];

  @override
  void write(String key, Json value) => kept[key] = value;
}

Future<AppLocalizations> _open(
  WidgetTester tester, {
  FakeDashboards? dashboards,
  FakeStudents? students,
  AppRole role = AppRole.centerOwner,
  Set<StaffPermission> permissions = const {},
  bool push = true,
  double textScale = 1,
  Size size = const Size(1200, 6000),
}) async {
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final center = FakeCenter()..myPermissions = permissions;
  if (role == AppRole.teacher) {
    center.teacherOverview = const TeacherOverview(
      centers: [
        TeacherCenter(
          id: 'c1',
          name: 'سنتر النور',
          subjects: [],
          agreements: [],
        ),
      ],
      invitations: [],
      changedShares: {},
    );
  }
  final l10n = await pumpApp(
    tester,
    FakeAuthRepository(signedIn(role)),
    publicRouterProvider,
    center: center,
    dashboards: dashboards,
    students: students,
    textScale: textScale,
  );
  if (push) {
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first))
        .read(publicRouterProvider)
        .push(DashboardRoutes.center)
        .ignore();
    await tester.pumpAndSettle();
  }
  return l10n;
}

void main() {
  group('kept answers', () {
    final client = SupabaseClient('http://127.0.0.1:1', 'x');
    tearDownAll(client.dispose);
    Stream<Result<Json>> live(
      JsonCache cache,
      Future<Json> Function() fetch, {
      bool Function(Json)? fits,
    }) => SupabaseGateway(
      client,
      cache: cache,
    ).live('k', fetch, (j) => j, fits: fits);

    test('the kept one first, then the fresh one, which is kept', () async {
      final cache = _Cache()
        ..kept['k'] = {'n': 1, savedAtKey: '2026-12-01T00:00:00Z'};
      final all = await live(cache, () async => {'n': 2}).toList();
      expect([for (final r in all) (r as Ok<Json>).value['n']], [1, 2]);
      expect(savedAt((all.first as Ok<Json>).value), isNotNull);
      expect(savedAt((all.last as Ok<Json>).value), isNull);
      expect(cache.kept['k']!['n'], 2);
      expect(savedAt(cache.kept['k']!), isNotNull);
    });

    test('without internet the kept one stays', () async {
      final cache = _Cache()..kept['k'] = {'n': 1};
      final all = await live(
        cache,
        () async => throw const FormatException(),
      ).toList();
      // Any other error is told: the person may have lost the right to see it.
      expect(all.last, isA<Err<Json>>());
      cache.kept['k'] = {'n': 1};
      final offline = await SupabaseGateway(
        client,
        cache: cache,
      ).live('k', () => client.rpc<Json>('x'), (j) => j).toList();
      expect(offline, hasLength(1));
      expect(offline.single, isA<Ok<Json>>());
    });

    test('an answer of another period is not used', () async {
      final cache = _Cache()..kept['k'] = {'period': 'a'};
      final all = await live(
        cache,
        () async => {'period': 'b'},
        fits: (kept) => kept['period'] == 'b',
      ).toList();
      expect(all, hasLength(1));
    });
  });

  test('nobody expected: no rate', () {
    expect(attendanceRate(0, 0), isNull);
    expect(attendanceRate(3, 1), 75);
  });

  testWidgets('owner: everything, for the chosen month', (tester) async {
    final fake = FakeDashboards();
    final l10n = await _open(tester, dashboards: fake, push: false);
    final month = Month.of(centerToday());
    // The home page shows this month at a glance, with one question.
    expect(fake.calls, ['center ${month.first} ${month.last}']);
    expect(find.text(l10n.lockoutsNotice(2)), findsOneWidget);
    expect(find.byType(RateRing), findsOneWidget);
    await tapOn(tester, find.text(l10n.allDetails));
    await tester.pumpAndSettle();
    expect(fake.calls, hasLength(1), reason: 'the same answer serves both');
    expect(find.text(l10n.lockoutsNotice(2)), findsOneWidget);
    expect(find.text(l10n.renewalsNotice(7)), findsOneWidget);
    expect(find.text('90%'), findsOneWidget);
    expect(find.text(l10n.money(const Money.fromPounds(5000))), findsOneWidget);
    expect(
      find.text(l10n.teachersWaiting(1), findRichText: true),
      findsNothing,
    );
    final list = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(
      find.textContaining(l10n.teachersWaiting(1)),
      200,
      scrollable: list,
    );
    expect(find.byType(PairChart), findsWidgets);
    await tester.scrollUntilVisible(
      find.byTooltip(l10n.previousMonth),
      -300,
      scrollable: list,
    );
    await tapOn(tester, find.byTooltip(l10n.previousMonth));
    await tester.pumpAndSettle();
    expect(
      fake.calls.last,
      'center ${month.plus(-1).first} ${month.plus(-1).last}',
    );
    await tapOn(tester, find.text(l10n.renewalsNotice(7)));
    await tester.pumpAndSettle();
    expect(find.text(l10n.renewalsTitle), findsOneWidget);
  });

  testWidgets('staff: only the parts that came', (tester) async {
    final fake = FakeDashboards();
    fake.centerJson = {
      for (final key in ['by_month', 'money']) key: fake.centerJson[key],
    };
    final l10n = await _open(
      tester,
      dashboards: fake,
      role: AppRole.centerStaff,
      permissions: {StaffPermission.cashboxManage},
    );
    expect(find.text(l10n.moneySection), findsOneWidget);
    expect(find.text(l10n.attendanceSection), findsNothing);
    expect(find.text(l10n.teacherDuesNow), findsNothing);
    expect(find.text(l10n.statStudents), findsNothing);
  });

  testWidgets('staff without any of the three have no dashboard', (
    tester,
  ) async {
    final l10n = await _open(
      tester,
      role: AppRole.centerStaff,
      permissions: {StaffPermission.studentsRead},
      push: false,
    );
    expect(find.text(l10n.studentsTitle), findsOneWidget);
    expect(find.text(l10n.allDetails), findsNothing);
    await openMore(tester, l10n);
    expect(find.textContaining(l10n.dashboardTitle), findsNothing);
  });

  testWidgets('failure, retry, and old figures say so', (tester) async {
    final fake = FakeDashboards()..failNext = const NetworkFailure();
    final l10n = await _open(tester, dashboards: fake);
    expect(find.text(l10n.failureNetwork), findsOneWidget);
    fake.centerJson = {...fake.centerJson, savedAtKey: '2026-12-22T10:00:00Z'};
    await tapOn(tester, find.text(l10n.retry));
    await tester.pumpAndSettle();
    expect(find.textContaining('أرقام محفوظة'), findsOneWidget);
  });

  testWidgets('teacher: his day on the home page', (tester) async {
    final fake = FakeDashboards();
    final l10n = await _open(
      tester,
      dashboards: fake,
      role: AppRole.teacher,
      push: false,
    );
    expect(find.text('64'), findsOneWidget);
    expect(find.textContaining(l10n.presentOf(12, 20)), findsOneWidget);
    expect(find.textContaining(l10n.sessionCancelledMark), findsOneWidget);
    expect(find.text('90%'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.textContaining('14.5 / 20'), findsOneWidget);
  });

  testWidgets('student: what comes next', (tester) async {
    final students = FakeStudents()
      ..homeExtra = {
        'next_sessions': [
          {'subject': 'فيزياء', 'starts_at': '2026-12-26T14:00:00Z'},
        ],
        'subscriptions': [
          {
            'title': 'فيزياء 8 حصص',
            'ends_on': '2026-12-30',
            'sessions_left': 2,
            'ending': true,
          },
        ],
        'attendance': {'present': 9, 'absent': 1},
        'grades': [
          {
            'title': 'امتحان 1',
            'subject': 'فيزياء',
            'score': 17.5,
            'max_score': 20,
            'rank': 3,
            'tied': true,
          },
        ],
      };
    final l10n = await _open(
      tester,
      students: students,
      role: AppRole.student,
      push: false,
    );
    expect(find.textContaining(l10n.sessionsLeft(2)), findsOneWidget);
    expect(find.textContaining(l10n.endingSoon), findsOneWidget);
    expect(find.text(l10n.attendanceCounts(9, 1)), findsOneWidget);
    expect(find.text('17.5 / 20'), findsOneWidget);
    expect(find.text(l10n.rankTied('3')), findsOneWidget);
  });

  testWidgets('student with nothing yet', (tester) async {
    final l10n = await _open(tester, role: AppRole.student, push: false);
    expect(find.text(l10n.noNextSessions), findsOneWidget);
    expect(find.text(l10n.noLiveSubscriptions), findsOneWidget);
    expect(find.text(l10n.lastGrades), findsNothing);
  });

  for (final (role, push) in [
    (AppRole.centerOwner, true),
    (AppRole.teacher, false),
    (AppRole.student, false),
  ]) {
    testWidgets('${role.name} fits a small phone with large text', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      await _open(
        tester,
        role: role,
        push: push,
        textScale: 2,
        size: const Size(360, 640),
      );
      for (var i = 0; i < 6; i++) {
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -500));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }
}
