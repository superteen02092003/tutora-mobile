import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_detail_screen.dart';

class _Fake extends AppRecordingDatasource {
  _Fake() : super(Dio());

  @override
  Future<AppRecordingStatusDto> status(String recordingId) async =>
      const AppRecordingStatusDto(
        recordingId: 'rec-1',
        status: 'awaiting_approval',
        aiStatus: 'completed',
        partCount: 1,
        durationSec: 4900,
      );
}

/// Kết quả thật của tutora-ai sau S39: lỗ hổng chưa chắc tên có `names`, không có `node`.
final _topi = LessonTopi.fromJson({
  'lesson_id': 'rec-1',
  'plan': {
    'gaps': [
      {
        'node': null,
        'title':
            'Chưa chắc: phân tích đa thức thành nhân tử hoặc hằng đẳng thức',
        'mistake': 'Em tách sai dấu.',
        'role': 'focus',
        'names': [
          {'node': 'N8.07', 'title': 'a'},
          {'node': 'N8.05', 'title': 'b'},
        ],
        'moments': [
          {'seg': 1, 't': '0:26:34'},
          {'seg': 2, 't': '0:27:01'},
          {'seg': 3, 't': '0:33:09'},
        ],
      },
      {'node': 'N6.06', 'title': 'Cộng, trừ số nguyên', 'role': 'next'},
    ],
    'runs': {'read': 2, 'asked': 3},
  },
});

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('chỉ lỗ hổng có hai tên mới là chưa chắc; mốc gần nhau gộp một', () {
    final gaps = _topi.plan!.gaps;
    expect([for (final g in gaps) g.nameOpen], [true, false]);
    expect(openGapTimes(gaps.first.moments), '26:34, 33:09');
    expect(_topi.plan!.readShort, isTrue);
    expect(TopiPlan.fromJson(const {'gaps': <Object>[]}).readShort, isFalse);
  });

  testWidgets('tab Phân tích nói rõ chỗ em vướng và khi thiếu lần đọc', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appRecordingDatasourceProvider.overrideWithValue(_Fake()),
          topiFlagsProvider.overrideWith(
            (ref) async => const TopiFlags(plan: true),
          ),
          lessonTopiProvider.overrideWith((ref, id) async => _topi),
        ],
        child: const MaterialApp(
          home: TutorRecordingDetailScreen(
            args: RecordingDetailArgs(recordingId: 'rec-1', studentName: 'An'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Phân tích').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Em vướng ở 26:34, 33:09.'), findsOneWidget);
    expect(find.textContaining('chỉ đọc được 2/3'), findsOneWidget);
    expect(find.byIcon(Icons.help_outline_rounded), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
