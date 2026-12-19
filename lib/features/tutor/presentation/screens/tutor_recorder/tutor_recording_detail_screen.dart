import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tutora/core/constants/tutor_colors.dart';
import 'package:tutora/core/errors/app_exception.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/core/theme/tutor_design.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/report_after_send_screens.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/topi_before_lesson_screen.dart';
import 'package:tutora/features/tutor/presentation/widgets/canvas_ui.dart';
import 'package:tutora/features/tutor/presentation/widgets/lesson_insights_card.dart';
import 'package:tutora/features/tutor/presentation/widgets/topi_skill_review.dart';

/// Tham số mở màn chi tiết một buổi đã ghi.
class RecordingDetailArgs {
  const RecordingDetailArgs({
    required this.recordingId,
    this.studentName = '',
    this.initialTab,
    this.skillRowId,
  });

  final String recordingId;
  final String studentName;

  /// 0 = Phân tích của Topi, 1 = Tóm tắt buổi, 2 = Báo cáo. Trống: buổi chưa gửi
  /// mở tab Báo cáo (còn việc phải làm), buổi đã gửi mở tab Phân tích.
  final int? initialTab;

  /// Dòng kỹ năng cần cuộn tới ở tab Phân tích (chạm từ "Chờ bạn xác nhận").
  final String? skillRowId;
}

String _hm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Câu báo lỗi khi "Thử lại AI" không gửi được: câu backend trả về nếu có,
/// không thì câu chung về mạng.
@visibleForTesting
String retryAiErrorMessage(Object e) {
  if (e is AppException) return e.message;
  if (e is DioException) {
    if (e.error is AppException) return (e.error! as AppException).message;
    final data = e.response?.data;
    final msg = data is Map ? (data['message'] ?? data['Message']) : null;
    if (msg is String && msg.trim().isNotEmpty) return msg;
  }
  return 'Chưa gửi lại được cho AI. Kiểm tra mạng rồi bấm thử lại.';
}

/// Chi tiết một buổi đã ghi, 3 tab (Khanh, 2026-12-13):
/// - Phân tích: Topi đọc buổi học: em làm tốt gì, cần cải thiện gì, lỗ hổng,
///   bạn đã dạy tốt gì và buổi sau nên làm gì (chỉ gia sư thấy);
/// - Tóm tắt buổi: như biên bản: nội dung buổi, ý chính, những gì đã chốt;
/// - Báo cáo: báo cáo cho phụ huynh; chưa gửi thì sửa và gửi ngay ở tab này.
/// Gia sư không nghe lại âm thanh và không xem lời thoại đầy đủ.
class TutorRecordingDetailScreen extends ConsumerStatefulWidget {
  const TutorRecordingDetailScreen({required this.args, super.key});

  final RecordingDetailArgs args;

  static Future<void> open(BuildContext context, RecordingDetailArgs args) =>
      GoRouter.of(context).push(AppRoutes.tutorRecordingDetail, extra: args);

  @override
  ConsumerState<TutorRecordingDetailScreen> createState() => _State();
}

class _State extends ConsumerState<TutorRecordingDetailScreen> {
  AppRecordingStatusDto? _s;
  Object? _error;
  Timer? _poll;
  int? _tab;

  /// Bumped when Topi's result may have changed (analysis finished, pull to
  /// refresh): the analysis tab reloads Topi and the skill review.
  int _topiGen = 0;

  /// The waiting line to scroll to, once: not again after another tab or a
  /// refresh.
  late String? _rowId = widget.args.skillRowId;

