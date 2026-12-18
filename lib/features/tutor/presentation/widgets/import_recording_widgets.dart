import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tutora/core/constants/tutor_colors.dart';
import 'package:tutora/core/theme/tutor_design.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/services/recording_import.dart';
import 'package:tutora/features/tutor/presentation/widgets/canvas_ui.dart';

/// "1 giờ 05 phút", "45 phút", "30 giây".
String _length(int seconds) {
  if (seconds < 60) return '$seconds giây';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '$minutes phút';
  return '${minutes ~/ 60} giờ ${(minutes % 60).toString().padLeft(2, '0')} phút';
}

/// Hỏi thứ tự các file của một buổi. Trả về các file theo thứ tự gia sư chọn,
/// null khi gia sư đóng sheet.
Future<List<ImportFile>?> showImportOrderSheet(
  BuildContext context,
  List<ImportFile> files,
) => showModalBottomSheet<List<ImportFile>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  backgroundColor: TutorColors.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(TutorSurface.radius),
    ),
  ),
  builder: (_) => ImportOrderSheet(files: files),
);

class ImportOrderSheet extends StatefulWidget {
  const ImportOrderSheet({required this.files, super.key});

  final List<ImportFile> files;

  @override
  State<ImportOrderSheet> createState() => _ImportOrderSheetState();
}

class _ImportOrderSheetState extends State<ImportOrderSheet> {
  late final List<ImportFile> _files = [...widget.files]
    ..sort((a, b) => compareNaturally(a.name, b.name));

  void _move(int from, int to) => setState(() {
    final f = _files.removeAt(from);
    // `to` tính cả mục đang kéo.
    _files.insert(to > from ? to - 1 : to, f);
  });

  @override
  Widget build(BuildContext context) {
    final problem = importProblem(_files);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        TutorSurface.gutter,
        0,
        TutorSurface.gutter,
        // useSafeArea của sheet không tính cạnh dưới: nút đè lên thanh điều
        // hướng của máy.
        20 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // "Put the files in order"
          Text('Xếp thứ tự các file', style: TutorType.sectionTitle()),
          const SizedBox(height: 6),
          Text(
            // "These files are the parts of ONE lesson. Drag to put them in the
            // order they were recorded."
            'Các file này là các phần của MỘT buổi học. Kéo để xếp theo thứ tự '
            'đã ghi.',
            style: TutorType.rowSub(),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: ReorderableListView.builder(
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              itemCount: _files.length,
              // CI dùng Flutter 3.38.9, chưa có onReorderItem; không đặt
              // "ignore" vì bản đó coi là thừa.
              onReorder: _move,
              itemBuilder: (context, i) => _row(i),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            // "Total: N files · length"
            'Tổng: ${_files.length} file · '
            '${_length(importTotalSeconds(_files))}',
            key: const Key('import-total'),
            style: TutorType.rowTitle(),
          ),
          if (problem != null) ...[
            const SizedBox(height: 6),
            Text(problem, style: TutorType.rowSub(color: TutorColors.danger)),
          ],
          const SizedBox(height: 14),
          CanvasCta(
            label: 'Tiếp tục', // "Continue"
            onPressed: problem == null
                ? () => Navigator.of(context).pop(_files)
                : null,
          ),
        ],
      ),
    );
  }

  Widget _row(int i) {
    final f = _files[i];
    return Material(
      key: ObjectKey(f),
      color: TutorColors.surface,
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: i,
            child: const SizedBox(
              width: 44,
              height: 56,
              child: Icon(
                Icons.drag_handle_rounded,
                color: TutorColors.ink3,
                semanticLabel: 'Kéo để đổi thứ tự', // "Drag to reorder"
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i + 1}. ${f.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TutorType.rowTitle(),
                ),
                Text(_length(f.seconds), style: TutorType.rowSub()),
              ],
            ),
          ),
          if (_files.length > 1)
            IconButton(
              tooltip: 'Bỏ file này', // "Remove this file"
              onPressed: () => setState(() => _files.removeAt(i)),
              icon: const Icon(Icons.close_rounded, color: TutorColors.ink3),
            ),
        ],
      ),
    );
  }
}

/// Gia sư chọn ở sheet buổi học: một buổi gợi ý, hoặc tự nhập ngày khi
/// `lesson` là null.
typedef ImportLessonPick = ({RecorderLessonDto? lesson});

/// Hỏi file nhập là của buổi nào (quyết định 2026-12-18): các buổi gợi ý
/// ([importLessonSuggestions]) hoặc "Chọn ngày khác". Null khi gia sư đóng sheet.
Future<ImportLessonPick?> showImportLessonSheet(
  BuildContext context,
  List<RecorderLessonDto> suggestions,
  DateTime now,
) => showModalBottomSheet<ImportLessonPick>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  backgroundColor: TutorColors.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(TutorSurface.radius),
    ),
  ),
  builder: (_) => ImportLessonSheet(suggestions: suggestions, now: now),
);

