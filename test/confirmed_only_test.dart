import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/datasources/topi_datasource.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/data/models/topi_review_models.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_detail_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_student_detail_screen.dart';

class _Status extends AppRecordingDatasource {
  _Status(this.pending) : super(Dio());

  int? pending;

  @override
  Future<AppRecordingStatusDto> status(String recordingId) async =>
      AppRecordingStatusDto(
        recordingId: 'l1',
        status: 'awaiting_approval',
        aiStatus: 'completed',
        partCount: 1,
        durationSec: 4900,
        skillsPending: pending,
      );
}

class _Review extends TopiDatasource {
  _Review([this.status]) : super(Dio());

  final _Status? status;

  @override
  Future<List<SkillReviewItem>> reviewSkill(
    String eventId, {
    required String verdict,
    String? reason,
    String? correctedNode,
  }) async {
    status?.pending = (status?.pending ?? 1) - 1;
    return getSkillReview('l1');
  }

  @override
  Future<List<SkillReviewItem>> getSkillReview(String lessonId) async => [
    for (var i = 0; i < 20; i++)
      SkillReviewItem(
        id: 'r$i',
        node: 'N$i',
        nameVi: 'Skill $i',
        toLevel: 'improving',
        status: 'proposed',
      ),
  ];
}

Map<String, dynamic> _waiting(String node, {String lesson = 'l1'}) => {
  'lessonId': lesson,
  'lessonDate': '2026-12-18',
  'rowId': 'row-$node',
  'node': node,
  'nameVi': 'Waiting $node',
  'toLevel': 'improving',
};

/// Khanh 2026-12-19: "Cần luyện tập" on the pupil page names only what the
/// tutor marked "Đúng"; the waiting lines live in "Chờ bạn xác nhận".
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  final topi = LessonTopi.fromJson({
    'lesson_id': 'l1',
    'plan': {
      'gaps': [
        {'node': 'A', 'title': 'Gap A', 'role': 'focus'},
        {'node': 'B', 'title': 'Gap B', 'role': 'next'},
        {
          'node': null,
          'title': 'Gap C or D',
          'role': 'next',
          'names': [
            {'node': 'C'},
            {'node': 'D'},
          ],
        },
      ],
    },
  });

  TopiPupilSkills pupil(
    List<String> levels, [
    List<Map<String, dynamic>> waiting = const [],
  ]) => TopiPupilSkills.fromJson({
    'skills': [
      for (final n in levels) {'node': n, 'level': 'improving'},
    ],
    'pendingConfirmations': waiting,
  });

  test('a gap counts once its line is marked', () {
    final [a, b, cd] = topi.plan!.gaps;
    final p = pupil(
      ['A', 'B', 'D'],
      [
        _waiting('A'),
        _waiting('B', lesson: 'older'),
      ],
    );
    expect(p.counts(a, 'l1'), isFalse); // still waits in this lesson
    expect(p.counts(b, 'l1'), isTrue); // only an older lesson waits
    expect(p.counts(cd, 'l1'), isTrue); // one of its two names
    expect(TopiPupilSkills.none.counts(b, 'l1'), isFalse);
  });

  Future<void> page(
    WidgetTester tester,
    TopiPupilSkills data, {
    bool skills = true,
  }) async {
    tester.view.physicalSize = const Size(1080, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recorderStudentsProvider.overrideWith(
            (_) async => const [
              RecorderStudentDto(
                studentId: 'hs-1',
                fullName: 'HS-1',
                consentStatus: 'parent_confirmed',
              ),
            ],
          ),
          recorderStudentLessonsProvider.overrideWith(
            (_, _) async => [
              RecorderLessonDto.fromJson(const {
                'lessonId': 'l1',
                'status': 'awaiting_approval',
                'startedAt': '2026-12-18T10:00:00Z',
                'scheduledStart': '2026-12-18T10:00:00Z',
              }),
            ],
          ),
          pupilSkillsProvider.overrideWith((_, _) async => data),
          lessonTopiProvider.overrideWith((_, _) async => topi),
          topiFlagsNowProvider.overrideWithValue(
            TopiFlags(plan: true, skills: skills),
          ),
        ],
        child: const MaterialApp(
          home: TutorStudentDetailScreen(studentId: 'hs-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('only the confirmed gap is listed', (tester) async {
    await page(tester, pupil(['B'], [_waiting('A')]));
    expect(find.text('Cần luyện tập · 1'), findsOneWidget);
    expect(find.text('Gap B'), findsOneWidget);
    expect(find.text('Gap A'), findsNothing);
    expect(find.text('Waiting A'), findsOneWidget);
  });

  testWidgets('nothing confirmed: the way to the prep screen stays', (
    tester,
  ) async {
    await page(tester, pupil([], [_waiting('A'), _waiting('B')]));
    expect(find.textContaining('Cần luyện tập'), findsNothing);
    expect(find.textContaining('Gap '), findsNothing);
    expect(find.text('Chuẩn bị buổi tới'), findsOneWidget);
    expect(find.text('Kế hoạch đầu buổi'), findsOneWidget);
  });

  testWidgets('skills switched off: no place to confirm, as before', (
    tester,
  ) async {
    await page(tester, TopiPupilSkills.none, skills: false);
    expect(find.text('Cần luyện tập · 3'), findsOneWidget);
  });

  Future<void> detail(
    WidgetTester tester,
    RecordingDetailArgs args, {
    int? pending,
  }) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final status = _Status(pending);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appRecordingDatasourceProvider.overrideWithValue(status),
          topiDatasourceProvider.overrideWithValue(_Review(status)),
          topiFlagsProvider.overrideWith(
            (_) async => const TopiFlags(skills: true),
          ),
          lessonTopiProvider.overrideWith((_, _) async => null),
        ],
        child: MaterialApp(home: TutorRecordingDetailScreen(args: args)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a tapped waiting line: the analysis scrolls to it', (
    tester,
  ) async {
    await detail(
      tester,
      const RecordingDetailArgs(
        recordingId: 'l1',
        initialTab: 0,
        skillRowId: 'r15',
      ),
    );
    expect(find.text('Skill 15').hitTestable(), findsOneWidget);
    expect(find.text('Skill 0').hitTestable(), findsNothing);
  });

  testWidgets('the report tab says how many lines wait', (tester) async {
    await detail(
      tester,
      const RecordingDetailArgs(recordingId: 'l1', initialTab: 2),
      pending: 2,
    );
    expect(find.textContaining('Còn 2 dòng chưa chốt.'), findsOneWidget);
  });

  testWidgets('no line waits: no notice', (tester) async {
    await detail(
      tester,
      const RecordingDetailArgs(recordingId: 'l1', initialTab: 2),
      pending: 0,
    );
    expect(find.textContaining('chưa chốt'), findsNothing);
  });

  testWidgets('a line marked: the report tab counts again', (tester) async {
    await detail(
      tester,
      const RecordingDetailArgs(
        recordingId: 'l1',
        initialTab: 0,
        skillRowId: 'r15',
      ),
      pending: 2,
    );
    await tester.tap(find.text('Đúng').hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Báo cáo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Còn 1 dòng chưa chốt.'), findsOneWidget);

    // Back on the analysis: it starts at the top, no second scroll.
    await tester.tap(find.text('Phân tích'));
    await tester.pumpAndSettle();
    expect(find.text('Skill 15').hitTestable(), findsNothing);
  });
}