  static bool _isProcessing(AppRecordingStatusDto s) =>
      s.isAiRunning || s.status == 'processing';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      final s = _s;
      if (s == null || _isProcessing(s)) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    try {
      final s = await ref
          .read(appRecordingDatasourceProvider)
          .status(widget.args.recordingId);
      if (!mounted) return;
      final prev = _s;
      final done = prev != null && _isProcessing(prev) && !_isProcessing(s);
      if (refresh || done) {
        // A 404 cached while the AI ran means 'nothing yet', not 'nothing'.
        ref.invalidate(lessonTopiProvider(widget.args.recordingId));
      }
      setState(() {
        if (refresh || done) _topiGen++;
        if (refresh) _rowId = null;
        _s = s;
        _error = null;
        _tab ??=
            (widget.args.initialTab ??
                    (s.isSent || s.approvedAt != null ? 0 : 2))
                .clamp(0, 2);
      });
      if (!_isProcessing(s)) _poll?.cancel();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _go(int tab) => setState(() {
    if (tab != _tab) _rowId = null;
    _tab = tab;
  });

  bool _retrying = false;

  /// AI lỗi nhưng audio vẫn còn: gọi lại /complete để backend xếp job AI mới
  /// trên đúng bản ghi cũ — không ghi lại, không mất buổi.
  Future<void> _retryAi() async {
    final s = _s;
    if (s == null || _retrying) return;
    setState(() => _retrying = true);
    try {
      final next = await ref
          .read(appRecordingDatasourceProvider)
          .complete(widget.args.recordingId, s.durationSec);
      if (!mounted) return;
      setState(() => _s = next);
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 5), (_) {
        final cur = _s;
        if (cur == null || _isProcessing(cur)) unawaited(_load());
      });
    } on Object catch (e) {
      // Màn đã có dữ liệu nên _error không được vẽ: báo bằng SnackBar, nếu
      // không nút chỉ quay lại "Thử lại AI" và gia sư tưởng không có gì xảy ra.
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(retryAiErrorMessage(e)),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final name = (s?.studentName.isNotEmpty ?? false)
        ? s!.studentName
        : widget.args.studentName;
    final when = s?.startedAt ?? s?.scheduledStart;

    final subject = [
      if (s?.subject != null && s!.subject!.isNotEmpty) s.subject!,
      if (s?.grade != null) 'Lớp ${s!.grade}',
    ].join(' · ');

    // "19:01 – 20:30 · 86 phút · 18 đoạn ghi" — chỉ phần có dữ liệu.
    final start = s?.startedAt ?? s?.scheduledStart;
    final end = s?.endedAt;
    final lead = s == null
        ? null
        : [
            if (start != null && end != null)
              '${_hm(start)} – ${_hm(end)}'
            else if (start != null)
              _hm(start),
            if (s.durationSec > 0) '${(s.durationSec / 60).round()} phút',
            if (s.partCount > 0) '${s.partCount} đoạn ghi',
          ].join(' · ');

    return Scaffold(
      backgroundColor: TutorColors.bg,
      body: DecoratedBox(
        decoration: TutorSurface.paper,
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CanvasHeader(
                title: name,
                onBack: () => Navigator.of(context).maybePop(),
                right: [
                  if (when != null) '${when.day}/${when.month}',
                  if (subject.isNotEmpty) subject,
                ].join(' · '),
                lead: (lead ?? '').isEmpty ? null : lead,
              ),
              if (s == null)
                Expanded(
                  child: Center(
                    child: _error == null
                        ? const CircularProgressIndicator(
                            color: TutorColors.ink,
                          )
                        : TextButton(
                            onPressed: _load,
                            style: TextButton.styleFrom(
                              foregroundColor: TutorColors.ink,
                            ),
                            child: const Text(
                              'Không tải được. Chạm để thử lại.',
                            ),
                          ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    TutorSurface.gutter,
                    16,
                    TutorSurface.gutter,
                    0,
                  ),
                  child: Container(
                    decoration: const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: Color(0x141F2A24)),
                      ),
                    ),
                    child: Row(
                      children: [
                        _TabPill(
                          label: 'Phân tích',
                          selected: _tab == 0,
                          onTap: () => _go(0),
                        ),
                        const SizedBox(width: 22),
                        _TabPill(
                          label: 'Tóm tắt buổi',
                          selected: _tab == 1,
                          onTap: () => _go(1),
                        ),
                        const SizedBox(width: 22),
                        _TabPill(
                          label: 'Báo cáo',
                          selected: _tab == 2,
                          onTap: () => _go(2),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    color: TutorColors.primary,
                    onRefresh: () => _load(refresh: true),
                    child: switch (_tab) {
                      0 => _AnalysisTab(
                        status: s,
                        name: name,
                        topiGen: _topiGen,
                        skillRowId: _rowId,
                        // The report tab counts the lines that still wait.
                        onReviewed: _load,
                      ),
                      1 => _MinutesTab(status: s),
                      _ => _ReportTab(
                        key: ValueKey('report-${s.recordingId}'),
                        status: s,
                        name: name,
                        onRetryAi: _retrying ? null : _retryAi,
                        onSent: _load,
                      ),
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Tab chữ V5.6: tab đang chọn chữ mực, gạch 2 px bên dưới.
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.only(top: 6, bottom: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? TutorColors.ink : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          style: TutorType.action(
            color: selected ? TutorColors.ink : const Color(0xFF8A8F89),
          ),
        ),
      ),
    ),
  );
}

// ── Mảnh dùng chung ──────────────────────────────────────────────────────────

/// Nhãn nhỏ thường (canvas `.lbl`).
Widget _lbl(String text, {Color color = TutorColors.ink3}) =>
    Text(text, style: TutorType.caption(color: color));

/// Tiêu đề nhóm Bricolage, tuỳ chọn nhãn "Gợi ý của Topi" bên phải.
class _SectionHead extends StatelessWidget {
  const _SectionHead(this.text, {this.ai = false});

  final String text;
  final bool ai;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Expanded(child: Text(text, style: TutorType.sectionTitle())),
        if (ai) const CanvasAiDraftTag(),
      ],
    ),
  );
}

/// Chip sage có biểu tượng ("Đã gửi qua Zalo").
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.text, this.icon, this.filled = false});

  final String text;
  final IconData? icon;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final fg = filled ? Colors.white : TutorColors.ink;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: filled ? TutorColors.ink : TutorColors.sage,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TutorType.caption(
                color: fg,
              ).copyWith(fontSize: 11.5, height: 1),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Báo cáo ──────────────────────────────────────────────────────────────────

