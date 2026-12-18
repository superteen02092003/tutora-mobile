import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_student_detail_screen.dart';

/// S2-6 / S6-6: the tutor's tick alone does not let the server record, so the
/// pupil page must not say that consent is in place.
void main() {
  RecorderStudentDto pupil(String status) => RecorderStudentDto(
    studentId: 'hs-1',
    fullName: 'Học sinh Mít',
    consentStatus: status,
  );

  test('only the parent confirmation counts as confirmed', () {
    expect(pupil('tutor_confirmed').parentConfirmed, isFalse);
    expect(pupil('unknown').parentConfirmed, isFalse);
    expect(pupil('parent_confirmed').parentConfirmed, isTrue);
  });

  Future<void> pumpDetail(WidgetTester tester, String status) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recorderStudentsProvider.overrideWith((_) async => [pupil(status)]),
          recorderStudentLessonsProvider.overrideWith((_, _) async => []),
          topiFlagsNowProvider.overrideWithValue(TopiFlags.off),
        ],
        child: const MaterialApp(
          home: TutorStudentDetailScreen(studentId: 'hs-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('tutor_confirmed: the pupil page says it waits for the parent', (
    tester,
  ) async {
    await pumpDetail(tester, 'tutor_confirmed');
    expect(find.textContaining('Chờ phụ huynh đồng ý'), findsOneWidget);
    expect(find.textContaining('cần phụ huynh đồng ý trước'), findsOneWidget);
    expect(find.textContaining('Bạn đã xác nhận'), findsNothing);
  });

  testWidgets('parent_confirmed: no warning', (tester) async {
    await pumpDetail(tester, 'parent_confirmed');
    expect(find.text('Phụ huynh đã xác nhận đồng ý ghi âm'), findsOneWidget);
    expect(find.textContaining('cần phụ huynh đồng ý trước'), findsNothing);
  });
}
