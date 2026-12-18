import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/services/import_keep_alive.dart';
import 'package:tutora/features/tutor/data/services/recording_import.dart';

import 'support/import_fakes.dart';

const _failed = 'Chưa tải lên được. Kiểm tra mạng rồi thử lại.';

/// Thông báo giả: ghi lại các lệnh theo thứ tự.
class FakeNotices implements ImportNotices {
  FakeNotices({this.allowed = true});

  /// Gia sư cho quyền thông báo.
  final bool allowed;
  final calls = <String>[];

  @override
  bool get keepsRunning => true;

  @override
  Future<bool> askToShow() async => allowed;

  @override
  Future<void> show(String text) async => calls.add('show $text');

  @override
  Future<void> hide() async => calls.add('hide');

  @override
  Future<void> notice(String title, String text) async =>
      calls.add('notice $title | $text');
}

/// Việc tải chạy tiếp khi gia sư rời app (2026-12-18): thông báo tiến độ, tự
/// tải tiếp sau lỗi mạng, báo khi xong hoặc lỗi hẳn.
void main() {
  ImportUpload upload(FakeImportApi api) => ImportUpload(
    api: api,
    studentId: 'HS-1',
    files: const [
      ImportFile(name: 'a.m4a', path: 'a.m4a', bytes: 10, seconds: 3600),
    ],
    recordedAt: DateTime(2026, 12),
    importId: 'id-1',
    chunkBytes: 5,
    wait: (_) async {},
  );

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 50 && !done(); i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test(
    'the notification follows the upload; nothing left in the app',
    () async {
      final notices = FakeNotices();
      final u = upload(FakeImportApi());
      final keep = ImportKeepAlive(u, notices, inForeground: () => true)
        ..start();
      await u.run();
      await keep.dispose();
      expect(notices.calls.first, 'show Đang tải file ghi âm… 0%');
      expect(notices.calls, contains('show Đang tải file ghi âm… 50%'));
      expect(notices.calls, contains('show Đang lưu buổi học…'));
      expect(notices.calls.last, 'hide');
      // Each text once: the platform is not called for every byte sent.
      expect(notices.calls.toSet(), hasLength(notices.calls.length - 1));
      // The tutor is in the app: the screen shows the result, no notice.
      expect(notices.calls.where((c) => c.startsWith('notice')), isEmpty);
    },
  );

  test('done while the tutor is away: one notice with the wait', () async {
    final notices = FakeNotices();
    final u = upload(FakeImportApi());
    final keep = ImportKeepAlive(u, notices, inForeground: () => false)
      ..start();
    await u.run();
    await keep.dispose();
    expect(
      notices.calls,
      containsAllInOrder([
        'hide',
        'notice Đã tải xong file ghi âm | $aiWaitText Xong sẽ có thông báo.',
      ]),
    );
  });

  test('network lost while away: goes on by itself from the chunk', () async {
    final notices = FakeNotices();
    final api = FakeImportApi()..failPutsFrom = (chunk: 1, times: 3);
    final u = upload(api);
    final waited = <Duration>[];
    final keep = ImportKeepAlive(
      u,
      notices,
      inForeground: () => false,
      wait: (d) async => waited.add(d),
    )..start();
    await u.run();
    await until(() => u.phase == ImportPhase.done);
    await keep.dispose();
    expect(u.phase, ImportPhase.done);
    expect(waited, [const Duration(seconds: 15)]);
    expect(
      notices.calls,
      contains('show Mạng chưa ổn. Tự tải tiếp sau 15 giây…'),
    );
    // Chunk 0 is not sent again.
    expect(api.log.where((l) => l == 'put 0-5'), hasLength(1));
    expect(api.log.last, 'complete id-1 [2] 3600');
    expect(notices.calls, contains(startsWith('notice Đã tải xong')));
  });

  test('still failing after three tries: stops and says why', () async {
    final notices = FakeNotices();
    final api = FakeImportApi()..failPuts = 1000;
    final u = upload(api);
    final waited = <Duration>[];
    final keep = ImportKeepAlive(
      u,
      notices,
      inForeground: () => false,
      wait: (d) async => waited.add(d),
    )..start();
    await u.run();
    await until(() => waited.length == 3 && u.phase == ImportPhase.failed);
    await until(() => notices.calls.last.startsWith('notice'));
    await keep.dispose();
    expect(waited, const [
      Duration(seconds: 15),
      Duration(seconds: 30),
      Duration(minutes: 1),
    ]);
    expect(
      notices.calls,
      containsAllInOrder([
        'hide',
        'notice Chưa tải xong file ghi âm | $_failed',
      ]),
    );
    expect(api.log.where((l) => l.startsWith('complete')), isEmpty);
  });

  test('failure in the app: the dialog asks, no retry by itself', () async {
    final notices = FakeNotices();
    final api = FakeImportApi()..failPuts = 1000;
    final u = upload(api);
    final waited = <Duration>[];
    final keep = ImportKeepAlive(
      u,
      notices,
      inForeground: () => true,
      wait: (d) async => waited.add(d),
    )..start();
    await u.run();
    await keep.dispose();
    expect(waited, isEmpty);
    expect(notices.calls.last, 'hide');
    expect(notices.calls.where((c) => c.startsWith('notice')), isEmpty);
  });

  test('closed while waiting to go on: nothing more is sent', () async {
    final notices = FakeNotices();
    final api = FakeImportApi()..failPutsFrom = (chunk: 1, times: 3);
    final u = upload(api);
    final gate = Completer<void>();
    final keep = ImportKeepAlive(
      u,
      notices,
      inForeground: () => false,
      wait: (_) => gate.future,
    )..start();
    await u.run();
    final sent = api.log.length;
    u.cancel();
    await keep.dispose();
    gate.complete();
    await until(() => false);
    expect(api.log, hasLength(sent));
    expect(notices.calls.last, 'hide');
  });
}
