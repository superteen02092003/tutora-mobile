import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_report_review_screen.dart';

/// Texts of the review screen must match what the backend does.
class _Fake extends AppRecordingDatasource {
  _Fake(this.current) : super(Dio());

  final AppRecordingStatusDto current;

  @override
  Future<AppRecordingStatusDto> status(String recordingId) async => current;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Future<void> pump(WidgetTester tester, AppRecordingStatusDto s) async {
    tester.view.physicalSize = const Size(1500, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appRecordingDatasourceProvider.overrideWithValue(_Fake(s)),
          topiFlagsProvider.overrideWith((ref) async => TopiFlags.off),
        ],
        child: const MaterialApp(
          home: TutorReportReviewScreen(
            args: ReportReviewArgs(recordingId: 'rec-1', studentName: 'HS-1'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  AppRecordingStatusDto awaiting({
    String? content = 'Ôn phân số.',
    bool? aiDrafted,
    int? skillsPending,
  }) => AppRecordingStatusDto(
    recordingId: 'rec-1',
    status: 'awaiting_approval',
    aiStatus: 'done',
    lessonContent: content,
    zaloContent: content,
    aiDrafted: aiDrafted,
    skillsPending: skillsPending,
  );

  testWidgets('preview says a sent report cannot be changed (S4-5)', (
    tester,
  ) async {
    await pump(tester, awaiting());
    final open = find.text('Xem trước tin gửi phụ huynh ›');
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Kiểm tra kỹ: gửi rồi không sửa được'), findsOneWidget);
    expect(find.textContaining('gửi lại được sau khi gửi'), findsNothing);
  });

  test('aiDrafted is read from the status', () {
    AppRecordingStatusDto p(Object? v) => AppRecordingStatusDto.fromJson({
      'status': 'awaiting_approval',
      'aiDrafted': v,
    });
    expect(p(true).aiDrafted, isTrue);
    expect(p(false).aiDrafted, isFalse);
    expect(p(null).aiDrafted, isNull);
  });

  testWidgets('no AI draft (drafts off): no Topi tag, tutor writes (S4-8)', (
    tester,
  ) async {
    await pump(tester, awaiting(content: null, aiDrafted: false));
    expect(find.text('Gợi ý của Topi'), findsNothing);
    expect(find.textContaining('AI đã viết sẵn'), findsNothing);
    expect(find.textContaining('AI soạn'), findsNothing);
    expect(find.textContaining('Bạn tự viết'), findsWidgets);
  });

  test('skillsPending is read from the status', () {
    AppRecordingStatusDto p(Object? v) => AppRecordingStatusDto.fromJson({
      'status': 'awaiting_approval',
      'skillsPending': v,
    });
    expect(p(2).skillsPending, 2);
    expect(p(null).skillsPending, isNull);
  });

  testWidgets('lines not marked yet: "Còn N dòng chưa chốt" before sending', (
    tester,
  ) async {
    await pump(tester, awaiting(skillsPending: 2));
    expect(find.textContaining('Còn 2 dòng chưa chốt.'), findsOneWidget);
    expect(find.textContaining('chỉ được tính khi bạn bấm "Đúng"'), findsOne);
  });

  testWidgets('every line marked, or no skills: no reminder', (tester) async {
    await pump(tester, awaiting(skillsPending: 0));
    expect(find.textContaining('dòng chưa chốt'), findsNothing);
    await pump(tester, awaiting());
    expect(find.textContaining('dòng chưa chốt'), findsNothing);
  });

  testWidgets('waiting: 5–10 minutes for 1–2 hours, the tutor may leave', (
    tester,
  ) async {
    await pump(
      tester,
      const AppRecordingStatusDto(
        recordingId: 'rec-1',
        status: 'processing',
        aiStatus: 'processing',
      ),
    );
    expect(find.text('Đang tạo báo cáo'), findsOneWidget);
    expect(
      find.text(
        'Buổi học 1–2 giờ thường mất khoảng 5–10 phút. Bạn có thể rời app, '
        'xong sẽ có thông báo.',
      ),
      findsOneWidget,
    );
    // Measured 2026-12-17: 8 minutes for 102 minutes, not 1–2.
    expect(find.textContaining('1–2 phút'), findsNothing);
  });

  testWidgets('AI draft: Topi tag and AI caption stay', (tester) async {
    await pump(tester, awaiting(aiDrafted: true));
    expect(find.text('Gợi ý của Topi'), findsWidgets);
    expect(find.textContaining('AI đã viết sẵn'), findsOneWidget);
    expect(find.textContaining('AI soạn, bạn đã duyệt'), findsOneWidget);
  });
}
