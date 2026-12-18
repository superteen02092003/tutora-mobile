import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/datasources/recorder_datasource.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/consent_text.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/services/import_keep_alive.dart';
import 'package:tutora/features/tutor/data/services/recording_import.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/import_recording.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_report_review_screen.dart';
import 'package:tutora/features/tutor/presentation/widgets/import_recording_widgets.dart';

import 'import_keep_alive_test.dart' show FakeNotices;
import 'support/import_fakes.dart';

class _Picker extends FilePickerPlatform {
  _Picker(this.paths);

  final List<String> paths;
  bool? multiple;
  int cleared = 0;

  @override
  Future<bool?> clearTemporaryFiles() async {
    cleared++;
    return true;
  }

  bool? data;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    dynamic Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
  }) async {
    multiple = allowMultiple;
    data = withData;
    return FilePickerResult([
      for (final p in paths)
        PlatformFile(name: p.split('/').last, size: 1, path: p),
    ]);
  }
}

/// Các buổi của học sinh, cho gợi ý buổi của file nhập.
class _Lessons extends RecorderDatasource {
  _Lessons(this.list) : super(Dio());

  final List<RecorderLessonDto> list;
  final asked = <String?>[];

  @override
  Future<List<RecorderLessonDto>> lessons({
    DateTime? from,
    DateTime? to,
    String? studentId,
  }) async {
    asked.add(studentId);
    return list;
  }
}

/// PUT không bao giờ xong: hộp thoại đứng ở giữa.
class _HangingApi extends FakeImportApi {
  @override
  Future<void> uploadChunk(
    String url,
    File file, {
    required int start,
    required int end,
    void Function(int sent)? onSent,
    CancelToken? cancelToken,
  }) {
    onSent?.call(2);
    return Completer<void>().future;
  }
}

/// PUT chỉ dừng khi bị huỷ, như Dio thật.
class _UntilCancelled extends FakeImportApi {
  @override
  Future<void> uploadChunk(
    String url,
    File file, {
    required int start,
    required int end,
    void Function(int sent)? onSent,
    CancelToken? cancelToken,
  }) async {
    onSent?.call(2);
    await cancelToken!.whenCancel;
    throw DioException.requestCancelled(
      requestOptions: RequestOptions(path: url),
      reason: null,
    );
  }
}