/// The server cuts each Zalo row at 200 characters without a word (spec :724,
/// R17), so the app shows the limit and refuses to send above it.
const _zaloRowMax = 200;

/// Tab "Báo cáo": báo cáo cho phụ huynh. Đã duyệt/gửi: chỉ xem. Chờ duyệt hoặc AI
/// lỗi: sửa 3 ô và gửi ngay tại đây (Khanh, 2026-12-13).
class _ReportTab extends ConsumerStatefulWidget {
  const _ReportTab({
    required this.status,
    required this.name,
    required this.onSent,
    this.onRetryAi,
    super.key,
  });

  final AppRecordingStatusDto status;
  final String name;
  final Future<void> Function() onSent;

  /// null khi đang gửi lại; chỉ hiện nút khi AI lỗi mà bản ghi còn đoạn.
  final VoidCallback? onRetryAi;

  @override
  ConsumerState<_ReportTab> createState() => _ReportTabState();
}

class _ReportTabState extends ConsumerState<_ReportTab> {
  late final _content = TextEditingController(
    text: _pick(widget.status.zaloContent, widget.status.lessonContent) ?? '',
  );
  late final _homework = TextEditingController(
    text: _pick(widget.status.zaloHomework, widget.status.homework) ?? '',
  );
  late final _notes = TextEditingController(
    text: _pick(widget.status.zaloNotes, widget.status.tutorNotes) ?? '',
  );
  bool _sending = false;

  /// After 'Thử lại AI' the same state lives on: once the new draft is ready,
  /// put it in the fields unless the tutor has started writing.
  @override
  void didUpdateWidget(_ReportTab old) {
    super.didUpdateWidget(old);
    final s = widget.status;
    if (old.status.isAwaitingApproval || !s.isAwaitingApproval) return;
    if ([_content, _homework, _notes].any((c) => c.text.trim().isNotEmpty)) {
      return;
    }
    _content.text = _pick(s.zaloContent, s.lessonContent) ?? '';
    _homework.text = _pick(s.zaloHomework, s.homework) ?? '';
    _notes.text = _pick(s.zaloNotes, s.tutorNotes) ?? '';
  }

