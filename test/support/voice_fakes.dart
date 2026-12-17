import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/datasources/voice_sample_datasource.dart';
import 'package:tutora/features/tutor/data/services/lesson_recorder.dart';
import 'package:tutora/features/tutor/data/services/voice_clip_recorder.dart';

const VoiceSampleStatus voiceNone = VoiceSampleStatus(
  ready: false,
  consentVersion: 'voice-v1',
);

final VoiceSampleStatus voiceReady = VoiceSampleStatus(
  ready: true,
  consentVersion: 'voice-v1',
  recordedAt: DateTime(2026, 12, 5, 9),
  seconds: 45,
);

/// API giả: ghi lại thứ tự gọi, lỗi theo yêu cầu.
class FakeVoiceApi extends VoiceSampleDatasource {
  FakeVoiceApi([this.current = voiceNone])
    : super(Dio(), AppRecordingDatasource(Dio()));

  final log = <String>[];
  VoiceSampleStatus? current;
  Exception? statusError;
  Exception? putError;
  Exception? completeError;
  Exception? deleteError;

  /// Chờ trước khi PUT xong.
  Completer<void>? holdPut;
  CancelToken? cancelToken;
  int _urls = 0;

  @override
  Future<VoiceSampleStatus?> status() async {
    log.add('status');
    final err = statusError;
    if (err != null) throw err;
    return current;
  }

  @override
  Future<({String uploadId, String url})> uploadUrl() async {
    log.add('url');
    _urls++;
    return (uploadId: 'up-$_urls', url: 'https://storage.test/$_urls');
  }

  @override
  Future<void> upload(String url, File file, {CancelToken? cancelToken}) async {
    log.add('put $url ${file.path}');
    this.cancelToken = cancelToken;
    await holdPut?.future;
    final err = putError;
    if (err != null) throw err;
  }

  @override
  Future<VoiceSampleStatus?> complete({
    required String uploadId,
    required int durationSec,
    required String consentVersion,
  }) async {
    log.add('complete $uploadId $durationSec $consentVersion');
    final err = completeError;
    if (err != null) throw err;
    return current = voiceReady;
  }

  @override
  Future<void> delete() async {
    log.add('delete');
    final err = deleteError;
    if (err != null) throw err;
    current = voiceNone;
  }
}

/// Máy ghi giả: không micro, không file thật.
class FakeVoiceRecorder implements VoiceClipRecorder {
  bool permission = true;
  RecorderException? startError;
  Completer<void>? holdStart;

  /// Độ dài đọc từ file; null = không đọc được, dùng đồng hồ.
  int? seconds;
  bool recording = false;
  int starts = 0;

  /// File đang nằm trên máy.
  final files = <String>{};
  StreamController<double> _levels = StreamController<double>.broadcast();

  void say(double db, {int times = 1}) {
    for (var i = 0; i < times; i++) {
      _levels.add(db);
    }
  }

  @override
  Future<bool> hasMicPermission() async => permission;

  @override
  Future<void> start() async {
    starts++;
    await holdStart?.future;
    final err = startError;
    if (err != null) throw err;
    _levels = StreamController<double>.broadcast();
    recording = true;
    files.add('take-$starts');
  }

  @override
  Stream<double> levels() => _levels.stream;

  @override
  Future<VoiceTake?> stop() async {
    recording = false;
    return VoiceTake('take-$starts', seconds);
  }

  @override
  Future<void> cancel() async {
    if (!recording) return;
    recording = false;
    files.remove('take-$starts');
  }

  @override
  Future<void> delete(String path) async => files.remove(path);
}

class FakeVoicePlayer implements VoiceClipPlayer {
  final _playing = StreamController<bool>.broadcast();
  final played = <String>[];
  bool on = false;

  void _set({required bool value}) {
    on = value;
    _playing.add(value);
  }

  @override
  Stream<bool> get playing => _playing.stream;

  @override
  Future<void> play(String path) async {
    played.add(path);
    _set(value: true);
  }

  @override
  Future<void> stop() async => _set(value: false);

  @override
  Future<void> dispose() async {}
}
