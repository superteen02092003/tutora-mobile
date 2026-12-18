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

/// The 'Báo cáo' tab of a lesson.
class _Fake extends AppRecordingDatasource {
  _Fake(this.current) : super(Dio());

  AppRecordingStatusDto current;
  int approveCalls = 0;

  @override
  Future<AppRecordingStatusDto> status(String recordingId) async => current;

  @override
  Future<AppRecordingStatusDto> approve(
    String recordingId, {
    required String lessonContent,
    String? homework,
    String? tutorNotes,
    String? zaloContent,
    String? zaloHomework,
    String? zaloNotes,
  }) async {
    approveCalls++;
    return current;
  }

  @override
  Future<AppRecordingStatusDto> complete(
    String recordingId,
    int durationSec, {
    DateTime? recordedAt,
  }) async => current = AppRecordingStatusDto(
    recordingId: recordingId,
    status: 'processing',
    aiStatus: 'pending',
    partCount: current.partCount,
  );
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Future<_Fake> pump(WidgetTester tester, AppRecordingStatusDto s) async {
    tester.view.physicalSize = const Size(1500, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final fake = _Fake(s);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appRecordingDatasourceProvider.overrideWithValue(fake),
          topiFlagsProvider.overrideWith((ref) async => TopiFlags.off),
        ],
        child: const MaterialApp(
          home: TutorRecordingDetailScreen(
            args: RecordingDetailArgs(
              recordingId: 'rec-1',
              studentName: 'HS-1',
              initialTab: 2,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return fake;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  AppRecordingStatusDto sent({bool? aiDrafted}) => AppRecordingStatusDto(
    recordingId: 'rec-1',
    status: 'sent',
    aiStatus: 'done',
    lessonContent: 'Ôn phân số.',
    deliveryStatus: 'sent',
    aiDrafted: aiDrafted,
  );

  testWidgets('a hand-written report carries no Topi tag (S4-8)', (
    tester,
  ) async {
    await pump(tester, sent(aiDrafted: false));
    expect(find.text('Ôn phân số.'), findsOneWidget);
    expect(find.text('Gợi ý của Topi'), findsNothing);
    await unmount(tester);
  });

  testWidgets('an AI-drafted report keeps the Topi tag', (tester) async {
    await pump(tester, sent(aiDrafted: true));
    expect(find.text('Gợi ý của Topi'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the new AI draft fills the fields after a retry (S4-6)', (
    tester,
  ) async {
    // Failed with no text: the empty fields are drawn, then 'Thử lại AI'.
    final fake = await pump(
      tester,
      const AppRecordingStatusDto(
        recordingId: 'rec-1',
        status: 'failed',
        aiStatus: 'failed',
        partCount: 2,
      ),
    );
    expect(find.byType(TextField), findsNWidgets(3));
    final retry = find.text('Thử lại AI');
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pump();
    fake.current = const AppRecordingStatusDto(
      recordingId: 'rec-1',
      status: 'awaiting_approval',
      aiStatus: 'done',
      partCount: 2,
      zaloContent: 'abc',
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.widgetWithText(TextField, 'abc'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a field the tutor started is not overwritten', (tester) async {
    final fake = await pump(
      tester,
      const AppRecordingStatusDto(
        recordingId: 'rec-1',
        status: 'failed',
        aiStatus: 'failed',
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'Của GS-1');
    fake.current = const AppRecordingStatusDto(
      recordingId: 'rec-1',
      status: 'awaiting_approval',
      aiStatus: 'done',
      zaloContent: 'abc',
    );
    // Pull to refresh reloads the status.
    await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Của GS-1'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'abc'), findsNothing);
    await unmount(tester);
  });

  testWidgets('each field shows the 200 limit and over it is not sent (S4-7)', (
    tester,
  ) async {
    final fake = await pump(
      tester,
      const AppRecordingStatusDto(
        recordingId: 'rec-1',
        status: 'awaiting_approval',
        aiStatus: 'done',
        zaloContent: 'Ôn phân số.',
      ),
    );
    expect(find.text('11/200'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'a' * 350);
    await tester.pump();
    expect(find.text('350/200'), findsOneWidget);
    final send = find.text('Gửi phụ huynh');
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pump();
    expect(fake.approveCalls, 0);
    expect(find.text('Mỗi mục tối đa 200 ký tự.'), findsOneWidget);
    await unmount(tester);
  });
}
