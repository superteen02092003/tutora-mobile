import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/services/lesson_recorder.dart';
import 'package:tutora/features/tutor/data/services/recording_import.dart';

/// Việc tải file nhập chạy tiếp khi gia sư rời app (quyết định 2026-12-18),
/// như ghi âm: việc tải vẫn nằm ở tiến trình chính ([ImportUpload]), một
/// foreground service giữ cho Android không dừng app giữa chừng, và thông báo
/// của nó cho biết tiến độ. Các mẩu là byte nguyên của file: không nén, không
/// mã hoá lại.

/// Những gì việc nhập cần từ hệ điều hành; test thay bằng bản giả.
abstract class ImportNotices {
  /// Việc tải chạy tiếp được khi app xuống nền.
  bool get keepsRunning;

  /// Hỏi quyền thông báo khi chưa có; true khi tiến độ hiện được ở thanh thông
  /// báo. Bị từ chối thì việc tải vẫn chạy, chỉ không hiện tiến độ.
  Future<bool> askToShow();

  /// Bật, hoặc đổi chữ, thông báo đang tải; giữ app sống.
  Future<void> show(String text);

  /// Tắt thông báo đang tải.
  Future<void> hide();

  /// Một thông báo thường, khi xong hoặc lỗi lúc gia sư không ở trong app.
  Future<void> notice(String title, String text);
}

/// Máy không có foreground service (iOS, máy tính): việc tải chỉ chạy khi app
/// đang mở.
class NoImportNotices implements ImportNotices {
  const NoImportNotices();

  @override
  bool get keepsRunning => false;

  @override
  Future<bool> askToShow() async => false;

  @override
  Future<void> show(String text) async {}

  @override
  Future<void> hide() async {}

  @override
  Future<void> notice(String title, String text) async {}
}

/// Android: foreground service loại `dataSync` (khai trong AndroidManifest),
/// kênh thông báo riêng, không chuông.
class AndroidImportNotices implements ImportNotices {
  const AndroidImportNotices();

  static const _serviceId = 1002;
  static const _noticeId = 1003;

  /// Biểu tượng TopTutor trắng, như thông báo đang ghi.
  static const _icon = NotificationIcon(
    metaDataName: 'com.google.firebase.messaging.default_notification_icon',
  );

  @override
  bool get keepsRunning => true;

  @override
  Future<bool> askToShow() async {
    try {
      var p = await FlutterForegroundTask.checkNotificationPermission();
      if (p == NotificationPermission.denied) {
        p = await FlutterForegroundTask.requestNotificationPermission();
      }
      return p == NotificationPermission.granted;
    } on Object catch (e) {
      debugPrint('[import] notification permission: ${e.runtimeType}');
      return false;
    }
  }

  @override
  Future<void> show(String text) async {
    // Đang ghi âm thì service của ghi âm đã giữ app sống: không đụng vào nó.
    if (LessonRecorder.ownsService) return;
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.updateService(notificationText: text);
      return;
    }
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'toptutor_import_upload',
        channelName: 'Tải file ghi âm',
        channelDescription:
            'Hiện trong lúc TopTutor tải file ghi âm bạn nhập vào app.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        // Giữ Wi-Fi khi tắt màn hình. Vuốt app khỏi danh sách thì việc tải
        // dừng theo app: service dừng theo, không để thông báo "đang tải" sai.
        allowWifiLock: true,
        allowAutoRestart: false,
        stopWithTask: true,
      ),
    );
    await FlutterForegroundTask.startService(
      serviceId: _serviceId,
      // Chỉ dataSync: loại microphone cần quyền micro, gia sư nhập file có thể
      // chưa cho quyền đó.
      serviceTypes: const [ForegroundServiceTypes.dataSync],
      notificationTitle: 'TopTutor đang tải file ghi âm',
      notificationText: text,
      notificationIcon: _icon,
    );
  }

  @override
  Future<void> hide() async {
    if (LessonRecorder.ownsService) return;
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }

  @override
  Future<void> notice(String title, String text) =>
      FlutterLocalNotificationsPlugin().show(
        _noticeId,
        title,
        text,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'toptutor_import_result',
            'Kết quả tải file ghi âm',
            channelDescription:
                'Báo khi file ghi âm bạn nhập đã tải xong hoặc chưa tải được.',
            icon: 'ic_stat_name',
          ),
        ),
      );
}

final importNoticesProvider = Provider<ImportNotices>(
  (ref) => Platform.isAndroid
      ? const AndroidImportNotices()
      : const NoImportNotices(),
);

