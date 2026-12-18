import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/core/router/route_observer.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_student_detail_screen.dart';
import 'package:tutora/shared/services/fcm_notification_handler.dart';

/// A [Ref] for calling [refreshOnPush] as the push handler does.
final _refProbe = Provider<Ref>((ref) => ref);

/// The pupil page refreshes by itself (2026-12-18): back from another screen,
/// back from the background, and on a "report ready" push. Only this pupil's
/// lessons and skills are fetched again.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  late int lessons;
  late int skills;
  late int students;
  final nav = GlobalKey<NavigatorState>();

  Future<ProviderContainer> pump(WidgetTester tester) async {
    lessons = 0;
    skills = 0;
    students = 0;
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recorderStudentsProvider.overrideWith((_) async {
            students++;
            return const [
              RecorderStudentDto(
                studentId: 'hs-1',
                fullName: 'HS-1',
                consentStatus: 'parent_confirmed',
              ),
            ];
          }),
          recorderStudentLessonsProvider.overrideWith((_, _) async {
            lessons++;
            return const [];
          }),
          pupilSkillsProvider.overrideWith((_, _) async {
            skills++;
            return TopiPupilSkills.none;
          }),
          topiFlagsNowProvider.overrideWithValue(TopiFlags.off),
        ],
        child: MaterialApp(
          navigatorKey: nav,
          navigatorObservers: [appRouteObserver],
          home: const TutorStudentDetailScreen(studentId: 'hs-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(TutorStudentDetailScreen)),
    );
  }

  testWidgets('back from a report: lessons and skills again', (tester) async {
    await pump(tester);
    expect((lessons, skills), (1, 1));

    final report = nav.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('report')),
    );
    await tester.pumpAndSettle();
    expect((lessons, skills), (1, 1));

    nav.currentState!.pop();
    await tester.pumpAndSettle();
    await report;
    expect((lessons, skills), (2, 2));
  });

  testWidgets('a dialog closing is not coming back', (tester) async {
    await pump(tester);
    final context = tester.element(find.byType(TutorStudentDetailScreen));
    final closed = showDialog<void>(
      context: context,
      builder: (_) => const Text('dialog'),
    );
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    await closed;
    expect((lessons, skills), (1, 1));
  });

  testWidgets('back from the background: the pupil too', (tester) async {
    await pump(tester);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
    expect((lessons, skills, students), (1, 1, 1));
    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
    expect((lessons, skills, students), (2, 2, 2));
  });

  testWidgets('a "report ready" push reloads the open pupil page', (
    tester,
  ) async {
    final container = await pump(tester);
    final ref = container.read(_refProbe);
    refreshOnPush(ref, 'booking_new');
    await tester.pumpAndSettle();
    expect((lessons, skills), (1, 1));

    refreshOnPush(ref, lessonReportReadyType, 'lesson-1');
    await tester.pumpAndSettle();
    expect((lessons, skills), (2, 2));
  });
}
