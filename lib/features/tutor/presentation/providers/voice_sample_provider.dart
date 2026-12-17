import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/core/storage/secure_storage.dart';
import 'package:tutora/features/tutor/data/datasources/voice_sample_datasource.dart';
import 'package:tutora/features/tutor/data/models/voice_sample_text.dart';
import 'package:tutora/features/tutor/data/services/lesson_recorder.dart';
import 'package:tutora/features/tutor/data/services/recording_import.dart';
import 'package:tutora/features/tutor/data/services/voice_clip_recorder.dart';
import 'package:tutora/features/tutor/presentation/providers/lesson_recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/import_recording.dart';

/// Trạng thái mẫu giọng; null khi server chưa có tính năng này.
class VoiceSampleStatusNotifier
    extends AutoDisposeAsyncNotifier<VoiceSampleStatus?> {
  @override
  Future<VoiceSampleStatus?> build() async {
    try {
      return await ref.read(voiceSampleDatasourceProvider).status();
    } on DioException catch (e) {
      // Cùng cách nhận ra server cũ với bước nhập file.
      if (isServerWithoutImport(e)) return null;
      rethrow;
    }
  }

  /// Server vừa trả trạng thái mới sau khi gửi hoặc xoá.
  void replace(VoiceSampleStatus status) => state = AsyncData(status);
}

final AutoDisposeAsyncNotifierProvider<
  VoiceSampleStatusNotifier,
  VoiceSampleStatus?
>
voiceSampleStatusProvider =
    AsyncNotifierProvider.autoDispose<
      VoiceSampleStatusNotifier,
      VoiceSampleStatus?
    >(VoiceSampleStatusNotifier.new);

/// Có hiện thẻ nhắc thu mẫu giọng không. Chưa biết trạng thái, server cũ, hoặc
/// app chưa có lời đồng ý server đang nhận: không hiện.
final AutoDisposeFutureProvider<bool> voiceSampleCardProvider =
    FutureProvider.autoDispose<bool>((ref) async {
      final status = await ref.watch(voiceSampleStatusProvider.future);
      if (status == null ||
          status.ready ||
          status.consentVersion != voiceConsentVersion) {
        return false;
      }
      final dismissedAt = await ref
          .read(secureStorageProvider)
          .getVoiceCardDismissedAt();
      return !isVoiceCardSnoozed(dismissedAt, DateTime.now());
    });

final voiceClipRecorderProvider = Provider<VoiceClipRecorder>(
  (ref) => MicVoiceClipRecorder(
    readSeconds: (path) async => (await mp4Info(File(path)))?.seconds,
  ),
);

final AutoDisposeProvider<VoiceClipPlayer> voiceClipPlayerProvider =
    Provider.autoDispose<VoiceClipPlayer>((ref) {
      final player = JustAudioVoiceClipPlayer();
      ref.onDispose(() => unawaited(player.dispose()));
      return player;
    });

enum VoiceStep { intro, recording, review, sending }

/// Một lượt thu mẫu giọng trên màn hình.
@immutable
class VoiceSampleState {
  const VoiceSampleState({
    this.step = VoiceStep.intro,
    this.redo = false,
    this.elapsed = 0,
    this.level = 0,
    this.heard = true,
    this.path,
    this.seconds = 0,
    this.playing = false,
    this.consent = false,
    this.deleting = false,
    this.message,
  });

  final VoiceStep step;

  /// Đã có mẫu trên server và gia sư muốn thu lại. Mẫu cũ còn nguyên cho tới khi
  /// gửi xong mẫu mới.
  final bool redo;

  /// Số giây đã ghi.
  final int elapsed;

  /// 0..1, để vẽ.
  final double level;

  /// Vài giây gần đây có nghe rõ không.
  final bool heard;

  /// Bản đọc đang chờ nghe lại và gửi.
  final String? path;
  final int seconds;
  final bool playing;
  final bool consent;
  final bool deleting;

  /// Câu báo lỗi hoặc gợi ý cho gia sư.
  final String? message;

  bool get canStop => step == VoiceStep.recording && elapsed >= voiceMinSeconds;
  bool get canSend => step == VoiceStep.review && consent;