  @override
  void dispose() {
    _content.dispose();
    _homework.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final content = _content.text.trim();
    final messenger = ScaffoldMessenger.of(context);
    if (content.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Viết nội dung buổi học trước khi gửi.')),
      );
      return;
    }
    if ([
      _content,
      _homework,
      _notes,
    ].any((c) => c.text.trim().characters.length > _zaloRowMax)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Mỗi mục tối đa $_zaloRowMax ký tự.')),
      );
      return;
    }
    setState(() => _sending = true);
    try {
      final homework = _homework.text.trim();
      final notes = _notes.text.trim();
      await ref
          .read(appRecordingDatasourceProvider)
          .approve(
            widget.status.recordingId,
            lessonContent: content,
            homework: homework.isEmpty ? null : homework,
            tutorNotes: notes.isEmpty ? null : notes,
            zaloContent: content,
            zaloHomework: homework,
            zaloNotes: notes,
          );
      ref.invalidate(recorderPendingReviewsProvider);
      final sid = widget.status.studentId;
      if (sid != null) ref.invalidate(recorderStudentLessonsProvider(sid));
      messenger.showSnackBar(
        // Duyệt chưa chắc là đã gửi (tuần thử nghiệm, phụ huynh chưa liên kết Zalo):
        // khung trạng thái bên dưới nói rõ.
        const SnackBar(content: Text('Đã duyệt báo cáo.')),
      );
      await widget.onSent();
    } on Object catch (e) {
      final msg = e is DioException && e.response?.data is Map
          ? ((e.response!.data as Map)['message'] as String?)
          : null;
      messenger.showSnackBar(
        SnackBar(
          content: Text(msg ?? 'Chưa gửi được. Kiểm tra mạng rồi thử lại.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _field(String label, TextEditingController c, {int minLines = 2}) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _lbl(label),
            const SizedBox(height: 4),
            TextField(
              controller: c,
              minLines: minLines,
              maxLines: null,
              maxLength: _zaloRowMax,
              // Do not cut text: a red counter asks the tutor to shorten it.
              maxLengthEnforcement: MaxLengthEnforcement.none,
              style: TutorType.body(),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: TutorColors.bg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = widget.status;
    final (stLabel, stFilled, stIcon) = switch (s.status) {
      'sent' =>
        s.deliveryStatus == 'sent'
            ? ('Đã gửi phụ huynh', false, Icons.check_rounded)
            : ('Đã duyệt · chờ gửi Zalo', false, Icons.schedule_rounded),
      'awaiting_approval' => ('Chờ bạn duyệt', true, null),
      'failed' => ('AI lỗi', true, null),
      _ => ('AI đang viết báo cáo', false, null),
    };
    final processing = s.isAiRunning || s.status == 'processing';
    final failedEmpty = s.isFailed && (s.lessonContent ?? '').isEmpty;
    final editable = !s.isSent && (s.isAwaitingApproval || s.isFailed);
    final pending = s.skillsPending ?? 0;
    final sections = [
      ('Nội dung buổi học', _pick(s.zaloContent, s.lessonContent)),
      ('Bài về nhà', _pick(s.zaloHomework, s.homework)),
      ('Nhận xét', _pick(s.zaloNotes, s.tutorNotes)),
    ].where((e) => (e.$2 ?? '').trim().isNotEmpty).toList();

    final card = Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: TutorSurface.card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: _StatusChip(
                  text: stLabel,
                  icon: stIcon,
                  filled: stFilled,
                ),
              ),
              const Spacer(),
              if (!processing && !failedEmpty && (s.aiDrafted ?? true))
                const CanvasAiDraftTag(),
            ],
          ),
          if (processing && s.isAiSlow())
            const _Note(
              'AI đang chậm hơn bình thường: báo cáo chưa xong sau 30 phút. '
              'Bản ghi vẫn được giữ; TopTutor sẽ báo khi xong.',
            )
          else if (processing)
            const _Note(
              'AI đang viết báo cáo. $aiWaitText Màn này tự cập nhật.',
            )
          else if (editable) ...[
            if (failedEmpty)
              _Note(
                s.errorMessage ??
                    'AI chưa tạo được báo cáo từ bản ghi này. Bạn tự viết ở đây.',
              ),
            _field('Nội dung buổi học', _content, minLines: 3),
            _field('Bài về nhà', _homework),
            _field('Nhận xét', _notes, minLines: 3),
          ] else
            for (final (title, body) in sections) ...[
              const SizedBox(height: 12),
              _lbl(title),
              const SizedBox(height: 4),
              SelectableText(body!.trim(), style: TutorType.body()),
            ],
          if (s.approvedAt != null || s.isSent) _DeliveryState(status: s),
        ],
      ),
    );

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        TutorSurface.gutter,
        14,
        TutorSurface.gutter,
        40,
      ),
      children: [
        // Kỹ năng chỉ được tính khi gia sư bấm "Đúng" (2026-12-18); gửi báo
        // cáo không chốt các dòng.
        if (editable && !processing && pending > 0) ...[
          Text(
            'Còn $pending dòng chưa chốt. Kỹ năng Topi tìm thấy chỉ được tính '
            'khi bạn bấm "Đúng" ở tab Phân tích.',
            style: TutorType.rowSub(color: TutorColors.warning),
          ),
          const SizedBox(height: 12),
        ],
        card,
        if (s.isFailed && !s.isSent && s.partCount > 0 && s.canRetry) ...[
          const SizedBox(height: 14),
          CanvasCta(
            label: widget.onRetryAi == null
                ? 'Đang gửi lại cho AI…'
                : 'Thử lại AI',
            onPressed: widget.onRetryAi,
            secondary: true,
          ),
        ],
        if (editable && !processing) ...[
          const SizedBox(height: 14),
          CanvasCta(
            label: _sending ? 'Đang gửi…' : 'Gửi phụ huynh',
            onPressed: _sending ? null : () => unawaited(_send()),
          ),
        ],
      ],
    );
  }
}

/// Tab "Phân tích": Topi đọc buổi học. Mỗi phần tự ẩn khi chưa có dữ liệu.
class _AnalysisTab extends ConsumerWidget {
  const _AnalysisTab({
    required this.status,
    required this.name,
    this.topiGen = 0,
    this.skillRowId,
    this.onReviewed,
  });