/// Chữ của thông báo đang tải: "Đang tải file ghi âm… 40%".
String importNoticeText(ImportUpload u) => u.phase == ImportPhase.finishing
    ? 'Đang lưu buổi học…' // "Saving the lesson…"
    // Đường cũ gửi cả file một lần, không biết phần trăm.
    : u.canCancel
    ? 'Đang tải file ghi âm… ${u.percent}%' // "Uploading the recording… 40%"
    : 'Đang tải file ghi âm…';

/// Gắn một [ImportUpload] với thông báo của máy, từ [start] tới [dispose]:
/// thông báo đi theo tiến độ; lỗi mạng lúc gia sư không ở trong app thì tự tải
/// tiếp vài lần (từ mẩu bị lỗi, như "Thử lại"); xong hoặc lỗi hẳn lúc gia sư
/// không ở trong app thì để lại một thông báo.
class ImportKeepAlive {
  ImportKeepAlive(
    this.upload,
    this.notices, {
    bool Function()? inForeground,
    this.resumeAfter = const [
      Duration(seconds: 15),
      Duration(seconds: 30),
      Duration(minutes: 1),
    ],
    Future<void> Function(Duration)? wait,
  }) : _inForeground = inForeground ?? _appInForeground,
       _wait = wait ?? Future<void>.delayed;

  final ImportUpload upload;
  final ImportNotices notices;

  /// Chờ bao lâu trước mỗi lần tự tải tiếp sau lỗi mạng.
  final List<Duration> resumeAfter;

  final bool Function() _inForeground;
  final Future<void> Function(Duration) _wait;

  bool _started = false;
  bool _closed = false;
  String? _shown;
  int _resumes = 0;
  int _failedAt = -1;

  /// Tăng mỗi khi việc tải chạy lại: lần tự tải tiếp đang chờ thì bỏ.
  int _generation = 0;

  /// Lần tự tải tiếp đang chạy.
  Future<void>? _resumed;

  /// Gọi tuần tự: các lệnh tới service không chen nhau.
  Future<void> _calls = Future<void>.value();

  static bool _appInForeground() {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null ||
        s == AppLifecycleState.resumed ||
        s == AppLifecycleState.inactive;
  }

  void start() {
    if (_started) return;
    _started = true;
    upload.addListener(_changed);
    _changed();
  }

  /// Ngừng theo dõi và tắt thông báo đang tải. Gọi sau khi đã dừng việc tải
  /// ([ImportUpload.cancel]): lần tự tải tiếp đang chạy dừng theo.
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _generation++;
    upload.removeListener(_changed);
    await _resumed;
    _call(notices.hide);
    await _calls;
  }

  void _changed() {
    if (_closed) return;
    final u = upload;
    switch (u.phase) {
      case ImportPhase.uploading:
      case ImportPhase.finishing:
        _generation++;
        // Tải tiếp được qua chỗ lỗi lần trước: lại có đủ số lần tự tải tiếp.
        if (u.percent > _failedAt) _resumes = 0;
        _show(importNoticeText(u));
      case ImportPhase.failed:
        _failedAt = u.percent;
        if (u.canRetry && !_inForeground() && _resumes < resumeAfter.length) {
          _resumeLater(resumeAfter[_resumes++]);
        } else {
          _shown = null;
          _call(notices.hide);
          if (!_inForeground()) {
            _call(
              () => notices.notice(
                'Chưa tải xong file ghi âm', // "The recording is not up yet"
                // The upload's own sentence, e.g. "Check the network and try
                // again."; the app shows "Thử lại" when opened.
                u.error ?? 'Mở app để thử lại.',
              ),
            );
          }
        }
      case ImportPhase.done:
        _shown = null;
        _call(notices.hide);
        if (!_inForeground()) {
          _call(
            () => notices.notice(
              'Đã tải xong file ghi âm', // "The recording is up"
              '$aiWaitText Xong sẽ có thông báo.',
            ),
          );
        }
    }
  }

  void _resumeLater(Duration after) {
    // "The network is not steady. Going on in N seconds…"
    _show('Mạng chưa ổn. Tự tải tiếp sau ${after.inSeconds} giây…');
    final generation = ++_generation;
    unawaited(
      _wait(after).then((_) {
        if (_closed || generation != _generation) return;
        if (upload.phase != ImportPhase.failed) return;
        _resumed = upload.run();
      }),
    );
  }

  void _show(String text) {
    if (text == _shown) return;
    _shown = text;
    _call(() => notices.show(text));
  }

  void _call(Future<void> Function() f) {
    _calls = _calls.then((_) async {
      try {
        await f();
      } on Object catch (e) {
        // Không có thông báo thì việc tải vẫn chạy khi app đang mở.
        debugPrint('[import] notification: ${e.runtimeType}');
      }
    });
  }
}
