import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutora/core/network/api_client.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/services/recording_import.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/import_recording.dart';

import 'support/import_fakes.dart';

/// Nhập file ghi âm: thứ tự, giới hạn, cắt mẩu và vòng tải lên (API giả).
void main() {
  const mb = 1024 * 1024;

  group('natural order', () {
    test('REC2 before REC10, "REC" before "REC 2", case ignored', () {
      final names = ['REC10.m4a', 'rec2.m4a', 'REC 2.m4a', 'REC.m4a', 'a.m4a']
        ..sort(compareNaturally);
      expect(names, [
        'a.m4a',
        'REC.m4a',
        'rec2.m4a',
        'REC10.m4a',
        'REC 2.m4a',
      ]);
    });

    test('long numbers (dates) and equal names', () {
      expect(
        compareNaturally(
          '20261201190000123456789.m4a',
          '20261201190000123456790.m4a',
        ),
        lessThan(0),
      );
      expect(compareNaturally('a1.m4a', 'a1.m4a'), 0);
      expect(compareNaturally('a01.m4a', 'a1.m4a'), isNot(0));
    });
  });

  group('chunk plan', () {
    test('covers every byte once, in order, 16 MiB at most', () {
      final sizes = [50 * mb, 16 * mb, 16 * mb + 1, 3];
      final plan = planChunks(sizes);
      expect(
        [for (var f = 0; f < 4; f++) plan.where((c) => c.file == f).length],
        [4, 1, 2, 1],
      );
      for (final (f, size) in sizes.indexed) {
        var at = 0;
        for (final (i, c) in plan.where((c) => c.file == f).indexed) {
          expect((c.chunk, c.start), (i, at));
          expect(c.length, inInclusiveRange(1, importChunkBytes));
          at = c.end;
        }
        expect(at, size);
      }
    });

    test('the largest lesson stays inside 100 chunks a file', () {
      expect(planChunks([importMaxBytes]), hasLength(25));
    });
  });

  test('signed links and passwords are never logged', () {
    expect(isLoggable('/recording/app/student/1/import/upload-url'), isFalse);
    expect(isLoggable('/recording/app/1/upload-url'), isFalse);
    expect(isLoggable('/auth/login'), isFalse);
    expect(isLoggable('/recording/app/1/complete'), isTrue);
  });

  test('limits: 20 files, 400 MB, 1 minute in all', () {
    ImportFile f(int bytes, int seconds) => ImportFile(
      name: 'a.m4a',
      path: 'a.m4a',
      bytes: bytes,
      seconds: seconds,
    );
    expect(importProblem([f(400 * mb, 60)]), isNull);
    expect(importProblem([f(1, 30), f(1, 30)]), isNull);
    expect(importProblem([f(1, 59)]), contains('1 phút'));
    expect(importProblem([f(1, 24 * 3600)]), isNull);
    expect(importProblem([f(1, 24 * 3600), f(1, 1)]), contains('24 giờ'));
    expect(importProblem([f(400 * mb, 60), f(1, 1)]), contains('401 MB'));
    expect(
      importProblem([for (var i = 0; i < 21; i++) f(1, 60)]),
      contains('21 file'),
    );
  });

  test('import id: 32 lower-case hex, new each time', () {
    expect(newImportId(), matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(newImportId(), isNot(newImportId()));
  });

  test('a picked file: length read, broken or missing file is null', () async {
    final dir = Directory.systemTemp.createTempSync('import_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final good = File('${dir.path}/a.m4a')..writeAsBytesSync(m4a(90));
    final f = await readImportFile('a.m4a', good.path);
    expect((f!.seconds, f.bytes), (90, good.lengthSync()));
    expect(f.created, isNull);
    final at = DateTime.utc(2026, 12, 1, 12, 30);
    good.writeAsBytesSync(m4a(90, created: at));
    final dated = await readImportFile('a.m4a', good.path);
    expect(dated!.created!.toUtc(), at);
    good.writeAsBytesSync(m4a(90, created: DateTime.utc(1970)));
    expect((await readImportFile('a.m4a', good.path))!.created, isNull);
    final bad = File('${dir.path}/b.m4a')..writeAsStringSync('not an mp4 file');
    expect(await readImportFile('b.m4a', bad.path), isNull);
    expect(await readImportFile('c.m4a', '${dir.path}/c.m4a'), isNull);
    expect(await readImportFile('d.m4a', null), isNull);
  });

  group('upload', () {
    final at = DateTime(2026, 12, 1, 19);
    late FakeImportApi api;
    late List<Duration> waits;
    setUp(() {
      api = FakeImportApi();
      waits = [];
    });

    // File 0 có 3 mẩu (10, 10, 5), file 1 có 1 mẩu.
    ImportUpload upload({int files = 2}) => ImportUpload(
      api: api,
      studentId: 'HS-1',
      files: const [
        ImportFile(name: '1.m4a', path: '1.m4a', bytes: 25, seconds: 60),
        ImportFile(name: '2.m4a', path: '2.m4a', bytes: 8, seconds: 30),
      ].take(files).toList(),
      recordedAt: at,
      importId: 'id-1',
      chunkBytes: 10,
      wait: (d) async => waits.add(d),
    );

    test('chunks one after another, then complete', () async {
      final u = upload();
      final percents = <int>[];
      u.addListener(() => percents.add(u.percent));
      await u.run();
      expect(api.log, [
        'url 0/0',
        'put 0-10',
        'url 0/1',
        'put 10-20',
        'url 0/2',
        'put 20-25',
        'url 1/0',
        'put 0-8',
        'complete id-1 [3, 1] 90',
      ]);
      expect(u.phase, ImportPhase.done);
      expect(u.status!.recordingId, 'rec-1');
      expect(percents, [...percents]..sort());
      expect(u.percent, 100);
    });

    test('a chunk is tried 3 times, with a new URL each time', () async {
      api.failPuts = 2;
      final u = upload(files: 1);
      await u.run();
      expect(u.phase, ImportPhase.done);
      expect(api.log.where((l) => l == 'url 0/0'), hasLength(3));
      expect(api.urls.take(3).toSet(), hasLength(3));
      expect(waits, hasLength(2));
    });

    test('after 3 failures: retry goes on from that chunk', () async {
      api.failPutsFrom = (chunk: 1, times: 3);
      final u = upload();
      await u.run();
      expect(u.phase, ImportPhase.failed);
      expect(u.canRetry, isTrue);
      expect(u.error, 'Chưa tải lên được. Kiểm tra mạng rồi thử lại.');

      api.log.clear();
      await u.run();
      expect(u.phase, ImportPhase.done);
      expect(api.log.first, 'url 0/1');
      expect(api.log.last, 'complete id-1 [3, 1] 90');
    });

    test('complete lost on the network: only complete is sent again', () async {
      api.completeError = networkError();
      final u = upload();
      await u.run();
      expect((u.phase, u.canRetry), (ImportPhase.failed, true));
      expect(u.mayBeSaved, isTrue);
      expect(u.error, contains('Chưa rõ buổi học đã được lưu chưa'));
      api
        ..log.clear()
        ..completeError = null;
      await u.run();
      expect(api.log, ['complete id-1 [3, 1] 90']);
      expect(u.phase, ImportPhase.done);
      expect(u.mayBeSaved, isFalse);
    });

    test('complete refused: the server message, no retry', () async {
      api.completeError = apiError(400, 'import_too_old', 'Buổi quá cũ.');
      final u = upload();
      await u.run();
      expect((u.error, u.canRetry), ('Buổi quá cũ.', false));
      expect(u.mayBeSaved, isFalse);
      expect(api.log.where((l) => l.startsWith('complete')), hasLength(1));
    });

    test('a chunk not listed yet: complete is sent once more', () async {
      api.onComplete = (n) =>
          n == 1 ? apiError(400, 'import_incomplete', 'Thiếu.') : null;
      final u = upload(files: 1);
      await u.run();
      expect(u.phase, ImportPhase.done);
      expect(waits, [const Duration(seconds: 3)]);
      expect(api.log.where((l) => l.startsWith('url')), hasLength(3));
    });

    test('still incomplete: retry uploads all again, same import', () async {
      api.onComplete = (n) =>
          n <= 2 ? apiError(400, 'import_incomplete', 'Thiếu.') : null;
      final u = upload(files: 1);
      await u.run();
      expect((u.error, u.canRetry), ('Thiếu.', true));
      expect(u.mayBeSaved, isFalse);
      api.log.clear();
      await u.run();
      expect(u.phase, ImportPhase.done);
      expect(api.log.where((l) => l.startsWith('url')), hasLength(3));
      expect(api.log.last, 'complete id-1 [3] 60');
    });

    for (final (status, code, saved) in [
      (500, 'server_error', true),
      (504, null, true),
      (503, 'storage_unavailable', false),
      (401, 'token_invalid', false),
    ]) {
      test('complete answers $status $code: may be saved: $saved', () async {
        api.completeError = apiError(status, code, 'Lỗi.');
        final u = upload();
        await u.run();
        expect((u.phase, u.mayBeSaved), (ImportPhase.failed, saved));
      });
    }

    test('a lost answer stays unclear after a 401', () async {
      api.onComplete = (n) =>
          n == 1 ? networkError() : apiError(401, 'token_expired', 'Hết hạn.');
      final u = upload();
      await u.run();
      await u.run();
      expect(u.mayBeSaved, isTrue);
      expect((u.error, u.canRetry), (importMaybeSavedMessage, false));
    });

    test('old way, complete lost: may be saved, no retry', () async {
      api
        ..urlError = apiError(404, null, '')
        ..oldCompleteError = networkError();
      final u = upload(files: 1);
      await u.run();
      expect((u.canRetry, u.mayBeSaved), (false, true));
      expect(u.error, importMaybeSavedMessage);
    });

    test('upload-url refused: the server message at once', () async {
      api.urlError = apiError(400, 'consent_withdrawn', 'Phụ huynh đã rút.');
      final u = upload();
      await u.run();
      expect((u.error, u.canRetry), ('Phụ huynh đã rút.', false));
      expect(api.log, ['url 0/0']);
    });

    test("the storage's own words are never shown", () async {
      api
        ..failPuts = 3
        ..putError = apiError(403, 'x', 'signature expired');
      final u = upload();
      await u.run();
      expect(u.error, 'Chưa tải lên được. Kiểm tra mạng rồi thử lại.');
      expect(u.canRetry, isTrue);
    });

    test('a file gone from the phone: no retry', () async {
      api
        ..failPuts = 1
        ..putError = const FileSystemException('gone');
      final u = upload();
      await u.run();
      expect(u.error, contains('"1.m4a"'));
      expect(u.canRetry, isFalse);
    });

    for (final (name, error) in [
      ('.NET, 404 with no code', apiError(404, null, '')),
      ('FastAPI, 404 not_found', apiError(404, 'not_found', 'x')),
      ('405', apiError(405, 'method_not_allowed', 'x')),
    ]) {
      test('older server ($name): one file goes the old way', () async {
        api.urlError = error;
        final u = upload(files: 1);
        await u.run();
        expect(api.log, [
          'url 0/0',
          'start HS-1',
          'old url rec-old 2',
          'old put 1.m4a',
          'old complete rec-old 60 $at',
        ]);
        expect(u.status!.recordingId, 'rec-old');
      });
    }

    test('older server, several files: says so, opens nothing', () async {
      api.urlError = apiError(404, null, '');
      final u = upload();
      await u.run();
      expect(api.log, ['url 0/0']);
      expect(u.error, contains('chưa nhận được nhiều file'));
      expect(u.canRetry, isFalse);
    });

    test('a code of ours is not an older server', () async {
      api.urlError = apiError(404, 'student_not_found', 'Không thấy.');
      final u = upload(files: 1);
      await u.run();
      expect(api.log, ['url 0/0']);
      expect(u.error, 'Không thấy.');
    });

    test('a 404 after the first URL never starts the old way', () async {
      api.onUrl = (n) => n == 2 ? apiError(404, 'not_found', 'x') : null;
      final u = upload(files: 1);
      await u.run();
      expect(api.log, ['url 0/0', 'put 0-10', 'url 0/1']);
      expect(u.phase, ImportPhase.failed);
    });

    test('cancel stops before the next chunk and never completes', () async {
      final u = upload();
      api.onPut = u.cancel;
      await u.run();
      await u.run();
      expect(api.log, ['url 0/0', 'put 0-10']);
    });

    test('cancel during the last chunk: no complete', () async {
      final u = ImportUpload(
        api: api,
        studentId: 'HS-1',
        files: const [
          ImportFile(name: 'a', path: 'a', bytes: 5, seconds: 60),
        ],
        recordedAt: at,
      );
      api.onPut = u.cancel;
      await u.run();
      expect(api.log, ['url 0/0', 'put 0-5']);
    });

    test('two calls at once upload once', () async {
      final u = upload(files: 1);
      await Future.wait([u.run(), u.run()]);
      expect(api.log.where((l) => l.startsWith('complete')), hasLength(1));
    });
  });

  // Không mạng thật: một kho giả trên 127.0.0.1.
  group('datasource', () {
    late HttpServer server;
    late List<({String method, HttpHeaders headers, List<int> body})> puts;
    setUp(() async {
      puts = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((r) async {
          final body = [await for (final b in r) ...b];
          puts.add((method: r.method, headers: r.headers, body: body));
          await r.response.close();
        });
    });
    tearDown(() => server.close(force: true));

    test('uploadChunk sends exactly the bytes asked for', () async {
      final dir = Directory.systemTemp.createTempSync('import_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/a.m4a')
        ..writeAsBytesSync([for (var i = 0; i < 100; i++) i]);
      var sent = 0;
      await AppRecordingDatasource(Dio()).uploadChunk(
        'http://127.0.0.1:${server.port}/x',
        file,
        start: 10,
        end: 35,
        onSent: (n) => sent = n,
      );
      final put = puts.single;
      expect(put.method, 'PUT');
      expect(put.body, [for (var i = 10; i < 35; i++) i]);
      expect(put.headers.contentLength, 25);
      expect(put.headers.value('content-type'), 'audio/mp4');
      expect(put.headers.value('authorization'), isNull);
      expect(sent, 25);
    });

    test('upload-url and complete: route and body of the protocol', () async {
      final seen = <(String, Object?)>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              seen.add(('${o.method} ${o.path}', o.data));
              h.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: o,
                  statusCode: 200,
                  data: {
                    'content': {
                      'url': 'https://storage.test/1',
                      'recordingId': 'rec-1',
                      'status': 'processing',
                    },
                  },
                ),
              );
            },
          ),
        );
      final api = AppRecordingDatasource(dio);
      final url = await api.importUploadUrl(
        'HS-1',
        importId: 'ab12',
        file: 1,
        chunk: 2,
      );
      expect(url, 'https://storage.test/1');
      final s = await api.importComplete(
        'HS-1',
        importId: 'ab12',
        chunks: [3, 1],
        durationSec: 5400,
        recordedAt: DateTime.utc(2026, 12, 1, 12),
      );
      expect(s.recordingId, 'rec-1');
      const base = 'POST /recording/app/student/HS-1/import';
      expect(seen[0].$1, '$base/upload-url');
      expect(seen[0].$2, {'importId': 'ab12', 'file': 1, 'chunk': 2});
      expect(seen[1].$1, '$base/complete');
      expect(seen[1].$2, {
        'importId': 'ab12',
        'files': [3, 1],
        'durationSec': 5400,
        'recordedAt': '2026-12-01T12:00:00.000Z',
      });
    });
  });

  group('start of an imported lesson', () {
    final friday = DateTime(2026, 11, 27);
    const schedule = [
      RecorderScheduleSlot(dayOfWeek: 2, start: '08:00', end: '10:00'),
      RecorderScheduleSlot(dayOfWeek: 5, start: '19:00', end: '21:00'),
    ];
    DateTime start(int h, int m, [List<RecorderScheduleSlot> s = schedule]) =>
        importStart(friday, DateTime(2026, 11, 28, h, m), s);

    test('a file exported at 02:32 takes the time of the schedule', () {
      expect(start(2, 32), DateTime(2026, 11, 27, 19));
    });

    test('a file made during or near the lesson keeps its own time', () {
      expect(start(19, 4), DateTime(2026, 11, 27, 19, 4));
      expect(start(17, 30), DateTime(2026, 11, 27, 17, 30));
      expect(start(22, 10), DateTime(2026, 11, 27, 22, 10));
    });

    test('no lesson planned that weekday: the time of the file', () {
      expect(start(2, 32, const []), DateTime(2026, 11, 27, 2, 32));
      expect(
        start(2, 32, [schedule.first]),
        DateTime(2026, 11, 27, 2, 32),
      );
    });
  });
  group('which lesson an imported file is for (2026-12-18)', () {
    // Thứ Năm 17/12, 10:00. The pupil has lessons Tuesday and Friday 19:00.
    final now = DateTime(2026, 12, 17, 10);
    RecorderLessonDto lesson(
      String id,
      DateTime start, {
      String status = 'scheduled',
      String? attendance,
      String? absenceReason,
    }) => RecorderLessonDto(
      lessonId: id,
      studentName: 'HS-1',
      status: status,
      aiStatus: 'none',
      scheduledStart: start,
      attendance: attendance,
      absenceReason: absenceReason,
    );
    List<String> ids(List<RecorderLessonDto> l) => [
      for (final x in l) x.lessonId,
    ];

    test('the nearest past lesson without a recording comes first', () {
      final list = [
        lesson('fri-18', DateTime(2026, 12, 18, 19)),
        lesson('tue-15', DateTime(2026, 12, 15, 19), status: 'sent'),
        lesson('fri-11', DateTime(2026, 12, 11, 19), status: 'processing'),
        lesson('tue-8', DateTime(2026, 12, 8, 19)),
        lesson('fri-4', DateTime(2026, 12, 4, 19)),
      ];
      // Two past lessons wait: both are shown before any upcoming one.
      expect(ids(importLessonSuggestions(list, now)), ['tue-8', 'fri-4']);
      expect(ids(importLessonSuggestions(list, now, max: 1)), ['tue-8']);
    });

    test('one past lesson, then the upcoming one the server can take', () {
      final today = DateTime(2026, 12, 17, 19);
      final list = [
        lesson('fri-18', DateTime(2026, 12, 18, 19)),
        lesson('thu-17', today),
        lesson('tue-15', DateTime(2026, 12, 15, 19), status: 'sent'),
        lesson('tue-8', DateTime(2026, 12, 8, 19)),
      ];
      expect(ids(importLessonSuggestions(list, now)), ['tue-8', 'thu-17']);
      expect(
        importLessonLabel(list[3], now),
        'Thứ Ba 8/12 · 19:00 · đã qua, chưa ghi âm',
      );
      expect(
        importLessonLabel(list[1], now),
        'Thứ Năm 17/12 · 19:00 · sắp tới',
      );
      // The upcoming one is sent with the time of the import: the server
      // refuses a time more than an hour ahead.
      expect(importRecordedAt(list[1], now), now);
      expect(importRecordedAt(list[3], now), DateTime(2026, 12, 8, 19));
    });

    test('an upcoming lesson on another day is not offered', () {
      // The server picks the lesson by the day of the time sent, and takes no
      // time more than an hour ahead, so Friday cannot get the file today.
      final list = [lesson('fri-18', DateTime(2026, 12, 18, 19))];
      expect(importLessonSuggestions(list, now), isEmpty);
    });

    test('later today is not offered when the server would pick another', () {
      // 08:00 today has no recording and is nearer to 10:00 than 19:00 is.
      final list = [
        lesson('thu-8h', DateTime(2026, 12, 17, 8)),
        lesson('thu-19h', DateTime(2026, 12, 17, 19)),
      ];
      expect(ids(importLessonSuggestions(list, now)), ['thu-8h']);
    });

    test('cancelled or absent lessons and old ones are not offered', () {
      final list = [
        lesson(
          'tue-15',
          DateTime(2026, 12, 15, 19),
          attendance: 'absent',
          absenceReason: 'pupil_absent',
        ),
        lesson(
          'fri-11',
          DateTime(2026, 12, 11, 19),
          attendance: 'absent',
          absenceReason: 'forgot',
        ),
        lesson('moved', DateTime(2026, 12, 9, 19), status: 'discarded'),
        lesson('old', DateTime(2026, 9, 1, 19)),
      ];
      // "Forgot to record" is exactly the lesson a file is imported for.
      expect(ids(importLessonSuggestions(list, now)), ['fri-11']);
    });
  });
}
