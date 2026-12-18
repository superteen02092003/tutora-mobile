import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/datasources/topi_datasource.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/data/models/topi_review_models.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_detail_screen.dart';

/// S4-10: the 'Phân tích' tab reloads Topi when the analysis finishes, and is
/// never a blank page.
class _Rec extends AppRecordingDatasource {
  _Rec(this.current) : super(Dio());

  AppRecordingStatusDto current;

  @override
  Future<AppRecordingStatusDto> status(String recordingId) async => current;
}

class _Topi extends TopiDatasource {
  _Topi() : super(Dio());

  LessonTopi? topi;
  List<SkillReviewItem> review = const [];

  @override
  Future<LessonTopi?> getLessonTopi(String lessonId) async => topi;

  @override
  Future<List<SkillReviewItem>> getSkillReview(String lessonId) async => review;
}

const _item = SkillReviewItem(
  id: 'e1',
  node: 'N8.01',
  nameVi: 'Hằng đẳng thức',
  fromLevel: 'to_do',
  toLevel: 'improving',
  status: 'proposed',
);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Future<(_Rec, _Topi)> pump(
    WidgetTester tester,
    AppRecordingStatusDto s,
    TopiFlags flags,
  ) async {
    tester.view.physicalSize = const Size(1500, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final rec = _Rec(s);
    final topi = _Topi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appRecordingDatasourceProvider.overrideWithValue(rec),
          topiDatasourceProvider.overrideWithValue(topi),
          topiFlagsProvider.overrideWith((ref) async => flags),
        ],
        child: const MaterialApp(
          home: TutorRecordingDetailScreen(
            args: RecordingDetailArgs(
              recordingId: 'rec-1',
              studentName: 'HS-1',
              initialTab: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return (rec, topi);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('gaps and skills appear when the analysis finishes', (
    tester,
  ) async {
    final (rec, topi) = await pump(
      tester,
      const AppRecordingStatusDto(
        recordingId: 'rec-1',
        status: 'processing',
        aiStatus: 'pending',
      ),
      const TopiFlags(plan: true, skills: true),
    );
    expect(find.textContaining('Topi đang đọc buổi học'), findsOneWidget);

    topi
      ..topi = const LessonTopi(
        plan: TopiPlan(gaps: [TopiGap(rank: 1, title: 'Bỏ ngoặc')]),
      )
      ..review = const [_item];
    rec.current = const AppRecordingStatusDto(
      recordingId: 'rec-1',
      status: 'awaiting_approval',
      aiStatus: 'done',
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Bỏ ngoặc'), findsWidgets);
    expect(find.text('Hằng đẳng thức'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('nothing found: a note instead of a blank tab', (tester) async {
    await pump(
      tester,
      const AppRecordingStatusDto(
        recordingId: 'rec-1',
        status: 'sent',
        aiStatus: 'done',
        deliveryStatus: 'sent',
        sessionMinutes: SessionMinutesDto(),
      ),
      TopiFlags.off,
    );
    expect(find.textContaining('Topi chưa có phân tích'), findsOneWidget);
    await unmount(tester);
  });
}
