import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:tutora/core/utils/screen_awake.dart';
import 'package:tutora/features/tutor/data/services/lesson_recorder.dart';

/// Mẫu giọng của gia sư: luật của một bản đọc, máy ghi và máy phát.

/// Đọc đủ 30 giây mới dừng được; tới 60 giây thì tự dừng.
const int voiceMinSeconds = 30;
const int voiceMaxSeconds = 60;

/// File có thể ngắn hơn đồng hồ một chút vì máy ghi bật chậm.
const int _voiceSlackSeconds = 2;

/// Từ mức này trở lên là nghe thấy tiếng nói (dBFS), bằng ngưỡng "Rõ" của màn
/// ghi âm buổi học.
const double voiceHeardDb = -41;

/// Phần bản đọc phải nghe thấy tiếng nói. Để thấp vì người đọc có ngắt câu, và
/// iOS báo mức trung bình còn Android báo mức đỉnh.
const double voiceHeardShare = 0.3;

/// Thẻ nhắc đã ẩn thì 14 ngày sau mới hiện lại.
const Duration voiceCardSnooze = Duration(days: 14);

enum VoiceTakeVerdict { good, tooShort, tooQuiet }

/// Bản đọc có dùng được không. [levels] là các mức âm (dBFS) đo trong lúc ghi;
/// không đo được mức nào thì không chê nhỏ.
VoiceTakeVerdict judgeVoiceTake({
  required int seconds,
  required List<double> levels,
}) {
  if (seconds < voiceMinSeconds - _voiceSlackSeconds) {
    return VoiceTakeVerdict.tooShort;
  }
  return isVoiceHeard(levels)
      ? VoiceTakeVerdict.good
      : VoiceTakeVerdict.tooQuiet;
}

bool isVoiceHeard(List<double> levels) =>
    levels.isEmpty ||
    levels.where((l) => l >= voiceHeardDb).length / levels.length >=
        voiceHeardShare;

/// dBFS → 0..1 để vẽ; dưới -50 dB coi như im lặng.
double voiceLevel(double dbfs) =>
    dbfs.isNaN ? 0 : ((dbfs + 50) / 50).clamp(0.0, 1.0);

/// Gia sư đã ẩn thẻ nhắc lúc [dismissedAt]: tới [now] còn ẩn không.
bool isVoiceCardSnoozed(DateTime? dismissedAt, DateTime now) =>
    dismissedAt != null && now.difference(dismissedAt).abs() < voiceCardSnooze;

/// Một bản đọc đã ghi xong. [seconds] là độ dài đọc từ file, null khi không đọc
/// được.
@immutable
class VoiceTake {
  const VoiceTake(this.path, this.seconds);

  final String path;
  final int? seconds;
}

/// Máy ghi một đoạn ngắn trong lúc màn hình đang mở: không cắt đoạn, không cần
/// foreground service.
abstract class VoiceClipRecorder {
  /// Không hiện hộp thoại xin quyền của hệ thống.
  Future<bool> hasMicPermission();

  /// Ném [RecorderException] khi không ghi được.
  Future<void> start();

  /// Mức âm (dBFS) trong lúc ghi.
  Stream<double> levels();

  /// Dừng và trả về bản đọc; null khi máy không ghi được gì.
  Future<VoiceTake?> stop();

  /// Dừng và xoá bản đang ghi.
  Future<void> cancel();

  Future<void> delete(String path);
}

class MicVoiceClipRecorder implements VoiceClipRecorder {
  MicVoiceClipRecorder({
    required Future<int?> Function(String path) readSeconds,
  }) : _readSeconds = readSeconds;

  final Future<int?> Function(String path) _readSeconds;

  /// Mỗi bản đọc một máy ghi, trả ngay khi dừng, để micro rảnh cho buổi học.
  AudioRecorder? _engine;
  String? _path;

  @override
  Future<bool> hasMicPermission() async {
    final engine = AudioRecorder();
    try {
      return await engine.hasPermission(request: false);
    } finally {
      await engine.dispose();
    }
  }

