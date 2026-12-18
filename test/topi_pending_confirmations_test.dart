import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/widgets/topi_pupil_skills.dart';

/// Since 2026-12-18 a Topi line counts only once the tutor marks it "Đúng";
/// the pupil page lists the lines still waiting ("Chờ bạn xác nhận").
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  // The backend's example (GET /recording/app/topi/students/{id}/skills).
  Map<String, dynamic> row(String rowId, {String date = '2026-12-17'}) => {
    'lessonId': 'lesson-$date',
    'lessonDate': date,
    'rowId': rowId,
    'node': 'N6.10',
    'nameVi': 'Quy đồng mẫu, so sánh, cộng trừ phân số',
    'fromLevel': null,
    'toLevel': 'improving',
    'firstSeen': true,
    'exercise': '3/5 x 2/3',
  };

  test('pendingConfirmations and pendingCount are read', () {
    final s = TopiPupilSkills.fromJson({
      'studentId': '0190',
      'skills': <dynamic>[],
      'pendingConfirmations': [
        row('r1'),
        {'rowId': 'no-lesson', 'node': 'N1'},
      ],
      'pendingCount': 1,
    });
    expect(s.skills, isEmpty);
    expect(s.pending, hasLength(1));
    expect(s.pendingCount, 1);
    final r = s.pending.single;
    expect(r.lessonId, 'lesson-2026-12-17');
    expect(r.rowId, 'r1');
    expect(r.lessonDate, DateTime(2026, 12, 17));
    expect(r.title, 'Quy đồng mẫu, so sánh, cộng trừ phân số');
    expect(r.fromLevel, isNull);
    expect(r.toLevel, TopiLevel.improving);
    expect(r.firstSeen, isTrue);
    expect(r.exercise, '3/5 x 2/3');
  });

  test('an older backend without the fields: nothing waits', () {
    final s = TopiPupilSkills.fromJson({
      'skills': [
        {'node': 'N6.10', 'level': 'improving'},
      ],
    });
    expect(s.skills, hasLength(1));
    expect(s.pending, isEmpty);
    expect(s.pendingCount, 0);
  });

  Future<List<String>> pump(
    WidgetTester tester,
    TopiPupilSkills data, {
    Widget? child,
  }) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topiFlagsNowProvider.overrideWithValue(const TopiFlags(skills: true)),
          pupilSkillsProvider('s1').overrideWith((ref) async => data),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child:
                  child ??
                  PupilPendingSkills(
                    studentId: 's1',
                    onOpen: (r) => opened.add(r.lessonId),
                  ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return opened;
  }

  testWidgets('the waiting lines: date, skill, short text; a tap opens it', (
    tester,
  ) async {
    final opened = await pump(
      tester,
      TopiPupilSkills.fromJson({
        'pendingConfirmations': [row('r1')],
        'pendingCount': 1,
      }),
    );
    expect(find.text('Chờ bạn xác nhận · 1'), findsOneWidget);
    expect(find.textContaining('Chưa tính vào mức kỹ năng'), findsOneWidget);
    expect(
      find.text('Quy đồng mẫu, so sánh, cộng trừ phân số'),
      findsOneWidget,
    );
    expect(find.text('Buổi 17/12 · Mới: Tiến bộ · 3/5 x 2/3'), findsOneWidget);
    await tester.tap(find.text('Quy đồng mẫu, so sánh, cộng trừ phân số'));
    expect(opened, ['lesson-2026-12-17']);
  });

  testWidgets('more than five lines: "Xem cả" shows the rest', (tester) async {
    await pump(
      tester,
      TopiPupilSkills.fromJson({
        'pendingConfirmations': [for (var i = 0; i < 7; i++) row('r$i')],
      }),
    );
    expect(find.text('Chờ bạn xác nhận · 7'), findsOneWidget);
    expect(find.textContaining('Buổi 17/12'), findsNWidgets(5));
    await tester.tap(find.text('Xem cả 7 dòng'));
    await tester.pump();
    expect(find.textContaining('Buổi 17/12'), findsNWidgets(7));
  });

  testWidgets('nothing waiting: no section', (tester) async {
    await pump(tester, TopiPupilSkills.none);
    expect(find.textContaining('Chờ bạn xác nhận'), findsNothing);
  });

  testWidgets('lines waiting and no level yet: no last-lesson stand-in', (
    tester,
  ) async {
    await pump(
      tester,
      TopiPupilSkills.fromJson({
        'pendingConfirmations': [row('r1')],
      }),
      child: const PupilSkillsCard(
        studentId: 's1',
        studentName: 'HS-1',
        fallbackLessonId: 'l1',
      ),
    );
    // Topi's proposals of the last lesson are not shown as the pupil's levels.
    expect(find.text('Kỹ năng ở buổi gần nhất'), findsNothing);
    expect(find.textContaining('Topi đã gặp'), findsNothing);
  });

  testWidgets('the levels sheet: only lines marked "Đúng" count', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTopiLevelsSheet(context),
            child: const Text('?'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('?'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('chỉ dòng bạn bấm "Đúng" mới được tính'),
      findsOneWidget,
    );
  });
}
