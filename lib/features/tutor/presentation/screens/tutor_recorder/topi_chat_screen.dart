import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:tutora/core/constants/tutor_colors.dart';
import 'package:tutora/core/theme/tutor_design.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/presentation/widgets/canvas_ui.dart';

/// "Hỏi Topi" (canvas 2026-12-10): gia sư hỏi về một học sinh qua các buổi. Topi chỉ trả lời
/// từ bản ghi các buổi, phân tích của Topi và bản đồ kỹ năng; mỗi ý kèm mốc giờ và lời trích.
/// Câu trả lời chỉ cho gia sư, không gửi phụ huynh (D1).
class TopiChatArgs {
  const TopiChatArgs({
    required this.studentId,
    this.lessonId,
    this.title = '',
    this.subtitle = '',
    this.firstQuestion,
  });

  final String studentId;

  /// Có khi hỏi từ một buổi: câu hỏi đọc bản ghi buổi đó trước.
  final String? lessonId;
  final String title;
  final String subtitle;
  final String? firstQuestion;
}

class TopiChatScreen extends ConsumerStatefulWidget {
  const TopiChatScreen({required this.args, super.key});

  final TopiChatArgs args;

  static Future<void> open(BuildContext context, TopiChatArgs args) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => TopiChatScreen(args: args)),
      );

  @override
  ConsumerState<TopiChatScreen> createState() => _TopiChatScreenState();
}

class _Turn {
  _Turn(this.question);
  final String question;
  Map<String, dynamic>? answer;
  String? error;
}