  final AppRecordingStatusDto status;
  final String name;
  final int topiGen;
  final String? skillRowId;
  final VoidCallback? onReviewed;

  static Widget _icon(IconData icon, Color color) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Icon(icon, size: 17, color: color),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = status;
    final m = s.sessionMinutes;
    final processing = s.isAiRunning || s.status == 'processing';
    final strengths = m?.strengths ?? const [];
    final difficulties = m?.difficulties ?? const [];
    final teaching = m?.teachingNotes ?? const [];
    final flags = ref.watch(topiFlagsNowProvider);
    final topi = flags.any
        ? ref.watch(lessonTopiProvider(s.recordingId)).valueOrNull
        : null;
    final hasTopi =
        (flags.plan && !(topi?.plan?.isEmpty ?? true)) ||
        (flags.tips && !(topi?.tips?.isEmpty ?? true));
    // Nothing to show at all: say so instead of a blank tab.
    final empty =
        !hasTopi &&
        strengths.isEmpty &&
        difficulties.isEmpty &&
        teaching.isEmpty;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        TutorSurface.gutter,
        14,
        TutorSurface.gutter,
        40,
      ),
      children: [
        if (processing)
          const _Note('Topi đang đọc buổi học. Màn này tự cập nhật khi xong.'),
        if (strengths.isNotEmpty) ...[
          const _SectionHead('Em đang làm tốt', ai: true),
          for (final t in strengths)
            _ListItem(
              leading: _icon(
                Icons.check_circle_outline_rounded,
                TutorColors.ink,
              ),
              text: t,
            ),
          const SizedBox(height: 14),
        ],
        // Lỗ hổng em gặp và bạn đã dạy tốt gì (Khanh 2026-12-13); tự ẩn khi chưa có.
        _TopiGapsAndTips(lessonId: s.recordingId, difficulties: difficulties),
        // Lỗ hổng Topi đề xuất để bạn xác nhận đúng/không đúng; tự ẩn khi chưa có.
        TopiSkillReviewSection(
          key: ValueKey('skills-${s.recordingId}-$topiGen'),
          lessonId: s.recordingId,
          grade: s.grade,
          scrollToId: skillRowId,
          onReviewed: onReviewed,
        ),
        _NextLessonAdvice(lessonId: s.recordingId, teaching: teaching),
        // Kế hoạch buổi sau của Topi (kiểm tra đầu buổi, bài luyện); tự ẩn khi chưa có.
        TopiBeforeLessonEntry(
          args: BeforeLessonArgs(
            lessonId: s.recordingId,
            studentName: name,
            studentId: s.studentId,
          ),
          padding: const EdgeInsets.only(top: 20),
        ),
        if (!processing && empty)
          const _Note(
            'Topi chưa có phân tích chữ cho buổi này. Lỗ hổng và kế hoạch buổi sau '
            'hiện ở đây khi Topi đọc xong bản ghi.',
          ),
      ],
    );
  }
}

String _tipText(TopiTip t) =>
    t.ts == null ? t.text : '${reportClock(t.ts!)} · ${t.text}';

/// Tối đa 3 lúc em vướng, cách nhau ít nhất 1 phút: "26:34, 33:09".
String openGapTimes(List<int> seconds) {
  final out = <int>[];
  for (final s in [...seconds]..sort()) {
    if (out.length < 3 && (out.isEmpty || s - out.last >= 60)) out.add(s);
  }
  return out.map(reportClock).join(', ');
}

String openGapLine(List<int> seconds) =>
    'Em vướng ở ${openGapTimes(seconds)}. Topi chưa chắc vì sao, bạn hỏi em để xác định.';

/// "Buổi sau bạn nên": lời khuyên của Topi (try_next, talk_more) rồi ghi chú trong báo cáo.
class _NextLessonAdvice extends ConsumerWidget {
  const _NextLessonAdvice({required this.lessonId, required this.teaching});

  final String lessonId;
  final List<TeachingNoteDto> teaching;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tips = ref.watch(topiFlagsNowProvider).tips
        ? ref.watch(lessonTopiProvider(lessonId)).valueOrNull?.tips
        : null;
    final advice = [
      if (tips?.tryNext != null) tips!.tryNext!,
      if (tips?.talkMore != null) tips!.talkMore!,
    ];
    if (advice.isEmpty && teaching.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        _SectionHead('Buổi sau bạn nên', ai: advice.isNotEmpty),
        for (final t in advice)
          _ListItem(
            leading: _AnalysisTab._icon(
              Icons.lightbulb_outline_rounded,
              TutorColors.ink,
            ),
            text: _tipText(t),
          ),
        if (advice.isNotEmpty && teaching.isNotEmpty)
          const SizedBox(height: 14),
        for (final (i, n) in teaching.indexed)
          _TeachingNoteCard(note: n, sage: i == 0),
      ],
    );
  }
}

