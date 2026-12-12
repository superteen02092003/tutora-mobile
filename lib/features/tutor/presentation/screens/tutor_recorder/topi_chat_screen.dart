import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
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

  factory _Turn.fromJson(Map<String, dynamic> j) =>
      _Turn(j['question'] as String? ?? '')
        ..answer = (j['answer'] as Map?)?.cast<String, dynamic>()
        ..error = j['error'] as String?;
  final String question;
  Map<String, dynamic>? answer;
  String? error;

  Map<String, dynamic> toJson() => {
    'question': question,
    'answer': answer,
    'error': error,
  };
}

/// Cuộc chat Topi của một học sinh lưu trên máy (thư mục riêng của app), để thoát ra rồi vào lại
/// vẫn còn (Khanh, 2026-12-12). Giữ 50 lượt gần nhất. Chỉ trên máy gia sư; không gửi đi đâu.
class _ChatStore {
  static const _keep = 50;

  static Future<File> _file(String studentId) async {
    final dir = await getApplicationDocumentsDirectory();
    final safe = studentId.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
    return File('${dir.path}/topi_chat/$safe.json');
  }

  static Future<List<_Turn>> load(String studentId) async {
    try {
      final f = await _file(studentId);
      if (!f.existsSync()) return [];
      final list = jsonDecode(await f.readAsString()) as List;
      return [
        for (final j in list)
          _Turn.fromJson((j as Map).cast<String, dynamic>()),
      ];
    } on Object {
      return []; // file hỏng: bắt đầu cuộc chat mới
    }
  }

  static Future<void> save(String studentId, List<_Turn> turns) async {
    try {
      final done = turns
          .where((t) => t.answer != null || t.error != null)
          .toList();
      final keep = done.length > _keep
          ? done.sublist(done.length - _keep)
          : done;
      final f = await _file(studentId);
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode([for (final t in keep) t.toJson()]));
    } on Object {
      // không lưu được thì cuộc chat vẫn chạy, chỉ không giữ lại
    }
  }

  static Future<void> clear(String studentId) async {
    try {
      final f = await _file(studentId);
      if (f.existsSync()) await f.delete();
    } on Object {
      // bỏ qua
    }
  }
}

