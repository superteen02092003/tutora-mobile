import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/core/constants/tutor_colors.dart';
import 'package:tutora/core/theme/tutor_design.dart';
import 'package:tutora/features/tutor/data/datasources/voice_sample_datasource.dart';
import 'package:tutora/features/tutor/data/models/voice_sample_text.dart';
import 'package:tutora/features/tutor/data/services/voice_clip_recorder.dart';
import 'package:tutora/features/tutor/presentation/providers/lesson_recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/voice_sample_provider.dart';
import 'package:tutora/features/tutor/presentation/widgets/canvas_ui.dart';

/// "Mẫu giọng của bạn": gia sư đọc một đoạn 30–60 giây, nghe lại, đồng ý rồi
/// gửi. Bước chép lời dùng mẫu này để biết giọng nào là của gia sư.
///
/// Đoạn đọc nằm trong phần cuộn, còn đồng hồ và các nút ghim ở dưới, để vừa đọc
/// vừa thấy.
class TutorVoiceSampleScreen extends ConsumerStatefulWidget {
  const TutorVoiceSampleScreen({this.onFinished, this.onLogout, super.key});

  /// Có khi đây là một bước trên đường tới việc khác (lần đầu vào app, thêm học
  /// sinh): thu xong thì đi tiếp. "Để sau" chỉ có khi server không bắt buộc.
  final VoidCallback? onFinished;

  /// Có khi bước này bắt buộc mà không có đường quay lại: gia sư đăng xuất được,
  /// không bị kẹt ở đây.
  final VoidCallback? onLogout;

  @override
  ConsumerState<TutorVoiceSampleScreen> createState() =>
      _TutorVoiceSampleScreenState();
}