/// Lỗ hổng học sinh gặp (plan.gaps) và điều bạn đã dạy tốt (tips.did_well).
class _TopiGapsAndTips extends ConsumerWidget {
  const _TopiGapsAndTips({required this.lessonId, required this.difficulties});

  final String lessonId;

  /// Chỗ khó trong báo cáo: chỉ dùng khi buổi chưa có lỗ hổng của Topi, để không nói một ý hai lần
  /// (Khanh 2026-12-13: bỏ mục "Em cần cải thiện").
  final List<String> difficulties;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(topiFlagsNowProvider);
    final topi = flags.any
        ? ref.watch(lessonTopiProvider(lessonId)).valueOrNull
        : null;
    final gaps = flags.plan
        ? (topi?.plan?.gaps ?? const <TopiGap>[])
        : const <TopiGap>[];
    final tips = flags.tips ? topi?.tips : null;
    final good = [if (tips?.didWell != null) tips!.didWell!];
    if (gaps.isEmpty && good.isEmpty && difficulties.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (gaps.isEmpty && difficulties.isNotEmpty) ...[
          const _SectionHead('Lỗ hổng em gặp', ai: true),
          for (final t in difficulties)
            _ListItem(
              leading: _AnalysisTab._icon(
                Icons.report_gmailerrorred_rounded,
                TutorColors.ink,
              ),
              text: t,
            ),
          const SizedBox(height: 14),
        ],
        if (gaps.isNotEmpty) ...[
          const _SectionHead('Lỗ hổng em gặp', ai: true),
          for (final g in gaps)
            _ListItem(
              leading: _AnalysisTab._icon(
                g.nameOpen
                    ? Icons.help_outline_rounded
                    : Icons.report_gmailerrorred_rounded,
                TutorColors.ink,
              ),
              text: [
                if (g.title != null) g.title!,
                if (g.wrong != null) g.wrong!,
                // S39 (Khanh 2026-12-13): chưa chắc tên thì chỉ chỗ để bạn nghe lại và tự xác định.
                if (g.nameOpen && g.moments.isNotEmpty) openGapLine(g.moments),
                if ((g.seenInLessons ?? 0) > 1)
                  'Đã gặp ${g.seenInLessons} buổi.',
              ].join('\n'),
            ),
          if (topi?.plan?.readShort ?? false)
            _Note(
              'Topi chỉ đọc được ${topi!.plan!.runsRead}/${topi.plan!.runsAsked} '
              'lần, nên kết quả buổi này kém chắc hơn.',
            ),
          const SizedBox(height: 14),
        ],
        if (good.isNotEmpty) ...[
          const _SectionHead('Hôm nay bạn dạy tốt', ai: true),
          for (final t in good)
            _ListItem(
              leading: _AnalysisTab._icon(
                Icons.thumb_up_alt_outlined,
                TutorColors.ink,
              ),
              text: _tipText(t),
            ),
          const SizedBox(height: 14),
        ],
      ],
    );
  }
}

/// "Bài đã làm": hiện 2 bài, bấm để mở hết.
class _ExerciseList extends StatefulWidget {
  const _ExerciseList({required this.exercises});

  final List<MinutesExerciseDto> exercises;

  @override
  State<_ExerciseList> createState() => _ExerciseListState();
}

class _ExerciseListState extends State<_ExerciseList> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final ex = widget.exercises;
    final shown = _all ? ex : ex.take(2).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHead('Bài đã làm · ${ex.length} bài', ai: true),
        for (final (i, e) in shown.indexed)
          _ExerciseRow(exercise: e, first: i == 0),
        if (ex.length > 2)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _all = !_all),
              child: Text(
                _all ? 'Thu gọn ▴' : 'Xem thêm ${ex.length - 2} bài ▾',
              ),
            ),
          ),
      ],
    );
  }
}

/// Khối thu gọn được (mặc định đóng).
class _Collapsible extends StatefulWidget {
  const _Collapsible({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  State<_Collapsible> createState() => _CollapsibleState();
}

class _CollapsibleState extends State<_Collapsible> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      InkWell(
        onTap: () => setState(() => _open = !_open),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Expanded(
                child: Text(widget.title, style: TutorType.sectionTitle()),
              ),
              Icon(
                _open
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
              ),
            ],
          ),
        ),
      ),
      if (_open) widget.child,
    ],
  );
}

