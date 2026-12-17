import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/core/network/api_client.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/core/storage/secure_storage.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/datasources/voice_sample_datasource.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/presentation/providers/lesson_recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/voice_sample_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_voice_onboarding_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_student_form_screen.dart';

import '../integration_test/as_built/fake_backend.dart';
import '../integration_test/as_built/fakes.dart';
import 'support/import_fakes.dart' show networkError;
import 'support/voice_fakes.dart';

const _required = VoiceSampleStatus(
  ready: false,
  consentVersion: 'voice-v1',
  required: true,
);

/// Bước thu mẫu giọng ở lần đầu vào app, và cửa chặn trước khi thêm học sinh.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  late FakeVoiceApi api;
  late FakeVoiceRecorder mic;
  late FakeStorage storage;
  late Set<String> putOff;

  setUp(() {
    api = FakeVoiceApi(_required);
    mic = FakeVoiceRecorder();
    storage = FakeStorage()..voiceAsked = false;
    putOff = {};
  });

  Future<void> pump(
    WidgetTester tester, {
    required String at,
    List<RecorderStudentDto> students = const [],
  }) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://test.invalid/api'))
      ..httpClientAdapter = FakeBackend();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(dio),
          secureStorageProvider.overrideWithValue(storage),
          voiceOnboardingPutOffProvider.overrideWithValue(putOff),
          voiceSampleDatasourceProvider.overrideWithValue(api),
          voiceClipRecorderProvider.overrideWithValue(mic),
          voiceClipPlayerProvider.overrideWithValue(FakeVoicePlayer()),
          recorderStudentsProvider.overrideWith((ref) async => students),
          lessonRecordingProvider.overrideWith(
            (ref) => FakeRecordingNotifier(AppRecordingDatasource(dio)),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: at,
            routes: [
              GoRoute(
                path: AppRoutes.tutorHome,
                builder: (context, _) => Scaffold(
                  body: TextButton(
                    onPressed: () => TutorStudentFormScreen.open(context),
                    child: const Text('HOME'),
                  ),
                ),
              ),
              GoRoute(
                path: AppRoutes.login,
                builder: (_, _) => const Text('LOGIN'),
              ),
              GoRoute(
                path: AppRoutes.tutorVoiceOnboarding,
                builder: (_, _) => const TutorVoiceOnboardingScreen(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> firstRun(
    WidgetTester tester, {
    List<RecorderStudentDto> students = const [],
  }) => pump(tester, at: AppRoutes.tutorVoiceOnboarding, students: students);

  Future<void> recordAndSend(WidgetTester tester) async {
    await tester.tap(find.text('Bắt đầu ghi'));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      mic.say(-25, times: 5);
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(find.text('Dừng'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(find.text('Dùng bản này'));
    await tester.pumpAndSettle();
  }

  Future<bool> due() => voiceOnboardingDue(
    storage,
    putOff,
    '00000000-0000-0000-0000-00000000ha01',
  );

  testWidgets('required: no way past but recording or signing out', (
    tester,
  ) async {
    await firstRun(tester);
    expect(find.text('Mẫu giọng của bạn'), findsOneWidget);
    expect(find.textContaining('mới thêm được học sinh'), findsOneWidget);
    expect(find.text('Để sau'), findsNothing);
    expect(find.text('Đăng xuất'), findsOneWidget);
    expect(await due(), isTrue);

    await recordAndSend(tester);
    expect(find.text('Đã có mẫu giọng'), findsOneWidget);
    expect(find.text('Đăng xuất'), findsNothing);
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
    expect(await due(), isFalse);
  });

  testWidgets('not required: can be put off, once', (tester) async {
    api.current = voiceNone;
    await firstRun(tester);
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
    expect(await due(), isFalse);
  });

  testWidgets('straight home: sample there, older server, has pupils', (
    tester,
  ) async {
    for (final (status, students) in [
      (voiceReady, const <RecorderStudentDto>[]),
      (null, const <RecorderStudentDto>[]),
      (
        _required,
        [
          RecorderStudentDto.fromJson(const {
            'studentId': 's1',
            'fullName': 'HS-1',
          }),
        ],
      ),
    ]) {
      api.current = status;
      await firstRun(tester, students: students);
      expect(find.text('HOME'), findsOneWidget, reason: '$status');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('no network: home now, asked again at the next start', (
    tester,
  ) async {
    api.statusError = networkError();
    await firstRun(tester);
    expect(find.text('HOME'), findsOneWidget);
    expect(await due(), isFalse); // không vòng lại trong lần mở này
    putOff.clear();
    expect(await due(), isTrue);
  });

  testWidgets('a new pupil waits for the sample', (tester) async {
    await pump(tester, at: AppRoutes.tutorHome);
    await tester.tap(find.text('HOME'));
    await tester.pumpAndSettle();
    expect(find.text('Thu mẫu giọng trước nhé'), findsOneWidget);
    await tester.tap(find.text('Đóng'));
    await tester.pumpAndSettle();
    expect(find.byType(TutorStudentFormScreen), findsNothing);

    await tester.tap(find.text('HOME'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Thu giọng'));
    await tester.pumpAndSettle();
    expect(find.text('Để sau'), findsNothing);
    await recordAndSend(tester);
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(find.byType(TutorStudentFormScreen), findsOneWidget);
  });

  testWidgets('a pupil is added as before where it is not required', (
    tester,
  ) async {
    api.current = voiceNone;
    await pump(tester, at: AppRoutes.tutorHome);
    await tester.tap(find.text('HOME'));
    await tester.pumpAndSettle();
    expect(find.byType(TutorStudentFormScreen), findsOneWidget);
  });
}