class _TutorVoiceSampleScreenState
    extends ConsumerState<TutorVoiceSampleScreen> {
  late final AppLifecycleListener _lifecycle;

  VoiceSampleNotifier get _flow => ref.read(voiceSampleProvider.notifier);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: () => _flow.appHidden());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Giải thích vì sao cần micro trước khi hệ thống hỏi quyền, như màn ghi âm
  /// buổi học.
  Future<void> _start() async {
    if (!ref.read(lessonRecordingProvider).isRecording &&
        !await _flow.hasMicPermission()) {
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cho phép TopTutor dùng micro'),
          content: const Text(
            'TopTutor cần quyền micro để ghi đoạn bạn đọc. Ứng dụng chỉ ghi khi '
            'bạn bấm ghi và tự dừng sau $voiceMaxSeconds giây.\n\n'
            'Đoạn ghi chỉ được gửi đi khi bạn đồng ý ở bước sau.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Để sau'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Tiếp tục'),
            ),
          ],
        ),
      );
      if (!(ok ?? false)) return;
    }
    if (mounted) await _flow.start();
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xoá mẫu giọng?'),
        content: Text(
          'TopTutor sẽ xoá đoạn ghi và không dùng nó nữa. Bạn vẫn ghi âm buổi '
          'học như thường, và có thể thu mẫu mới bất cứ lúc nào.'
          '${ref.read(voiceSampleStatusProvider).valueOrNull?.required ?? false ? ' Muốn thêm học sinh mới thì cần thu lại.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Giữ lại'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Xoá',
              style: TextStyle(color: TutorColors.danger),
            ),
          ),
        ],
      ),
    );
    if ((ok ?? false) && mounted) await _flow.deleteSample();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(voiceSampleStatusProvider);
    final s = ref.watch(voiceSampleProvider);
    final status = async.valueOrNull;

    final List<Widget> body;
    final List<Widget> actions;
    if (async.isLoading && status == null) {
      body = const [
        Padding(
          padding: EdgeInsets.all(40),
          child: Center(
            child: CircularProgressIndicator(color: TutorColors.primary),
          ),
        ),
      ];
      actions = const [];
    } else if (async.hasError && status == null) {
      body = [
        Text(
          'Chưa tải được. Kiểm tra mạng rồi thử lại.',
          style: TutorType.body(),
        ),
      ];
      actions = [
        CanvasCta(
          label: 'Thử lại',
          secondary: true,
          onPressed: () => ref.invalidate(voiceSampleStatusProvider),
        ),
      ];
    } else if (status == null) {
      // Các lối vào đã ẩn với server cũ; màn này chỉ mở được qua đường dẫn.
      body = [
        Text(
          'Tính năng này chưa dùng được. Bạn quay lại sau nhé.',
          style: TutorType.body(),
        ),
      ];
      actions = const [];
    } else if (status.ready && !s.redo) {
      body = _readyBody(status);
      actions = widget.onFinished == null
          ? _readyActions(status, s)
          : [CanvasCta(label: 'Tiếp tục', onPressed: widget.onFinished)];
    } else if (status.consentVersion != voiceConsentVersion) {
      body = [
        const _Why(),
        const SizedBox(height: 14),
        Text(
          'Bạn cập nhật TopTutor lên bản mới nhất để thu mẫu giọng.',
          style: TutorType.body(),
        ),
      ];
      actions = const [];
    } else {
      switch (s.step) {
        case VoiceStep.intro:
          body = _introBody(status);
          actions = _introActions(s);
        case VoiceStep.recording:
          body = const [_Passage()];
          actions = _recordingActions(s);
        case VoiceStep.review || VoiceStep.sending:
          body = _reviewBody(s);
          actions = _reviewActions(s);
      }
    }

    return Scaffold(
      backgroundColor: TutorColors.bg,
      body: DecoratedBox(
        decoration: TutorSurface.paper,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  TutorSurface.gutter,
                  20,
                  TutorSurface.gutter,
                  0,
                ),
                child: Row(
                  children: [
                    if (widget.onFinished == null ||
                        Navigator.of(context).canPop()) ...[
                      CanvasBackButton(
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(
                        'Mẫu giọng của bạn',
                        style: TutorType.display(size: 24),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    TutorSurface.gutter,
                    18,
                    TutorSurface.gutter,
                    18,
                  ),
                  children: body,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  TutorSurface.gutter,
                  0,
                  TutorSurface.gutter,
                  16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (s.message != null) ...[
                      _Message(s.message!),
                      const SizedBox(height: 12),
                    ],
                    ...actions,
                    if (widget.onFinished != null &&
                        status != null &&
                        !status.ready &&
                        (widget.onLogout != null || !status.required) &&
                        (s.step == VoiceStep.intro ||
                            s.step == VoiceStep.review))
                      CanvasGhostLink(
                        label: widget.onLogout == null ? 'Để sau' : 'Đăng xuất',
                        onTap: widget.onLogout ?? widget.onFinished!,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Chưa có mẫu, hoặc thu lại ─────────────────────────────────────────────

  List<Widget> _introBody(VoiceSampleStatus status) => [
    const _Why(),
    if (status.blocksNewStudent) ...[
      const SizedBox(height: 8),
      Text(
        'Cần có mẫu giọng thì mới thêm được học sinh.',
        style: TutorType.body(),
      ),
    ],
    const SizedBox(height: 14),
    const CanvasTipBox(
      'Chọn chỗ yên tĩnh, chỉ có giọng của bạn. Đọc to và tự nhiên như khi '
      'đang dạy.',
      bold: 'Trước khi đọc:',
    ),
    const SizedBox(height: 14),
    const _Passage(),
  ];

  List<Widget> _introActions(VoiceSampleState s) => [
    CanvasCta(
      label: 'Bắt đầu ghi',
      icon: const Icon(Icons.mic_none_rounded, size: 18),
      onPressed: () => unawaited(_start()),
    ),
    const SizedBox(height: 8),
    Text(
      'Đọc ít nhất $voiceMinSeconds giây, máy tự dừng ở $voiceMaxSeconds giây.',
      textAlign: TextAlign.center,
      style: TutorType.rowSub(),
    ),
    if (s.redo)
      CanvasGhostLink(
        label: 'Giữ mẫu đang có',
        onTap: () => _flow.redo(on: false),
      ),
  ];

  // ── Đang ghi ──────────────────────────────────────────────────────────────

  List<Widget> _recordingActions(VoiceSampleState s) => [
    Row(
      children: [
        Text(_clock(s.elapsed), style: TutorType.display()),
        const SizedBox(width: 8),
        Text('/ ${_clock(voiceMaxSeconds)}', style: TutorType.rowSub()),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            s.heard ? 'Nghe rõ' : 'Hơi nhỏ, đọc to hơn',
            textAlign: TextAlign.right,
            style: TutorType.rowSub(
              color: s.heard ? TutorColors.ink : TutorColors.warning,
            ),
          ),
        ),
      ],
    ),
    const SizedBox(height: 10),
    ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(
        value: s.level,
        minHeight: 6,
        semanticsLabel: 'Mức âm thanh',
        backgroundColor: TutorColors.ink.withValues(alpha: 0.12),
        color: s.heard ? TutorColors.ink : TutorColors.warning,
      ),
    ),
    const SizedBox(height: 14),
    CanvasCta(
      label: s.canStop
          ? 'Dừng'
          : 'Dừng được sau ${voiceMinSeconds - s.elapsed} giây',
      icon: const Icon(Icons.stop_rounded, size: 18),
      onPressed: s.canStop ? () => unawaited(_flow.stop()) : null,
    ),
    CanvasGhostLink(
      label: 'Huỷ',
      onTap: () => unawaited(_flow.cancelTake()),
    ),
  ];

  // ── Nghe lại, đồng ý, gửi ─────────────────────────────────────────────────

  List<Widget> _reviewBody(VoiceSampleState s) {
    final sending = s.step == VoiceStep.sending;
    return [
      Text(
        'Nghe lại xem giọng bạn có rõ không.',
        style: TutorType.body(),
      ),
      const SizedBox(height: 14),
      CanvasOutlineCard(
        child: Row(
          children: [
            IconButton.filled(
              tooltip: s.playing ? 'Dừng nghe' : 'Nghe lại',
              style: IconButton.styleFrom(backgroundColor: TutorColors.primary),
              onPressed: sending ? null : () => unawaited(_flow.togglePlay()),
              icon: Icon(
                s.playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text('Bản vừa đọc', style: TutorType.rowTitle())),
            Text('${s.seconds} giây', style: TutorType.rowSub()),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DecoratedBox(
        decoration: TutorSurface.card(),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(TutorSurface.radius),
          clipBehavior: Clip.antiAlias,
          child: CheckboxListTile(
            value: s.consent,
            onChanged: sending
                ? null
                : (v) => _flow.setConsent(value: v ?? false),
            activeColor: TutorColors.primary,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
            title: Text(
              voiceConsentText,
              style: TutorType.rowSub(
                color: TutorColors.ink,
              ),
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _reviewActions(VoiceSampleState s) {
    final sending = s.step == VoiceStep.sending;
    return [
      if (!s.consent) ...[
        Text(
          'Đánh dấu ô đồng ý để dùng bản này.',
          textAlign: TextAlign.center,
          style: TutorType.rowSub(),
        ),
        const SizedBox(height: 8),
      ],
      CanvasCta(
        label: sending ? 'Đang gửi…' : 'Dùng bản này',
        onPressed: s.canSend ? () => unawaited(_flow.send()) : null,
      ),
      const SizedBox(height: 8),
      CanvasCta(
        label: 'Thu lại',
        secondary: true,
        onPressed: sending ? null : () => unawaited(_flow.retake()),
      ),
    ];
  }

  // ── Đã có mẫu ─────────────────────────────────────────────────────────────

  List<Widget> _readyBody(VoiceSampleStatus status) {
    final at = status.recordedAt;
    final detail = [
      if (at != null) 'Thu ngày ${at.day}/${at.month}/${at.year}',
      if (status.seconds != null) '${status.seconds} giây',
    ].join(' · ');
    return [
      CanvasOutlineCard(
        child: Row(
          children: [
            const Icon(
              Icons.check_circle_outline_rounded,
              color: TutorColors.success,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Đã có mẫu giọng', style: TutorType.rowTitle()),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(detail, style: TutorType.rowSub()),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      const _Why(),
    ];
  }

  List<Widget> _readyActions(VoiceSampleStatus status, VoiceSampleState s) => [
    if (status.consentVersion == voiceConsentVersion)
      CanvasCta(
        label: 'Thu lại',
        secondary: true,
        onPressed: s.deleting ? null : () => _flow.redo(on: true),
      ),
    const SizedBox(height: 4),
    TextButton(
      onPressed: s.deleting ? null : () => unawaited(_confirmDelete()),
      child: Text(
        s.deleting ? 'Đang xoá…' : 'Xoá mẫu giọng',
        style: TutorType.action(color: TutorColors.danger),
      ),
    ),
  ];

  static String _clock(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class _Why extends StatelessWidget {
  const _Why();

  @override
  Widget build(BuildContext context) => Text(
    'Đoạn ghi ngắn này giúp TopTutor phân biệt giọng của bạn với giọng học sinh '
    'khi làm báo cáo.',
    style: TutorType.body(),
  );
}

class _Passage extends StatelessWidget {
  const _Passage();

  @override
  Widget build(BuildContext context) => CanvasOutlineCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const CanvasKicker('Đọc to đoạn này'),
        const SizedBox(height: 8),
        Text(
          voicePassage,
          style: TutorType.body().copyWith(fontSize: 17, height: 1.55),
        ),
      ],
    ),
  );
}

/// Câu báo lỗi hoặc gợi ý, ngay trên các nút.
class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: TutorColors.warningBg,
        borderRadius: BorderRadius.circular(TutorSurface.radiusSmall),
      ),
      child: Text(text, style: TutorType.rowSub(color: TutorColors.warning)),
    ),
  );
}