/// Mục phụ huynh nhận: tin Zalo đã duyệt; buổi cũ chưa có thì dùng bản dài.
String? _pick(String? zalo, String? long) =>
    (zalo ?? '').trim().isNotEmpty ? zalo : long;

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(text, style: TutorType.rowSub()),
  );
}

/// Trạng thái gửi báo cáo qua Zalo — dòng nhỏ cuối thẻ báo cáo.
class _DeliveryState extends StatelessWidget {
  const _DeliveryState({required this.status});

  final AppRecordingStatusDto status;

  @override
  Widget build(BuildContext context) {
    final s = status;
    final v = switch (s.deliveryStatus) {
      'sent' => (
        Icons.check_circle_outline_rounded,
        'Đã gửi qua Zalo',
        TutorColors.ink3,
      ),
      'failed' => (
        Icons.error_outline_rounded,
        '${(s.deliveryError ?? '').trim().isNotEmpty ? s.deliveryError!.trim() : 'Chưa gửi được qua Zalo.'}'
            ' Hãy kiểm tra lại số điện thoại phụ huynh.',
        TutorColors.danger,
      ),
      'pending' when s.deliveryChannel != 'booking' => (
        Icons.schedule_rounded,
        // Máy chủ nói vì sao chưa gửi (vd. tuần thử nghiệm không gửi phụ huynh).
        (s.deliveryError ?? '').trim().isNotEmpty
            ? s.deliveryError!.trim()
            : 'Đang chờ gửi qua Zalo',
        TutorColors.ink3,
      ),
      _ => null,
    };
    if (v == null) return const SizedBox.shrink();
    final (icon, text, color) = v;
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(border: Border(top: TutorSurface.rule)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TutorType.rowSub(color: color)),
          ),
        ],
      ),
    );
  }
}

/// Hàng bài đã làm: biểu tượng kết quả, dạng bài (+ ghi chú), kết quả bên phải.
class _ExerciseRow extends StatelessWidget {
  const _ExerciseRow({required this.exercise, this.first = false});

  final MinutesExerciseDto exercise;
  final bool first;