  /// [message] không truyền thì mất: mỗi thao tác mới xoá câu báo cũ, trừ các
  /// lần cập nhật đồng hồ, mức âm (không đổi câu báo nào).
  VoiceSampleState copyWith({
    VoiceStep? step,
    bool? redo,
    int? elapsed,
    double? level,
    bool? heard,
    bool? playing,
    bool? consent,
    bool? deleting,
    String? message,
  }) => VoiceSampleState(
    step: step ?? this.step,
    redo: redo ?? this.redo,
    elapsed: elapsed ?? this.elapsed,
    level: level ?? this.level,
    heard: heard ?? this.heard,
    path: path,
    seconds: seconds,
    playing: playing ?? this.playing,
    consent: consent ?? this.consent,
    deleting: deleting ?? this.deleting,
    message: message,
  );
}

/// Ghi, nghe lại, gửi và xoá mẫu giọng. Sống theo màn hình: rời màn thì dừng và
/// xoá file trên máy.
class VoiceSampleNotifier extends StateNotifier<VoiceSampleState> {
  VoiceSampleNotifier(this._ref)
    : _api = _ref.read(voiceSampleDatasourceProvider),
      _recorder = _ref.read(voiceClipRecorderProvider),
      super(const VoiceSampleState());

  final Ref _ref;
  final VoiceSampleDatasource _api;
  final VoiceClipRecorder _recorder;

  /// Chỉ mở máy phát khi gia sư bấm nghe.
  VoiceClipPlayer? _player;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<double>? _levelSub;
  Timer? _ticker;
  CancelToken? _upload;
  final List<double> _levels = [];

  /// Đang chờ máy ghi bật hoặc tắt.
  bool _busy = false;

  /// Buổi học bắt đầu ghi trong lúc máy ghi ở đây còn đang bật.
  bool _giveWay = false;

  // "A lesson is being recorded. End that lesson first."
  static const lessonRunningMessage =
      'Đang có buổi ghi âm. Kết thúc buổi đó rồi thu mẫu giọng.';
  static const _gaveWayMessage =
      'Bản đọc đã dừng vì buổi học bắt đầu ghi âm. Bạn thu lại sau nhé.';
  static const _interruptedMessage =
      'Bản đọc bị ngắt giữa chừng. Bạn đọc lại nhé.';
  static const _quietMessage =
      'Giọng trong bản đọc hơi nhỏ. Để máy gần hơn, tìm chỗ yên tĩnh rồi đọc '
      'lại nhé.';
  // "Not sent yet. Check the network and try again. The clip is still here."
  static const _notSentMessage =
      'Chưa gửi được. Kiểm tra mạng rồi bấm "Dùng bản này" lần nữa. '
      'Bản đọc vẫn còn đây.';

  Future<bool> hasMicPermission() => _recorder.hasMicPermission();

  /// Gia sư đã có mẫu và muốn thu lại ([on]), hoặc giữ mẫu đang có.
  void redo({required bool on}) {
    if (state.step == VoiceStep.intro) state = VoiceSampleState(redo: on);
  }