class _TopiChatScreenState extends ConsumerState<TopiChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _turns = <_Turn>[];
  bool _busy = false;

  // Nghe lại đoạn trích: phát audio của buổi từ 2 giây trước lượt được trích, dừng sau 20 giây.
  final _player = AudioPlayer();
  final _audioUrls = <String, String>{};
  String? _playing; // "lessonId:seconds" của đoạn đang phát hoặc đang tải
  Timer? _stopTimer;

  Future<void> _play(Map<String, dynamic> c) async {
    final lesson = c['lesson'] as String?;
    final sec = (c['seconds'] as num?)?.toInt();
    if (lesson == null || sec == null) return;
    final key = '$lesson:$sec';
    if (_playing == key) {
      await _stop();
      return;
    }
    await _stop();
    setState(() => _playing = key);
    try {
      final url = _audioUrls[lesson] ??= await ref
          .read(appRecordingDatasourceProvider)
          .audioUrl(lesson);
      if (url.isEmpty) throw StateError('no audio');
      await _player.setUrl(url);
      await _player.seek(Duration(seconds: sec > 2 ? sec - 2 : 0));
      unawaited(_player.play());
      _stopTimer = Timer(const Duration(seconds: 20), _stop);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _playing = null);
      // Backend trả lý do (ví dụ chính sách: gia sư chưa được nghe lại bản ghi) thì hiện đúng lý do đó.
      final data = e is DioException ? e.response?.data : null;
      final msg = data is Map ? data['message'] as String? : null;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(msg ?? 'Chưa nghe lại được đoạn này.')),
        );
    }
  }

  Future<void> _stop() async {
    _stopTimer?.cancel();
    await _player.stop();
    if (mounted) setState(() => _playing = null);
  }

  static final _audioAsk = RegExp(
    'audio|ghi âm|ghi am|nghe lại|nghe lai|nghe đoạn|nghe doan|gửi.*đoạn|gui.*doan|phát lại|phat lai',
  );

  static const _suggested = [
    'Em có những vấn đề gì và tiến bộ thế nào?',
    'Buổi sau nên tập trung vào gì?',
    'Em tự làm đúng bao nhiêu lượt, sai bao nhiêu lượt?',
  ];

  @override
  void initState() {
    super.initState();
    final q = widget.args.firstQuestion;
    if (q != null && q.isNotEmpty) _input.text = q;
  }

  @override
  void dispose() {
    _stopTimer?.cancel();
    unawaited(_player.dispose());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _ask([String? text]) async {
    final q = (text ?? _input.text).trim();
    if (q.isEmpty || _busy) return;
    // Xin nghe / gửi audio: trả lời ngay bằng các nguồn của câu trả lời trước để bấm nghe, không hỏi mô hình
    // (mô hình từng bảo "bấm vào mốc giờ bên dưới" mà không kèm nguồn nào).
    final prevCites = _turns.reversed
        .map((t) => (t.answer?['citations'] as List?) ?? const [])
        .firstWhere((c) => c.isNotEmpty, orElse: () => const []);
    if (_audioAsk.hasMatch(q.toLowerCase()) && prevCites.isNotEmpty) {
      setState(() {
        _turns.add(
          _Turn(q)
            ..answer = {
              'answer': 'Bạn bấm vào mốc giờ bên dưới để nghe lại đoạn đó.',
              'citations': prevCites,
            },
        );
        _input.clear();
      });
      return;
    }
    final turn = _Turn(q);
    setState(() {
      _turns.add(turn);
      _busy = true;
      _input.clear();
    });
    // 3 lượt hỏi đáp gần nhất: để Topi hiểu câu nối tiếp ("vậy em có mắc lỗi gì") và giữ buổi đang nói.
    final history = [
      for (final t
          in _turns
              .where((t) => t.answer != null)
              .toList()
              .reversed
              .take(3)
              .toList()
              .reversed)
        {
          'question': t.question,
          'answer': t.answer!['answer'] ?? '',
          'lessonsRead': t.answer!['lessons_read'] ?? const <String>[],
        },
    ];
    try {
      turn.answer = await ref
          .read(appRecordingDatasourceProvider)
          .topiChat(
            widget.args.studentId,
            q,
            lessonId: widget.args.lessonId,
            history: history,
          );
    } on Object {
      turn.error = 'Topi chưa trả lời được. Kiểm tra mạng rồi hỏi lại.';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_scroll.hasClients) {
      await _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: TutorColors.bg,
    body: DecoratedBox(
      decoration: TutorSurface.paper,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                TutorSurface.gutter,
                12,
                TutorSurface.gutter,
                4,
              ),
              child: Row(
                children: [
                  CanvasBackButton(
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Hỏi Topi', style: TutorType.display(size: 24)),
                        if (widget.args.subtitle.isNotEmpty)
                          Text(widget.args.subtitle, style: TutorType.rowSub()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(
                  TutorSurface.gutter,
                  8,
                  TutorSurface.gutter,
                  16,
                ),
                children: [
                  if (widget.args.title.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        'Đang hỏi về: ${widget.args.title}',
                        style: TutorType.caption(color: TutorColors.ink3),
                      ),
                    ),
                  if (_turns.isEmpty)
                    for (final q in _suggested)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton(
                          onPressed: () => _ask(q),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: TutorColors.ink,
                            alignment: Alignment.centerLeft,
                            shape: const StadiumBorder(),
                          ),
                          child: Text(q),
                        ),
                      ),
                  for (final t in _turns) ...[
                    _Bubble(text: t.question),
                    const SizedBox(height: 8),
                    if (t.answer != null)
                      _Answer(data: t.answer!, playing: _playing, onPlay: _play)
                    else if (t.error != null)
                      Text(
                        t.error!,
                        style: TutorType.body(color: TutorColors.warning),
                      )
                    else
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 10),
                            Text('Topi đang đọc bản ghi…'),
                          ],
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                TutorSurface.gutter,
                4,
                TutorSurface.gutter,
                10,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _input,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _ask(),
                          decoration: const InputDecoration(
                            hintText: 'Câu hỏi cho Topi',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(22),
                              ),
                            ),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: _busy ? null : _ask,
                        icon: const Icon(Icons.arrow_upward_rounded),
                        style: IconButton.styleFrom(
                          backgroundColor: TutorColors.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Topi chỉ trả lời từ bản ghi buổi học và bản đồ kỹ năng. Câu trả lời không gửi cho phụ huynh.',
                    textAlign: TextAlign.center,
                    style: TutorType.caption(color: TutorColors.ink3),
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

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Container(
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: TutorColors.ink,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(text, style: TutorType.body(color: Colors.white)),
    ),
  );
}

class _Answer extends StatelessWidget {
  const _Answer({
    required this.data,
    required this.playing,
    required this.onPlay,
  });
  final Map<String, dynamic> data;
  final String? playing;
  final Future<void> Function(Map<String, dynamic>) onPlay;

  @override
  Widget build(BuildContext context) {
    final cites =
        (data['citations'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    final unsure = (data['unsure'] as String? ?? '').trim();
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: TutorSurface.card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'Topi',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              CanvasAiDraftTag(),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            (data['answer'] as String? ?? '').trim(),
            style: TutorType.body(),
          ),
          if (cites.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Nguồn trong bản ghi',
              style: TutorType.caption(color: TutorColors.ink3),
            ),
            for (final c in cites)
              _Cite(
                c: c,
                playing:
                    playing ==
                    '${c['lesson']}:${(c['seconds'] as num?)?.toInt()}',
                onTap: () => onPlay(c),
              ),
          ],
          if (unsure.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Chưa chắc: $unsure',
              style: TutorType.caption(color: TutorColors.ink3),
            ),
          ],
        ],
      ),
    );
  }
}

class _Cite extends StatelessWidget {
  const _Cite({required this.c, required this.playing, required this.onTap});
  final Map<String, dynamic> c;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final asked = (c['tutor_asked'] as String? ?? '').trim();
    final uncertain = c['uncertain'] == true;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  playing
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline_rounded,
                  size: 18,
                  color: playing ? TutorColors.primary : TutorColors.ink3,
                ),
                const SizedBox(width: 4),
                Text(c['t'] as String? ?? '', style: TutorType.action()),
                if (uncertain) ...[
                  const SizedBox(width: 6),
                  const CanvasTag('không chắc'),
                ],
              ],
            ),
            if (asked.isNotEmpty)
              Text('GS: “$asked”', style: TutorType.rowSub()),
            Text('“${c['quote'] ?? ''}”', style: TutorType.body()),
          ],
        ),
      ),
    );
  }
}