  @override
  Future<void> start() async {
    final engine = _engine = AudioRecorder();
    try {
      if (!await engine.hasPermission()) {
        throw const RecorderException(RecorderFailure.permissionDenied);
      }
      final dir = await _clipDir();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final path = _path =
          '${dir.path}/take-${DateTime.now().microsecondsSinceEpoch}.m4a';
      await engine.start(LessonRecorder.config, path: path);
      if (!identical(_engine, engine)) {
        // Gia sư đã rời màn trong lúc micro đang bật.
        await engine.cancel();
        throw StateError('cancelled');
      }
      await setScreenAwake(on: true);
    } on RecorderException {
      await _release(engine);
      rethrow;
    } on Object catch (e) {
      final path = identical(_engine, engine) ? _path : null;
      await _release(engine);
      if (path != null) await delete(path);
      throw RecorderException(RecorderFailure.engineFailed, '$e');
    }
  }

  @override
  Stream<double> levels() =>
      _engine
          ?.onAmplitudeChanged(const Duration(milliseconds: 200))
          .map((a) => a.current) ??
      const Stream.empty();

  @override
  Future<VoiceTake?> stop() async {
    final engine = _engine;
    if (engine == null) return null;
    String? path;
    try {
      path = await engine.stop() ?? _path;
    } finally {
      await _release(engine);
    }
    if (path == null || !File(path).existsSync()) return null;
    int? seconds;
    try {
      seconds = await _readSeconds(path);
    } on Object catch (e) {
      debugPrint('[voice] clip length not read: ${e.runtimeType}');
    }
    return VoiceTake(path, seconds);
  }

  @override
  Future<void> cancel() async {
    final engine = _engine;
    if (engine == null) return;
    final path = _path;
    _engine = null;
    _path = null;
    try {
      await engine.cancel();
    } on Object catch (e) {
      debugPrint('[voice] cancel failed: ${e.runtimeType}');
    }
    await _release(engine);
    if (path != null) await delete(path);
  }

  @override
  Future<void> delete(String path) async {
    try {
      final file = File(path);
      if (file.existsSync()) await file.delete();
    } on Object catch (e) {
      // Lần mở app sau xoá tiếp (clearVoiceClips).
      debugPrint('[voice] clip not deleted: ${e.runtimeType}');
    }
  }

  Future<void> _release(AudioRecorder engine) async {
    if (identical(_engine, engine)) {
      _engine = null;
      _path = null;
    }
    if (_engine == null) await setScreenAwake(on: false);
    try {
      await engine.dispose();
    } on Object catch (e) {
      debugPrint('[voice] recorder not released: ${e.runtimeType}');
    }
  }
}

/// Thư mục cache: không nằm trong bản sao lưu, và bộ chọn file không dọn nhầm
/// (trên iOS nó xoá cả thư mục tạm).
Future<Directory> _clipDir() async {
  final base = await getApplicationCacheDirectory();
  return Directory('${base.path}/voice_sample');
}

/// Xoá bản đọc còn sót trong máy. Chạy khi mở app.
Future<void> clearVoiceClips() async {
  try {
    final dir = await _clipDir();
    if (dir.existsSync()) await dir.delete(recursive: true);
  } on Object catch (e) {
    debugPrint('[voice] leftover clips not cleared: ${e.runtimeType}');
  }
}

/// Máy phát để gia sư nghe lại bản vừa đọc.
abstract class VoiceClipPlayer {
  /// true trong lúc đang phát, false khi dừng hoặc hết.
  Stream<bool> get playing;

  /// Phát từ đầu.
  Future<void> play(String path);
  Future<void> stop();
  Future<void> dispose();
}

class JustAudioVoiceClipPlayer implements VoiceClipPlayer {
  AudioPlayer? _opened;
  AudioPlayer get _player => _opened ??= AudioPlayer();

  @override
  Stream<bool> get playing => _player.playerStateStream.map(
    (s) => s.playing && s.processingState != ProcessingState.completed,
  );

  @override
  Future<void> play(String path) async {
    await _player.setFilePath(path);
    // play() chỉ xong khi phát hết, nên không chờ ở đây.
    unawaited(_player.play());
  }

  @override
  Future<void> stop() async => _opened?.stop();

  @override
  Future<void> dispose() async => _opened?.dispose();
}