/// Nhập file ghi âm: sheet thứ tự, hộp thoại tải và cả luồng với bộ chọn giả.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  ImportFile file(String name, int minutes) =>
      ImportFile(name: name, path: name, bytes: 10, seconds: minutes * 60);

  group('order sheet', () {
    Future<List<ImportFile>? Function()> pump(
      WidgetTester tester,
      List<ImportFile> files,
    ) async {
      phone(tester);
      List<ImportFile>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await showImportOrderSheet(context, files),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return () => result;
    }

    testWidgets('natural order, lengths, total', (tester) async {
      final result = await pump(tester, [
        file('REC10.m4a', 25),
        file('REC2.m4a', 45),
      ]);
      expect(find.text('1. REC2.m4a'), findsOneWidget);
      expect(find.text('2. REC10.m4a'), findsOneWidget);
      expect(find.text('45 phút'), findsOneWidget);
      expect(find.text('Tổng: 2 file · 1 giờ 10 phút'), findsOneWidget);
      expect(find.textContaining('MỘT buổi học'), findsOneWidget);
      await tester.tap(find.text('Tiếp tục'));
      await tester.pumpAndSettle();
      expect(result()!.map((f) => f.name), ['REC2.m4a', 'REC10.m4a']);
    });

    testWidgets('drag the first file to the end, remove one', (tester) async {
      final result = await pump(tester, [
        file('a.m4a', 10),
        file('b.m4a', 20),
        file('c.m4a', 30),
      ]);
      final handle = find.byIcon(Icons.drag_handle_rounded).first;
      final g = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text('3. a.m4a'), findsOneWidget);

      await tester.tap(find.byTooltip('Bỏ file này').first);
      await tester.pumpAndSettle();
      expect(find.text('Tổng: 2 file · 40 phút'), findsOneWidget);
      await tester.tap(find.text('Tiếp tục'));
      await tester.pumpAndSettle();
      expect(result()!.map((f) => f.name), ['c.m4a', 'a.m4a']);
    });

    testWidgets('21 files: told so, goes on after one is removed', (
      tester,
    ) async {
      final result = await pump(tester, [
        for (var i = 1; i <= 21; i++) file('r$i.m4a', 5),
      ]);
      expect(find.textContaining('tối đa 20 file'), findsOneWidget);
      await tester.tap(find.text('Tiếp tục'));
      await tester.pumpAndSettle();
      expect(result(), isNull);
      expect(find.text('Tiếp tục'), findsOneWidget);
      await tester.tap(find.byTooltip('Bỏ file này').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tiếp tục'));
      await tester.pumpAndSettle();
      expect(result(), hasLength(20));
    });
  });

  group('progress dialog', () {
    Future<(AppRecordingStatusDto? Function(), bool Function())> pump(
      WidgetTester tester,
      FakeImportApi api,
    ) async {
      phone(tester);
      final u = ImportUpload(
        api: api,
        studentId: 'HS-1',
        files: [file('a.m4a', 60)],
        recordedAt: DateTime(2026, 12),
        importId: 'id-1',
        chunkBytes: 5,
        wait: (_) async {},
      );
      AppRecordingStatusDto? status;
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                unawaited(u.run());
                status = await showImportProgress(context, u);
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return (() => status, () => closed);
    }

    testWidgets('failed: "Thử lại" goes on with the same import', (
      tester,
    ) async {
      final api = FakeImportApi()..failPutsFrom = (chunk: 1, times: 3);
      final (status, closed) = await pump(tester, api);
      expect(
        find.text('Chưa tải lên được. Kiểm tra mạng rồi thử lại.'),
        findsOneWidget,
      );
      expect(find.text('Huỷ'), findsOneWidget);
      api.log.clear();
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(api.log, ['url 0/1', 'put 5-10', 'complete id-1 [2] 3600']);
      expect(closed(), isTrue);
      expect(status()!.recordingId, 'rec-1');
    });

    testWidgets('refused: the server message and only "Đóng"', (tester) async {
      final api = FakeImportApi()
        ..completeError = apiError(400, 'import_window', 'Buổi quá cũ.');
      final (status, closed) = await pump(tester, api);
      expect(find.text('Buổi quá cũ.'), findsOneWidget);
      expect(find.text('Thử lại'), findsNothing);
      await tester.tap(find.text('Đóng'));
      await tester.pumpAndSettle();
      expect(closed(), isTrue);
      expect(status(), isNull);
    });

    testWidgets('percent is shown; back does not close it', (tester) async {
      final (_, closed) = await pump(tester, _HangingApi());
      expect(find.text('Đang tải file ghi âm lên… 20%'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      expect(closed(), isFalse);
      await tester.tap(find.text('Huỷ'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(closed(), isTrue);
    });
  });

  group('whole flow', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('import_flow');
      final before = FilePickerPlatform.instance;
      addTearDown(() {
        FilePickerPlatform.instance = before;
        dir.deleteSync(recursive: true);
      });
    });

    String make(String name, List<int> bytes) {
      final path = '${dir.path.replaceAll(r'\', '/')}/$name';
      File(path).writeAsBytesSync(bytes);
      return path;
    }

    // File thật trên đĩa: cho I/O chạy rồi vẽ lại.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
    }

    Future<(_Picker, FakeImportApi, List<Object?>)> start(
      WidgetTester tester,
      List<String> paths, [
      FakeImportApi? fake,
      List<RecorderLessonDto> lessons = const [],
      ImportNotices notices = const NoImportNotices(),
    ]) async {
      phone(tester);
      // Máy ghi âm: chưa ghi gì; màn nhập chỉ hỏi "đang ghi không".
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.record/messages'),
        (_) async => null,
      );
      final picker = _Picker(paths);
      FilePickerPlatform.instance = picker;
      final api = fake ?? FakeImportApi();
      final opened = <Object?>[];
      final student = RecorderStudentDto.fromJson(const {
        'studentId': 'HS-1',
        'fullName': 'HS-1',
        'consentStatus': 'parent_confirmed',
        'consentVersion': consentTextVersion,
      });
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () =>
                      importRecordingForStudent(context, ref, student),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: AppRoutes.tutorReportReview,
            builder: (_, s) {
              opened.add(s.extra);
              return const Text('review');
            },
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appRecordingDatasourceProvider.overrideWithValue(api),
            recorderDatasourceProvider.overrideWithValue(_Lessons(lessons)),
            importNoticesProvider.overrideWithValue(notices),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('open'));
      await settle(tester);
      return (picker, api, opened);
    }

    testWidgets('two files: order, day, upload, report', (tester) async {
      final (picker, api, opened) = await start(tester, [
        make('REC10.m4a', m4a(40)),
        // Hộp "free" rỗng ở cuối: 132 byte, để phân biệt hai file.
        make('REC2.m4a', [...m4a(50), 0, 0, 0, 8, 102, 114, 101, 101]),
      ]);
      expect((picker.multiple, picker.data), (true, false));
      expect(find.text('1. REC2.m4a'), findsOneWidget);
      await tester.tap(find.text('Tiếp tục'));
      await settle(tester);
      expect(find.text('Buổi học ngày nào?'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(api.log.take(4), ['url 0/0', 'put 0-132', 'url 1/0', 'put 0-124']);
      expect(api.log.last, endsWith('[1, 1] 90'));
      expect(find.text('review'), findsOneWidget);
      expect((opened.last! as ReportReviewArgs).recordingId, 'rec-1');
    });

    testWidgets('one file: no order step', (tester) async {
      final (picker, api, _) = await start(tester, [make('a.m4a', m4a(90))]);
      expect(find.text('Xếp thứ tự các file'), findsNothing);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(api.log.last, endsWith('[1] 90'));
      expect(picker.cleared, 1);
    });

    testWidgets('the copies go after the dialog closes, not before', (
      tester,
    ) async {
      final (picker, api, _) = await start(
        tester,
        [make('a.m4a', m4a(90))],
        FakeImportApi()..completeError = networkError(),
      );
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(find.textContaining('Chưa rõ buổi học'), findsOneWidget);
      expect(picker.cleared, 0); // "Thử lại" còn đọc file
      expect(find.text('Huỷ'), findsNothing);
      await tester.tap(find.text('Đóng'));
      await settle(tester);
      expect(find.text(importMaybeSavedMessage), findsOneWidget);
      expect(picker.cleared, 1);
      expect(api.log.where((l) => l.startsWith('complete')), hasLength(1));
    });

    testWidgets('day and time from the file; 79 days back at most', (
      tester,
    ) async {
      final now = DateTime.now();
      final at = DateTime(now.year, now.month, now.day - 3, 19, 30);
      final (_, api, _) = await start(tester, [
        make('a.m4a', m4a(90, created: at.toUtc())),
      ]);
      final picker = tester.widget<DatePickerDialog>(
        find.byType(DatePickerDialog),
      );
      expect(
        picker.firstDate,
        DateUtils.dateOnly(now.subtract(const Duration(days: 79))),
      );
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(api.recordedAt, at);
    });

    testWidgets('a file older than the server takes: today is suggested', (
      tester,
    ) async {
      final now = DateTime.now();
      await start(tester, [
        make(
          'a.m4a',
          m4a(90, created: now.subtract(const Duration(days: 85)).toUtc()),
        ),
      ]);
      final picker = tester.widget<DatePickerDialog>(
        find.byType(DatePickerDialog),
      );
      expect(picker.initialDate, DateUtils.dateOnly(now));
      await tester.tap(find.text('Cancel'));
      await settle(tester);
    });

    RecorderLessonDto planned(String id, DateTime start) => RecorderLessonDto(
      lessonId: id,
      studentName: 'HS-1',
      status: 'scheduled',
      aiStatus: 'none',
      scheduledStart: start,
    );

    testWidgets('a suggested lesson: its start is sent, no date to enter', (
      tester,
    ) async {
      final now = DateTime.now();
      final past = DateTime(now.year, now.month, now.day - 2, 19);
      final (_, api, opened) = await start(
        tester,
        [make('a.m4a', m4a(90))],
        null,
        [planned('l-past', past)],
      );
      expect(find.text('File này của buổi nào?'), findsOneWidget);
      expect(find.textContaining('đã qua, chưa ghi âm'), findsOneWidget);
      expect(find.text('Chọn ngày khác'), findsOneWidget);
      await tester.tap(find.textContaining('đã qua, chưa ghi âm'));
      await settle(tester);
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(api.recordedAt, past);
      expect((opened.last! as ReportReviewArgs).recordingId, 'rec-1');
    });

    testWidgets('"Chọn ngày khác" opens the date entry', (tester) async {
      final now = DateTime.now();
      final (_, api, _) = await start(
        tester,
        [make('a.m4a', m4a(90))],
        null,
        [planned('l-past', DateTime(now.year, now.month, now.day - 2, 19))],
      );
      await tester.tap(find.text('Chọn ngày khác'));
      await settle(tester);
      expect(find.text('Buổi học ngày nào?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(api.log, isEmpty);
    });

    testWidgets(
      'Android: the tutor may leave; the notice goes with the dialog',
      (
        tester,
      ) async {
        final notices = FakeNotices();
        await start(
          tester,
          [make('a.m4a', m4a(90))],
          _UntilCancelled(),
          const [],
          notices,
        );
        await tester.tap(find.text('OK'));
        await settle(tester);
        expect(find.textContaining('Bạn có thể rời app'), findsOneWidget);
        expect(find.text('Giữ app mở tới khi xong.'), findsNothing);
        expect(
          notices.calls,
          contains(startsWith('show Đang tải file ghi âm…')),
        );
        await tester.tap(find.text('Huỷ'));
        await settle(tester);
        expect(notices.calls.last, 'hide');
      },
    );

    testWidgets('notifications refused: no promise of a progress notice', (
      tester,
    ) async {
      await start(
        tester,
        [make('a.m4a', m4a(90))],
        _UntilCancelled(),
        const [],
        FakeNotices(allowed: false),
      );
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(
        find.text('Bạn có thể rời app: việc tải vẫn chạy.'),
        findsOneWidget,
      );
      expect(find.textContaining('thanh thông báo'), findsNothing);
      await tester.tap(find.text('Huỷ'));
      await settle(tester);
    });

    testWidgets('an unreadable file is named; nothing is sent', (tester) async {
      final (picker, api, _) = await start(tester, [
        make('a.m4a', m4a(90)),
        make('b.mp3', [1, 2, 3]),
      ]);
      expect(
        find.text('Không đọc được file "b.mp3". Chọn file m4a hoặc mp4.'),
        findsOneWidget,
      );
      expect(api.log, isEmpty);
      expect(picker.cleared, 1);
    });
  });
}
