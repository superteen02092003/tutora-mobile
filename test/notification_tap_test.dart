import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_notifications_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_detail_screen.dart';
import 'package:tutora/shared/datasources/notification_datasource.dart';
import 'package:tutora/shared/models/notification_models.dart';

/// Chạm thông báo báo cáo mở đúng buổi học.
class _Api implements NotificationDatasource {
  _Api(this.type, this.referenceId);

  final String type;
  final String? referenceId;
  final List<int> read = [];

  @override
  Future<List<NotificationDto>> getMyNotifications() async => [
    NotificationDto(
      id: 7,
      userId: 'u',
      title: 'Báo cáo đã sẵn sàng',
      message: 'Mở để xem và duyệt.',
      isRead: false,
      createdAt: DateTime(2026, 12, 18),
      type: type,
      referenceId: referenceId,
    ),
  ];

  @override
  Future<void> markAsRead(int id) async => read.add(id);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<(_Api, List<RecordingDetailArgs>)> tapNotice(
    WidgetTester tester,
    String type,
    String? referenceId,
  ) async {
    final api = _Api(type, referenceId);
    final opened = <RecordingDetailArgs>[];
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const TutorNotificationsScreen()),
        GoRoute(
          path: AppRoutes.tutorRecordingDetail,
          builder: (_, state) {
            opened.add(state.extra! as RecordingDetailArgs);
            return const Scaffold(body: Text('lesson'));
          },
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [notificationDatasourceProvider.overrideWithValue(api)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Báo cáo đã sẵn sàng'));
    await tester.pumpAndSettle();
    return (api, opened);
  }

  for (final type in [
    'lesson_report_ai_fill_ready',
    'lesson_report_ai_failed',
  ]) {
    testWidgets('$type opens its lesson and is marked read', (tester) async {
      final (api, opened) = await tapNotice(tester, type, 'lesson-1');
      expect(find.text('lesson'), findsOneWidget);
      expect(opened.first.recordingId, 'lesson-1');
      expect(api.read, [7]);
    });
  }

  testWidgets('a notice without a lesson, or of another kind, only marks', (
    tester,
  ) async {
    final (api, opened) = await tapNotice(tester, 'warning', 'x');
    expect(opened, isEmpty);
    expect(api.read, [7]);
    expect(tester.takeException(), isNull);
  });
}
