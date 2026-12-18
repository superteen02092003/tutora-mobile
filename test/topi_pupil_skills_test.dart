import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutora/features/tutor/data/datasources/topi_datasource.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/widgets/topi_pupil_skills.dart';

import '../integration_test/as_built/fake_backend.dart';

/// Kỹ năng của học sinh (V57-Skills): parse, mức, ngày ôn lại.
void main() {
  test('pupil skills from the fake backend', () async {
    final fake = FakeBackend(now: DateTime(2026, 11, 16, 10));
    final ds = TopiDatasource(Dio()..httpClientAdapter = fake);
    final skills = (await ds.getPupilSkills('stu-minh-an')).skills;
    expect(
      fake.log.last,
      'GET /recording/app/topi/students/stu-minh-an/skills',
    );
    expect(skills, hasLength(9));
    expect(skills.where((s) => s.level == TopiLevel.standard), hasLength(5));
    expect(skills.where((s) => s.level == TopiLevel.mastered), hasLength(2));
    final today = DateTime(2026, 11, 16);
    final due = skills.where((s) => s.reviewDue(today)).map((s) => s.name);
    expect(due, ['Hiệu hai bình phương', 'Chia đa thức cho đơn thức']);
    expect(skills.first.name, 'Bỏ ngoặc sau dấu trừ');
    expect(skills.first.lessonsSeen, 3);
  });

  test('unknown or missing fields are skipped', () {
    expect(
      parsePupilSkills({
        'skills': [
          {'node': 'N1', 'level': 'nope'},
          {'level': 'standard'},
          {'node': 'N2', 'level': 'standard'},
        ],
      }).map((s) => s.node),
      ['N2'],
    );
  });

  testWidgets('the levels sheet follows decision 2026-12-08 (S4-3, S6-9)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTopiLevelsSheet(context),
            child: const Text('?'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('khi có gợi ý'), findsNothing);
    expect(find.textContaining('trong buổi, không cần gợi ý'), findsOneWidget);
    expect(
      find.textContaining('1 bài, không cần gợi ý, ở buổi sau'),
      findsOneWidget,
    );
    expect(find.textContaining('2 tuần sau lần đúng đầu tiên'), findsOneWidget);
    expect(find.textContaining('đang thử nghiệm'), findsOneWidget);
    expect(find.textContaining('bạn xác nhận khi lên'), findsNothing);
    expect(topiLevelPlain(TopiLevel.improving), 'tự làm đúng trong buổi');
  });
}