class _TopiChatScreenState extends ConsumerState<TopiChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _turns = <_Turn>[];
  bool _busy = false;

  // Nghe lại đoạn trích: phát audio của buổi từ 2 giây trước lượt được trích; thanh phát ở cuối màn
  // cho tua, lùi/tiến 5 giây, đổi tốc độ và đóng.
  final _player = AudioPlayer();
  final _audioUrls = <String, String>{};
  String? _playing; // "lessonId:seconds" của đoạn đang mở trên thanh phát
  String _playingLabel = '';
  static const _speeds = [1.0, 1.5, 2.0];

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
    setState(() {
      _playing = key;
      _playingLabel = c['t'] as String? ?? '';
    });
    try {
      final url = _audioUrls[lesson] ??= await ref
          .read(appRecordingDatasourceProvider)
          .audioUrl(lesson);
      if (url.isEmpty) throw StateError('no audio');
      await _player.setUrl(url);
      await _player.seek(Duration(seconds: sec > 2 ? sec - 2 : 0));
      unawaited(_player.play());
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
    unawaited(_restore());
  }

  Future<void> _restore() async {
    final saved = await _ChatStore.load(widget.args.studentId);
    if (!mounted || saved.isEmpty) return;
    setState(() => _turns.insertAll(0, saved));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  Future<void> _newChat() async {
    if (_turns.isEmpty || _busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cuộc chat mới?'),
        content: const Text(
          'Cuộc chat hiện tại với Topi về học sinh này sẽ bị xoá khỏi máy.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Huỷ'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Bắt đầu mới'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _stop();
    await _ChatStore.clear(widget.args.studentId);
    if (mounted) setState(_turns.clear);
  }

  @override
  void dispose() {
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
      unawaited(_ChatStore.save(widget.args.studentId, _turns));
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
    // Lưu cả khi gia sư đã rời màn hình trong lúc chờ: vào lại vẫn thấy câu trả lời.
    await _ChatStore.save(widget.args.studentId, _turns);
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

  Future<void> _skip(int sec) async {
    final d = _player.duration ?? Duration.zero;
    var to = _player.position + Duration(seconds: sec);
    if (to < Duration.zero) to = Duration.zero;
    if (d > Duration.zero && to > d) to = d;
    await _player.seek(to);
  }

  Widget _playerBar() => Container(
    margin: const EdgeInsets.fromLTRB(
      TutorSurface.gutter,
      4,
      TutorSurface.gutter,
      0,
    ),
    padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
    decoration: TutorSurface.card(),
    child: StreamBuilder<Duration>(
      stream: _player.positionStream,
      builder: (context, snap) {
        final pos = snap.data ?? Duration.zero;
        final dur = _player.duration ?? Duration.zero;
        final max = dur.inMilliseconds.toDouble();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text('Đoạn $_playingLabel', style: TutorType.action()),
                const Spacer(),
                if (dur == Duration.zero) ...[
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Đang tải audio…',
                    style: TutorType.caption(color: TutorColors.ink3),
                  ),
                ] else
                  Text(
                    '${_clock(pos)} / ${_clock(dur)}',
                    style: TutorType.caption(color: TutorColors.ink3),
                  ),
                IconButton(
                  tooltip: 'Đóng',
                  visualDensity: VisualDensity.compact,
                  onPressed: _stop,
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: max <= 0
                    ? 0
                    : pos.inMilliseconds.clamp(0, max.toInt()).toDouble(),
                max: max <= 0 ? 1 : max,
                activeColor: TutorColors.primary,
                onChanged: max <= 0
                    ? null
                    : (v) => _player.seek(Duration(milliseconds: v.toInt())),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Lùi 5 giây',
                  onPressed: () => _skip(-5),
                  icon: const Icon(Icons.replay_5_rounded),
                ),
                StreamBuilder<PlayerState>(
                  stream: _player.playerStateStream,
                  builder: (context, st) {
                    final on = st.data?.playing ?? false;
                    return IconButton.filled(
                      tooltip: on ? 'Tạm dừng' : 'Phát',
                      style: IconButton.styleFrom(
                        backgroundColor: TutorColors.primary,
                      ),
                      onPressed: on ? _player.pause : _player.play,
                      icon: Icon(
                        on ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      ),
                    );
                  },
                ),
                IconButton(
                  tooltip: 'Tiến 5 giây',
                  onPressed: () => _skip(5),
                  icon: const Icon(Icons.forward_5_rounded),
                ),
                const SizedBox(width: 8),
                StreamBuilder<double>(
                  stream: _player.speedStream,
                  builder: (context, sp) {
                    final v = sp.data ?? 1.0;
                    final i = _speeds.indexOf(v);
                    return TextButton(
                      onPressed: () => _player.setSpeed(
                        _speeds[(i + 1) % _speeds.length],
                      ),
                      child: Text(
                        '${v == v.roundToDouble() ? v.toInt() : v}x',
                        style: TutorType.action(),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        );
      },
    ),
  );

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
                  if (_turns.isNotEmpty)
                    TextButton.icon(
                      onPressed: _busy ? null : _newChat,
                      icon: const Icon(Icons.add_comment_outlined, size: 18),
                      label: const Text('Chat mới'),
                      style: TextButton.styleFrom(
                        foregroundColor: TutorColors.ink,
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
            if (_playing != null) _playerBar(),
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

String _clock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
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
            Text(
              'Bấm mốc giờ để nghe lại đoạn đó.',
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

class _Cite extends StatefulWidget {
  const _Cite({required this.c, required this.playing, required this.onTap});
  final Map<String, dynamic> c;
  final bool playing;
  final VoidCallback onTap;

  @override
  State<_Cite> createState() => _CiteState();
}

/// Lời trích dài hơn [_short] ký tự chỉ hiện phần đầu kèm "xem thêm"; bấm để mở hết.
class _CiteState extends State<_Cite> {
  static const _short = 80;
  bool _open = false;

  String _cut(String t) {
    if (_open || t.length <= _short) return t;
    final i = t.lastIndexOf(' ', _short);
    return '${t.substring(0, i > 40 ? i : _short)}…';
  }

  Widget _more(String t) => t.length <= _short
      ? const SizedBox.shrink()
      : GestureDetector(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              _open ? 'thu gọn' : 'xem thêm',
              style: TutorType.caption(color: TutorColors.primary),
            ),
          ),
        );

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final playing = widget.playing;
    final onTap = widget.onTap;
    final asked = (c['tutor_asked'] as String? ?? '').trim();
    final quote = (c['quote'] as String? ?? '').trim();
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
              Text('GS: “${_cut(asked)}”', style: TutorType.rowSub()),
            Text('“${_cut(quote)}”', style: TutorType.body()),
            _more(asked.length > quote.length ? asked : quote),
          ],
        ),
      ),
    );
  }
}
