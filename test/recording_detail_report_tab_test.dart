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

  @override
  Future<AppRecordingStatusDto> status(String recordingId) async => current;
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
}