  Future<void> start() async {
    if (_busy || state.step != VoiceStep.intro || state.deleting) return;
    if (_ref.read(lessonRecordingProvider).isRecording) {
      state = state.copyWith(message: lessonRunningMessage);
      return;
    }
    _busy = true;
    _giveWay = false;
    try {
      await _recorder.start();
    } on RecorderException catch (e) {
      _busy = false;
      if (mounted) {
        state = state.copyWith(
          message: e.reason == RecorderFailure.permissionDenied
              ? 'Chưa có quyền dùng micro. Bật quyền micro cho TopTutor trong '
                    'cài đặt của máy rồi thử lại.'
              : e.message,
        );
      }
      return;
    }
    _busy = false;
    if (!mounted) return _recorder.cancel();
    if (_giveWay) return _abandon(_gaveWayMessage);

    _levels.clear();
    state = VoiceSampleState(step: VoiceStep.recording, redo: state.redo);
    _levelSub = _recorder.levels().listen(_onLevel);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      state = state.copyWith(elapsed: state.elapsed + 1);
      if (state.elapsed >= voiceMaxSeconds) unawaited(stop());
    });
  }

  void _onLevel(double db) {
    _levels.add(db);
    final recent = _levels.length <= 15
        ? _levels
        : _levels.sublist(_levels.length - 15);
    state = state.copyWith(level: voiceLevel(db), heard: isVoiceHeard(recent));
  }

  /// Đọc xong: giữ bản đọc để nghe lại, hoặc nói vì sao phải đọc lại.
  Future<void> stop() async {
    if (_busy || !state.canStop) return;
    _busy = true;
    _stopListening();
    VoiceTake? take;
    try {
      take = await _recorder.stop();
    } on Object catch (e) {
      debugPrint('[voice] stop failed: ${e.runtimeType}');
    }
    _busy = false;
    if (!mounted) {
      if (take != null) await _recorder.delete(take.path);
      return;
    }
    final seconds = take?.seconds ?? state.elapsed;
    final verdict = take == null
        ? VoiceTakeVerdict.tooShort
        : judgeVoiceTake(seconds: seconds, levels: _levels);
    if (take == null || verdict != VoiceTakeVerdict.good) {
      state = VoiceSampleState(
        redo: state.redo,
        message: verdict == VoiceTakeVerdict.tooQuiet
            ? _quietMessage
            : _interruptedMessage,
      );
      if (take != null) await _recorder.delete(take.path);
      return;
    }
    state = VoiceSampleState(
      step: VoiceStep.review,
      redo: state.redo,
      path: take.path,
      seconds: seconds,
    );
  }

  /// Bỏ bản đang đọc.
  Future<void> cancelTake() => _abandon(null);

  Future<void> _abandon(String? message) async {
    if (_busy) return;
    _busy = true;
    _stopListening();
    state = VoiceSampleState(redo: state.redo, message: message);
    await _recorder.cancel();
    _busy = false;
  }

  /// App xuống nền: máy không cho ghi tiếp, vì ở đây không có foreground
  /// service. Đã đủ dài thì giữ bản đọc.
  void appHidden() {
    if (state.step == VoiceStep.recording) {
      unawaited(state.canStop ? stop() : _abandon(_interruptedMessage));
    }
    if (state.playing) unawaited(_stopPlaying());
  }

  /// Buổi học bắt đầu ghi: nhường micro và loa ngay.
  void lessonStarted() {
    if (_busy) _giveWay = true;
    if (state.step == VoiceStep.recording) {
      unawaited(_abandon(_gaveWayMessage));
    }
    if (state.playing) unawaited(_stopPlaying());
  }

  Future<void> togglePlay() async {
    final path = state.path;
    if (path == null || state.step != VoiceStep.review) return;
    if (state.playing) return _stopPlaying();
    if (_ref.read(lessonRecordingProvider).isRecording) {
      state = state.copyWith(message: lessonRunningMessage);
      return;
    }
    try {
      final player = _ref.read(voiceClipPlayerProvider);
      _player = player;
      _playingSub ??= player.playing.listen((on) {
        if (mounted && on != state.playing) {
          state = state.copyWith(playing: on, message: state.message);
        }
      });
      await player.play(path);
    } on Object catch (e) {
      debugPrint('[voice] play failed: ${e.runtimeType}');
      if (mounted) {
        state = state.copyWith(
          playing: false,
          message: 'Không phát được bản đọc này. Bạn thu lại nhé.',
        );
      }
    }
  }

  Future<void> _stopPlaying() async {
    try {
      await _player?.stop();
    } on Object catch (e) {
      debugPrint('[voice] stop playing failed: ${e.runtimeType}');
    }
  }

  Future<void> retake() async {
    final path = state.path;
    if (path == null || state.step != VoiceStep.review) return;
    state = VoiceSampleState(redo: state.redo);
    await _stopPlaying();
    await _recorder.delete(path);
  }

  void setConsent({required bool value}) {
    if (state.step == VoiceStep.review) {
      state = state.copyWith(consent: value, message: state.message);
    }
  }

  /// Gửi bản đọc. Hỏng ở bước nào thì bản đọc vẫn còn, và lần bấm sau xin link
  /// mới rồi gửi lại từ đầu.
  Future<void> send() async {
    final path = state.path;
    if (path == null || !state.canSend) return;
    state = state.copyWith(step: VoiceStep.sending);
    final cancel = _upload = CancelToken();
    // Lời báo của kho là tiếng Anh: chỉ lấy câu báo khi API trả lời.
    var inStorage = false;
    try {
      await _stopPlaying();
      final slot = await _api.uploadUrl();
      if (!mounted) return;
      inStorage = true;
      // File chỉ vài trăm KB, quá 1 phút là mạng đứng.
      await _api
          .upload(slot.url, File(path), cancelToken: cancel)
          .timeout(const Duration(minutes: 1));
      inStorage = false;
      if (!mounted) return;
      final saved = await _api.complete(
        uploadId: slot.uploadId,
        durationSec: state.seconds,
        consentVersion: voiceConsentVersion,
      );
      if (!mounted) return;
      if (saved != null && saved.ready) {
        _ref.read(voiceSampleStatusProvider.notifier).replace(saved);
      } else {
        _ref.invalidate(voiceSampleStatusProvider);
      }
      state = const VoiceSampleState();
      await _recorder.delete(path);
    } on Object catch (e) {
      cancel.cancel();
      _log('send', e);
      if (!mounted) return;
      state = state.copyWith(
        step: VoiceStep.review,
        message: (inStorage ? null : _serverMessage(e)) ?? _notSentMessage,
      );
    }
  }

  /// Rút lại đồng ý: server xoá mẫu giọng.
  Future<void> deleteSample() async {
    if (state.deleting || state.step != VoiceStep.intro) return;
    state = state.copyWith(deleting: true);
    try {
      await _api.delete();
      if (!mounted) return;
      _ref
          .read(voiceSampleStatusProvider.notifier)
          .replace(
            VoiceSampleStatus(
              ready: false,
              consentVersion:
                  _ref
                      .read(voiceSampleStatusProvider)
                      .valueOrNull
                      ?.consentVersion ??
                  '',
              required:
                  _ref.read(voiceSampleStatusProvider).valueOrNull?.required ??
                  false,
            ),
          );
      state = const VoiceSampleState();
    } on Object catch (e) {
      _log('delete', e);
      if (!mounted) return;
      state = state.copyWith(
        deleting: false,
        message:
            _serverMessage(e) ??
            'Chưa xoá được mẫu giọng. Kiểm tra mạng rồi thử lại.',
      );
    }
  }

  void _stopListening() {
    _ticker?.cancel();
    _ticker = null;
    unawaited(_levelSub?.cancel());
    _levelSub = null;
  }

  static String? _serverMessage(Object e) {
    final data = e is DioException ? e.response?.data : null;
    final msg = data is Map ? (data['message'] ?? data['Message']) : null;
    return msg is String && msg.trim().isNotEmpty ? msg : null;
  }

  /// Chỉ bước, loại lỗi và mã HTTP: không link đã ký.
  static void _log(String step, Object e) {
    final why = e is DioException
        ? '${e.response?.statusCode ?? e.type.name}'
        : '${e.runtimeType}';
    debugPrint('[voice] $step: $why');
  }

  @override
  void dispose() {
    final path = state.path;
    _upload?.cancel();
    _stopListening();
    unawaited(_playingSub?.cancel());
    unawaited(_recorder.cancel());
    if (path != null) unawaited(_recorder.delete(path));
    super.dispose();
  }
}

final AutoDisposeStateNotifierProvider<VoiceSampleNotifier, VoiceSampleState>
voiceSampleProvider =
    StateNotifierProvider.autoDispose<VoiceSampleNotifier, VoiceSampleState>((
      ref,
    ) {
      final notifier = VoiceSampleNotifier(ref);
      // Giữ máy phát và trạng thái server sống cùng màn hình.
      ref
        ..listen(voiceClipPlayerProvider, (_, _) {})
        ..listen(voiceSampleStatusProvider, (_, _) {})
        // `lessonId` có ngay từ lúc gia sư bấm ghi, trước khi bật micro.
        ..listen(lessonRecordingProvider, (_, next) {
          if (next.lessonId != null && !next.isFinishing) {
            notifier.lessonStarted();
          }
        });
      return notifier;
    });