class ImportLessonSheet extends StatelessWidget {
  const ImportLessonSheet({
    required this.suggestions,
    required this.now,
    super.key,
  });

  final List<RecorderLessonDto> suggestions;
  final DateTime now;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      TutorSurface.gutter,
      0,
      TutorSurface.gutter,
      20 + MediaQuery.viewPaddingOf(context).bottom,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // "Which lesson is this file from?"
        Text('File này của buổi nào?', style: TutorType.sectionTitle()),
        const SizedBox(height: 6),
        Text(
          // "Lessons on the schedule that have no recording yet."
          'Các buổi trong lịch chưa có ghi âm:',
          style: TutorType.rowSub(),
        ),
        const SizedBox(height: 8),
        for (final l in suggestions)
          CanvasRow(
            onTap: () => Navigator.of(context).pop((lesson: l)),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    importLessonLabel(l, now),
                    style: TutorType.rowTitle(),
                  ),
                ),
                const CanvasChevron(),
              ],
            ),
          ),
        const SizedBox(height: 14),
        CanvasCta(
          label: 'Chọn ngày khác', // "Choose another day"
          secondary: true,
          onPressed: () => Navigator.of(context).pop((lesson: null)),
        ),
      ],
    ),
  );
}

/// Hộp thoại theo dõi [upload]. Trả về buổi đã nhập, null khi gia sư huỷ.
/// [keepsRunning]: việc tải chạy tiếp khi gia sư rời app; [showsNotice]: tiến độ
/// hiện ở thanh thông báo (gia sư cho quyền thông báo).
Future<AppRecordingStatusDto?> showImportProgress(
  BuildContext context,
  ImportUpload upload, {
  bool keepsRunning = false,
  bool showsNotice = true,
}) => showDialog<AppRecordingStatusDto>(
  context: context,
  barrierDismissible: false,
  builder: (_) => ImportProgressDialog(
    upload: upload,
    keepsRunning: keepsRunning,
    showsNotice: showsNotice,
  ),
);

class ImportProgressDialog extends StatefulWidget {
  const ImportProgressDialog({
    required this.upload,
    this.keepsRunning = false,
    this.showsNotice = true,
    super.key,
  });

  final ImportUpload upload;
  final bool keepsRunning;
  final bool showsNotice;

  @override
  State<ImportProgressDialog> createState() => _ImportProgressDialogState();
}

class _ImportProgressDialogState extends State<ImportProgressDialog> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.upload.addListener(_closeWhenDone);
    WidgetsBinding.instance.addPostFrameCallback((_) => _closeWhenDone());
  }

  @override
  void dispose() {
    widget.upload.removeListener(_closeWhenDone);
    super.dispose();
  }

  void _closeWhenDone() {
    if (widget.upload.phase == ImportPhase.done) _close(widget.upload.status);
  }

  void _close([AppRecordingStatusDto? status]) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(status);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: ListenableBuilder(
      listenable: widget.upload,
      builder: (context, _) {
        final u = widget.upload;
        final failed = u.phase == ImportPhase.failed;
        return AlertDialog(
          content: failed ? Text(u.error ?? '') : _progress(u),
          actions: [
            if (u.canCancel || failed)
              TextButton(
                onPressed: _close,
                // "Cancel" / "Close": buổi có thể đã lưu thì không huỷ được.
                child: Text(
                  failed && (!u.canRetry || u.mayBeSaved) ? 'Đóng' : 'Huỷ',
                ),
              ),
            if (failed && u.canRetry)
              TextButton(
                onPressed: () => unawaited(u.run()),
                child: const Text('Thử lại'), // "Try again"
              ),
          ],
        );
      },
    ),
  );

  Widget _progress(ImportUpload u) {
    final finishing = u.phase == ImportPhase.finishing;
    // Đường cũ gửi cả file một lần, không biết phần trăm.
    final value = finishing || !u.canCancel ? null : u.percent / 100;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          finishing
              ? 'Đang lưu buổi học…' // "Saving the lesson…"
              : value == null
              ? 'Đang tải file ghi âm lên…' // "Uploading the recording…"
              : 'Đang tải file ghi âm lên… ${u.percent}%',
        ),
        const SizedBox(height: 14),
        LinearProgressIndicator(value: value),
        const SizedBox(height: 14),
        Text(
          widget.keepsRunning
              // "You can leave the app: the upload goes on, its progress is in
              // the notifications."
              ? widget.showsNotice
                    ? 'Bạn có thể rời app: việc tải vẫn chạy, tiến độ hiện ở '
                          'thanh thông báo.'
                    // "You can leave the app: the upload goes on."
                    : 'Bạn có thể rời app: việc tải vẫn chạy.'
              // "Keep the app open until this is done."
              : 'Giữ app mở tới khi xong.',
          style: TutorType.rowSub(),
        ),
      ],
    );
  }
}
