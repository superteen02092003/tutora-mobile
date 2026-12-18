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

  AppRecordingStatusDto awaiting({String? content = 'Ôn phân số.'}) =>
      AppRecordingStatusDto(
        recordingId: 'rec-1',
        status: 'awaiting_approval',
        aiStatus: 'done',
        lessonContent: content,
        zaloContent: content,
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
}
