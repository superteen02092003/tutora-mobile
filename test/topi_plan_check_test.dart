import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/topi_before_lesson_screen.dart';

/// S6-11: Topi v2 writes the next lesson's check questions in plan.check
/// (no steps). The before-lesson screen must show them, answers hidden.
final _v2 = {
  'gaps': [
    {'node': 'N8.01', 'title': 'Hằng đẳng thức', 'role': 'focus'},
  ],
  'check': [
    {
      'say': 'Hỏi: khai triển giúp cô',
      'problem': '(x+3)**2',
      'answer': 'x**2+6*x+9',
      'skill': 'N8.01',
    },
    {'say': 'Hỏi: còn bài này', 'problem': '(x-2)**2', 'answer': 'x**2-4*x+4'},
    {'say': 'Hỏi: bài cuối', 'problem': '(2*x+1)**2', 'answer': '4*x**2+4*x+1'},
  ],
};

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('plan.check becomes one check step', () {
    final plan = TopiPlan.fromJson(_v2);
    expect(plan.steps, hasLength(1));
    expect(plan.steps.single.name, 'check');
    expect(plan.steps.single.asks, hasLength(3));
    expect(plan.steps.single.asks.first.answer, 'x**2+6*x+9');
  });

  test('v1 steps win over check', () {
    final plan = TopiPlan.fromJson({
      ..._v2,
      'steps': [
        {
          'name': 'homework',
          'minutes': 5,
          'asks': [
            {'say': 'Hỏi: bài về nhà'},
          ],
        },
      ],
    });
    expect(plan.steps.map((s) => s.name), ['homework']);
  });

  test('no check and no steps: no step', () {
    expect(TopiPlan.fromJson({'gaps': _v2['gaps']}).steps, isEmpty);
  });

  testWidgets('the before-lesson screen shows the questions', (tester) async {
    tester.view.physicalSize = const Size(1500, 5000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topiFlagsNowProvider.overrideWithValue(const TopiFlags(plan: true)),
          lessonTopiProvider.overrideWith(
            (ref, id) async => LessonTopi.fromJson({'plan': _v2}),
          ),
        ],
        child: const MaterialApp(
          home: TopiBeforeLessonScreen(
            args: BeforeLessonArgs(lessonId: 'rec-1', studentName: 'HS-1'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('khai triển giúp cô'), findsOneWidget);
    expect(find.text('Xem đáp án (chỉ gia sư)'), findsNWidgets(3));
  });
}
