import 'dart:async';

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
import 'package:tutora/features/tutor/data/models/voice_sample_text.dart';
import 'package:tutora/features/tutor/data/services/lesson_recorder.dart';
import 'package:tutora/features/tutor/presentation/providers/lesson_recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/voice_sample_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_profile/tutor_profile_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recorder_entry_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_voice_sample_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recordings_screen.dart';

import '../integration_test/as_built/fake_backend.dart';
import '../integration_test/as_built/fakes.dart';
import 'support/import_fakes.dart' show apiError, networkError;
import 'support/voice_fakes.dart';

/// Màn "Mẫu giọng của bạn" và các lối vào, với máy ghi, máy phát và API giả.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  late FakeVoiceApi api;
  late FakeVoiceRecorder mic;
  late FakeVoicePlayer player;
  late FakeStorage storage;
  late FakeRecordingNotifier lesson;

  setUp(() {
    api = FakeVoiceApi();
    mic = FakeVoiceRecorder();
    player = FakeVoicePlayer();
    storage = FakeStorage();
  });

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    Scenario scenario = Scenario.loaded,
  }) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // ".invalid" không bao giờ phân giải: không có lệnh nào ra mạng.
    final dio = Dio(BaseOptions(baseUrl: 'http://test.invalid/api'))
      ..httpClientAdapter = (FakeBackend()..scenario = scenario);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(dio),
          secureStorageProvider.overrideWithValue(storage),
          voiceSampleDatasourceProvider.overrideWithValue(api),
          voiceClipRecorderProvider.overrideWithValue(mic),
          voiceClipPlayerProvider.overrideWithValue(player),
          lessonRecordingProvider.overrideWith(
            (ref) =>
                lesson = FakeRecordingNotifier(AppRecordingDatasource(dio)),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => home),
              GoRoute(
                path: AppRoutes.tutorVoiceSample,
                builder: (_, _) => const TutorVoiceSampleScreen(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) =>
      pump(tester, const TutorVoiceSampleScreen());

  /// Bấm ghi và đọc [seconds] giây ở mức [db].
  Future<void> read(WidgetTester tester, int seconds, {double db = -25}) async {
    await tester.tap(find.text('Bắt đầu ghi'));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < seconds; i++) {
      mic.say(db, times: 5);
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump();
  }

  Future<void> toReview(WidgetTester tester) async {
    await read(tester, 40);
    await tester.tap(find.text('Dừng'));
    await tester.pumpAndSettle();
  }

  Future<void> agreeAndSend(WidgetTester tester) async {
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(find.text('Dùng bản này'));
    await tester.pump();
  }

  FilledButton cta(WidgetTester tester, String label) =>
      tester.widget(find.widgetWithText(FilledButton, label));

  testWidgets('none: why, passage, quiet place, record', (tester) async {
    await open(tester);
    expect(find.text('Mẫu giọng của bạn'), findsOneWidget);
    expect(find.textContaining('phân biệt giọng của bạn'), findsOneWidget);
    expect(find.text(voicePassage), findsOneWidget);
    expect(
      find.textContaining('Chọn chỗ yên tĩnh', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Bắt đầu ghi'), findsOneWidget);
    expect(find.text('Xoá mẫu giọng'), findsNothing);
    expect(find.byType(CheckboxListTile), findsNothing);
  });

  testWidgets('recording: clock, stop only from 30 s, passage stays', (
    tester,
  ) async {
    await open(tester);
    await read(tester, 12);
    expect(find.text('0:12'), findsOneWidget);
    expect(find.text('/ 1:00'), findsOneWidget);
    expect(find.text('Nghe rõ'), findsOneWidget);
    expect(find.text(voicePassage), findsOneWidget);
    expect(cta(tester, 'Dừng được sau 18 giây').onPressed, isNull);
    mic.say(-60, times: 20);
    await tester.pump();
    await tester.pump();
    expect(find.text('Hơi nhỏ, đọc to hơn'), findsOneWidget);
    await tester.pump(const Duration(seconds: 18));
    expect(cta(tester, 'Dừng').onPressed, isNotNull);
    await tester.tap(find.text('Huỷ'));
    await tester.pumpAndSettle();
    expect(find.text('Bắt đầu ghi'), findsOneWidget);
    expect(mic.files, isEmpty);
  });

  testWidgets('stops by itself at 60 s', (tester) async {
    await open(tester);
    await read(tester, 60);
    await tester.pumpAndSettle();
    expect(mic.recording, isFalse);
    expect(find.text('60 giây'), findsOneWidget);
    expect(find.text('Dùng bản này'), findsOneWidget);
  });

  testWidgets('review: listen, consent unticked, sent only with the tick', (
    tester,
  ) async {
    await open(tester);
    mic.seconds = 39;
    await toReview(tester);
    expect(find.text('39 giây'), findsOneWidget);

    await tester.tap(find.byTooltip('Nghe lại'));
    await tester.pumpAndSettle();
    expect(player.played, ['take-1']);
    await tester.tap(find.byTooltip('Dừng nghe'));
    await tester.pumpAndSettle();
    expect(player.on, isFalse);

    expect(find.text(voiceConsentText), findsOneWidget);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    expect(cta(tester, 'Dùng bản này').onPressed, isNull);
    expect(find.textContaining('Đánh dấu ô đồng ý'), findsOneWidget);

    await agreeAndSend(tester);
    await tester.pumpAndSettle();
    expect(api.log, [
      'status',
      'url',
      'put https://storage.test/1 take-1',
      'complete up-1 39 voice-v1',
    ]);
    expect(mic.files, isEmpty);
    expect(find.text('Đã có mẫu giọng'), findsOneWidget);
  });

  testWidgets('retake deletes the clip and asks for consent again', (
    tester,
  ) async {
    await open(tester);
    await toReview(tester);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(find.text('Thu lại'));
    await tester.pumpAndSettle();
    expect(mic.files, isEmpty);
    await toReview(tester);
    expect(cta(tester, 'Dùng bản này').onPressed, isNull);
  });

  testWidgets('a quiet clip is refused before any upload', (tester) async {
    await open(tester);
    await read(tester, 40, db: -55);
    await tester.tap(find.text('Dừng'));
    await tester.pumpAndSettle();
    expect(find.textContaining('hơi nhỏ'), findsOneWidget);
    expect(find.text('Bắt đầu ghi'), findsOneWidget);
    expect(mic.files, isEmpty);
    expect(api.log, ['status']);
  });

  testWidgets('a file cut short by the system is refused', (tester) async {
    await open(tester);
    mic.seconds = 9;
    await toReview(tester);
    expect(find.textContaining('bị ngắt giữa chừng'), findsOneWidget);
    expect(mic.files, isEmpty);
  });

  testWidgets('upload fails: clip and consent kept, retry takes a fresh link', (
    tester,
  ) async {
    api.putError = apiError(403, 'x', 'AccessDenied in English');
    await open(tester);
    await toReview(tester);
    await agreeAndSend(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa gửi được'), findsOneWidget);
    expect(find.textContaining('AccessDenied'), findsNothing);
    expect(mic.files, {'take-1'});

    api
      ..putError = null
      ..log.clear();
    await tester.tap(find.text('Dùng bản này'));
    await tester.pumpAndSettle();
    expect(api.log, [
      'url',
      'put https://storage.test/2 take-1',
      'complete up-2 40 voice-v1',
    ]);
    expect(find.text('Đã có mẫu giọng'), findsOneWidget);
  });

  testWidgets('storage that never answers: given up after a minute', (
    tester,
  ) async {
    api.holdPut = Completer<void>();
    await open(tester);
    await toReview(tester);
    await agreeAndSend(tester);
    expect(cta(tester, 'Đang gửi…').onPressed, isNull);
    await tester.pump(const Duration(seconds: 61));
    await tester.pumpAndSettle();
    expect(api.cancelToken!.isCancelled, isTrue);
    expect(find.textContaining('Chưa gửi được'), findsOneWidget);
    expect(mic.files, {'take-1'});
  });

  testWidgets('a refusal shows what the server says', (tester) async {
    api.completeError = apiError(400, 'bad', 'Bản ghi quá ngắn.');
    await open(tester);
    await toReview(tester);
    await agreeAndSend(tester);
    await tester.pumpAndSettle();
    expect(find.text('Bản ghi quá ngắn.'), findsOneWidget);
    expect(mic.files, {'take-1'});
  });

  testWidgets('ready: date, redo keeps the old one, delete asks first', (
    tester,
  ) async {
    api.current = voiceReady;
    await open(tester);
    expect(find.text('Thu ngày 5/12/2026 · 45 giây'), findsOneWidget);

    await tester.tap(find.text('Thu lại'));
    await tester.pumpAndSettle();
    expect(find.text('Bắt đầu ghi'), findsOneWidget);
    await tester.tap(find.text('Giữ mẫu đang có'));
    await tester.pumpAndSettle();

    Future<void> delete(String answer) async {
      await tester.tap(find.text('Xoá mẫu giọng'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(answer));
      await tester.pumpAndSettle();
    }

    await delete('Giữ lại');
    expect(api.log, ['status']);

    api.deleteError = networkError();
    await delete('Xoá');
    expect(find.textContaining('Chưa xoá được'), findsOneWidget);
    expect(find.text('Đã có mẫu giọng'), findsOneWidget);

    api.deleteError = null;
    await delete('Xoá');
    expect(find.text('Bắt đầu ghi'), findsOneWidget);
  });

  testWidgets('status not loaded: try again', (tester) async {
    api.statusError = networkError();
    await open(tester);
    expect(find.textContaining('Chưa tải được'), findsOneWidget);
    api.statusError = null;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Bắt đầu ghi'), findsOneWidget);
  });

  testWidgets('older server: nothing to record', (tester) async {
    api.statusError = apiError(404, null, '');
    await open(tester);
    expect(find.textContaining('chưa dùng được'), findsOneWidget);
    expect(find.text('Bắt đầu ghi'), findsNothing);
  });

  testWidgets('server wants a newer consent text: no recording', (
    tester,
  ) async {
    api.current = const VoiceSampleStatus(
      ready: false,
      consentVersion: 'voice-v2',
    );
    await open(tester);
    expect(find.textContaining('cập nhật TopTutor'), findsOneWidget);
    expect(find.text('Bắt đầu ghi'), findsNothing);
  });

  testWidgets('microphone: explained first, refusal is told', (tester) async {
    mic
      ..permission = false
      ..startError = const RecorderException(RecorderFailure.permissionDenied);
    await open(tester);
    await tester.tap(find.text('Bắt đầu ghi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();
    expect(mic.starts, 0);
    await tester.tap(find.text('Bắt đầu ghi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(mic.starts, 1);
    expect(find.textContaining('Chưa có quyền dùng micro'), findsOneWidget);
  });

  testWidgets('never while a lesson is being recorded', (tester) async {
    await open(tester);
    await lesson.start(lessonId: 0, studentName: 'Minh An');
    await tester.pump();
    await tester.tap(find.text('Bắt đầu ghi'));
    await tester.pumpAndSettle();
    expect(mic.starts, 0);
    expect(find.textContaining('Đang có buổi ghi âm'), findsOneWidget);
  });

  testWidgets('a lesson that starts takes the microphone', (tester) async {
    await open(tester);
    await read(tester, 35);
    await lesson.start(lessonId: 0, studentName: 'Minh An');
    await tester.pumpAndSettle();
    expect(mic.recording, isFalse);
    expect(mic.files, isEmpty);
    expect(find.textContaining('buổi học bắt đầu ghi âm'), findsOneWidget);
  });

  testWidgets('a lesson that starts while the microphone opens wins too', (
    tester,
  ) async {
    mic.holdStart = Completer<void>();
    await open(tester);
    await tester.tap(find.text('Bắt đầu ghi'));
    await tester.pump();
    await lesson.start(lessonId: 0, studentName: 'Minh An');
    await tester.pump();
    mic.holdStart!.complete();
    await tester.pumpAndSettle();
    expect(mic.recording, isFalse);
    expect(mic.files, isEmpty);
  });

  testWidgets('app hidden: a long enough take is kept, a short one is not', (
    tester,
  ) async {
    void hide() {
      const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
    }

    await open(tester);
    await read(tester, 10);
    hide();
    await tester.pumpAndSettle();
    expect(find.textContaining('bị ngắt giữa chừng'), findsOneWidget);
    expect(mic.files, isEmpty);

    await read(tester, 33);
    hide();
    await tester.pumpAndSettle();
    expect(find.text('Dùng bản này'), findsOneWidget);
  });

  group('leaving the screen', () {
    Future<void> openFromHome(WidgetTester tester) async {
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                unawaited(context.push(AppRoutes.tutorVoiceSample)),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> leave(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
    }

    testWidgets('while recording: stopped and deleted', (tester) async {
      await openFromHome(tester);
      await read(tester, 10);
      await leave(tester);
      expect(mic.recording, isFalse);
      expect(mic.files, isEmpty);
    });

    testWidgets('while the microphone opens: stopped and deleted', (
      tester,
    ) async {
      mic.holdStart = Completer<void>();
      await openFromHome(tester);
      await tester.tap(find.text('Bắt đầu ghi'));
      await tester.pump();
      await leave(tester);
      mic.holdStart!.complete();
      await tester.pumpAndSettle();
      expect(mic.recording, isFalse);
      expect(mic.files, isEmpty);
    });

    testWidgets('with a clip in review: deleted', (tester) async {
      await openFromHome(tester);
      await toReview(tester);
      expect(mic.files, {'take-1'});
      await leave(tester);
      expect(mic.files, isEmpty);
    });

    testWidgets('while sending: upload stopped, nothing completed', (
      tester,
    ) async {
      api.holdPut = Completer<void>();
      await openFromHome(tester);
      await toReview(tester);
      await agreeAndSend(tester);
      await leave(tester);
      expect(api.cancelToken!.isCancelled, isTrue);
      api.holdPut!.complete();
      await tester.pumpAndSettle();
      expect(api.log.where((l) => l.startsWith('complete')), isEmpty);
      expect(mic.files, isEmpty);
    });
  });

  group('card where recording starts', () {
    final card = find.text('Thu mẫu giọng của bạn');

    for (final (name, screen) in <(String, Widget)>[
      ('recordings', const TutorRecordingsScreen()),
      ('entry sheet', const TutorRecorderEntryScreen()),
    ]) {
      testWidgets('$name: shown without a sample, then dismissed', (
        tester,
      ) async {
        // Chưa có học sinh: font của test rộng hơn font thật, làm tràn hàng học
        // sinh có sẵn trong sheet.
        await pump(tester, screen, scenario: Scenario.empty);
        expect(card, findsOneWidget);
        await tester.tap(find.byTooltip('Để sau'));
        await tester.pumpAndSettle();
        expect(card, findsNothing);
        expect(storage.voiceCardDismissedAt, isNotNull);
      });
    }

    testWidgets('opens the screen; gone once there is a sample', (
      tester,
    ) async {
      await pump(tester, const TutorRecordingsScreen());
      await tester.tap(card);
      await tester.pumpAndSettle();
      await toReview(tester);
      await agreeAndSend(tester);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Ghi âm buổi học'), findsOneWidget);
      expect(card, findsNothing);
    });

    for (final (name, status, error)
        in <(String, VoiceSampleStatus?, Exception?)>[
          ('a sample is there', voiceReady, null),
          ('older server', null, apiError(404, null, '')),
          ('status unknown', null, networkError()),
        ]) {
      testWidgets('hidden: $name', (tester) async {
        api
          ..current = status
          ..statusError = error;
        await pump(tester, const TutorRecordingsScreen());
        expect(api.log, ['status']);
        expect(card, findsNothing);
      });
    }

    testWidgets('hidden while a lesson is being recorded', (tester) async {
      await pump(tester, const TutorRecordingsScreen());
      expect(card, findsOneWidget);
      await lesson.start(lessonId: 0, studentName: 'Minh An');
      await tester.pumpAndSettle();
      expect(card, findsNothing);
    });
  });

  group('settings row', () {
    final row = find.text('Mẫu giọng của bạn');

    testWidgets('opens the screen', (tester) async {
      await pump(tester, const TutorProfileScreen());
      expect(row, findsOneWidget);
      expect(find.text('Chưa có'), findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(TutorVoiceSampleScreen), findsOneWidget);
    });

    testWidgets('older server: no row', (tester) async {
      api.statusError = apiError(404, null, '');
      await pump(tester, const TutorProfileScreen());
      expect(find.text('Mẹo ghi âm'), findsOneWidget);
      expect(row, findsNothing);
    });
  });

  testWidgets('small phone, large text: nothing overflows', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(960, 1704);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await toReview(tester);
    expect(tester.takeException(), isNull);
  });
}