  IconData get _icon => switch (exercise.result) {
    'Tự làm đúng' => Icons.check_circle_rounded,
    'Đúng sau khi được gợi ý' => Icons.adjust_rounded,
    'Làm sai' => Icons.cancel_outlined,
    _ => Icons.radio_button_unchecked_rounded,
  };

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 13),
    decoration: BoxDecoration(
      border: Border(
        top: first
            ? BorderSide.none
            : const BorderSide(color: Color(0x0F1F2A24)),
      ),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            _icon,
            size: 18,
            color: exercise.result == 'Làm sai'
                ? TutorColors.ink3
                : TutorColors.ink,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(exercise.type, style: TutorType.body()),
              if (exercise.note != null)
                Text(exercise.note!, style: TutorType.rowSub()),
            ],
          ),
        ),
        if (exercise.result != null) ...[
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                exercise.result!,
                textAlign: TextAlign.right,
                style: TutorType.caption(color: TutorColors.ink3),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

// ── Tóm tắt buổi ─────────────────────────────────────────────────────────────

/// Ô bài về nhà gửi phụ huynh có thể là câu báo "không có bài". Câu đó không phải điều đã chốt,
/// nên tab của gia sư không hiện (Khanh 2026-12-13).
@visibleForTesting
bool namesHomework(String homework) =>
    homework.isNotEmpty &&
    !RegExp(
      r'^(Bản ghi chưa ghi nhận|Không có bài|Không có\.?$)',
      caseSensitive: false,
    ).hasMatch(homework);

class _MinutesTab extends StatelessWidget {
  const _MinutesTab({required this.status});

  final AppRecordingStatusDto status;

  static const _bullet = Padding(
    padding: EdgeInsets.only(top: 8),
    child: SizedBox(
      width: 5,
      height: 5,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: TutorColors.ink,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );

  static Widget _icon(IconData icon, Color color) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Icon(icon, size: 17, color: color),
  );

  @override
  Widget build(BuildContext context) {
    final m = status.sessionMinutes;
    final processing = status.isAiRunning || status.status == 'processing';
    final summary = (m?.summary ?? '').trim();
    final homework = (_pick(status.zaloHomework, status.homework) ?? '').trim();
    final hasHomework = namesHomework(homework);
    // "Bài đã làm" nằm ở tab Báo cáo (board V56-LessonDetail).
    final empty =
        m == null ||
        (summary.isEmpty &&
            m.sections.isEmpty &&
            m.usefulNotes.isEmpty &&
            m.keyPoints.isEmpty &&
            m.followUps.isEmpty &&
            m.tutorComments.isEmpty &&
            m.decisions.isEmpty &&
            homework.isEmpty);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        TutorSurface.gutter,
        14,
        TutorSurface.gutter,
        40,
      ),
      children: [
        // Số liệu đo từ bản ghi (chỉ gia sư thấy) — tự ẩn khi chưa có.
        LessonInsightsCard(
          lessonId: status.recordingId,
          padding: const EdgeInsets.only(bottom: 14),
        ),
        if (empty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: TutorSurface.card(),
            child: Text(
              processing
                  ? 'AI đang tóm tắt buổi học. $aiWaitText Màn này tự cập nhật.'
                  : (m?.exercises.isNotEmpty ?? false)
                  ? 'Chưa có tóm tắt buổi cho bản ghi này.'
                  : 'Chưa có tóm tắt buổi cho bản ghi này.',
              style: TutorType.rowSub(),
            ),
          )
        else ...[
          if (summary.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              decoration: TutorSurface.card(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: _lbl('Tóm tắt')),
                      const CanvasAiDraftTag(),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SelectableText(summary, style: TutorType.body()),
                ],
              ),
            ),
            const SizedBox(height: 22),
          ],
          if (m.sections.isNotEmpty) ...[
            const _SectionHead('Nội dung buổi học', ai: true),
            for (final (i, s) in m.sections.indexed) ...[
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 6),
                child: Text(
                  '${i + 1}. ${s.title ?? ''}',
                  style: TutorType.rowTitle().copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (final d in s.details) _ListItem(leading: _bullet, text: d),
              const SizedBox(height: 6),
            ],
            const SizedBox(height: 14),
          ],
          if (m.tutorComments.isNotEmpty) ...[
            const _SectionHead('Bạn đã góp ý', ai: true),
            for (final c in m.tutorComments)
              _ListItem(
                leading: _icon(
                  Icons.record_voice_over_outlined,
                  TutorColors.ink,
                ),
                text: c,
              ),
            const SizedBox(height: 14),
          ],
          if (m.usefulNotes.isNotEmpty) ...[
            const _SectionHead('Thông tin hữu ích', ai: true),
            for (final u in m.usefulNotes)
              _ListItem(
                leading: _icon(
                  Icons.lightbulb_outline_rounded,
                  TutorColors.ink,
                ),
                text: u,
              ),
            const SizedBox(height: 14),
          ],
          if (m.keyPoints.isNotEmpty) ...[
            const _SectionHead('Ý chính', ai: true),
            for (final k in m.keyPoints) _ListItem(leading: _bullet, text: k),
            const SizedBox(height: 14),
          ],
          if (m.decisions.isNotEmpty ||
              m.followUps.isNotEmpty ||
              hasHomework) ...[
            const _SectionHead('Đã chốt', ai: true),
            for (final dd in m.decisions)
              _ListItem(
                leading: _icon(Icons.check_rounded, TutorColors.ink),
                text: dd,
              ),
            if (hasHomework && m.decisions.isEmpty)
              _ListItem(
                leading: _icon(Icons.menu_book_outlined, TutorColors.ink3),
                text: 'Bài về nhà: $homework',
              ),
            for (final f in m.followUps)
              _ListItem(
                leading: _icon(
                  Icons.check_box_outline_blank_rounded,
                  TutorColors.ink3,
                ),
                text: f,
              ),
          ],
        ],
      ],
    );
  }
}

/// Gợi ý cách dạy (board V56-Feedback): thẻ có bóng đèn + "Gợi ý của Topi"; thẻ đầu
/// là sage nổi ("thử lần sau").
class _TeachingNoteCard extends StatelessWidget {
  const _TeachingNoteCard({required this.note, this.sage = false});

  final TeachingNoteDto note;
  final bool sage;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
    decoration: sage ? TutorSurface.sage() : TutorSurface.card(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.lightbulb_outline_rounded,
              size: 16,
              color: TutorColors.ink,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _lbl(
                'Gợi ý',
                color: sage ? TutorColors.ink : TutorColors.ink3,
              ),
            ),
            CanvasAiDraftTag(onSage: sage),
          ],
        ),
        const SizedBox(height: 8),
        Text(note.content, style: TutorType.body()),
        if (note.example != null) ...[
          const SizedBox(height: 6),
          Text(
            note.example!,
            style: TutorType.rowSub().copyWith(fontStyle: FontStyle.italic),
          ),
        ],
      ],
    ),
  );
}

class _ListItem extends StatelessWidget {
  const _ListItem({required this.leading, required this.text});

  final Widget leading;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 22,
          child: Align(alignment: Alignment.topLeft, child: leading),
        ),
        const SizedBox(width: 4),
        Expanded(child: Text(text, style: TutorType.body())),
      ],
    ),
  );
}
