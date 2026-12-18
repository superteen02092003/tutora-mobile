import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/datasources/recorder_datasource.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/services/import_keep_alive.dart';
import 'package:tutora/features/tutor/data/services/recording_import.dart';
import 'package:tutora/features/tutor/presentation/providers/lesson_recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/topi_before_lesson_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_report_review_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_student_detail_screen.dart';
import 'package:tutora/features/tutor/presentation/widgets/import_recording_widgets.dart';

/// "Nhập file ghi âm" trên màn chuẩn bị (handoff 2026-12-10): gia sư chọn một
/// hoặc nhiều file của một buổi đã ghi bằng máy khác. App cắt file thành mẩu
/// 16 MB vì kho không nhận file quá 50 MB (xem [ImportUpload]); bước chép lời
/// và báo cáo chạy như cũ. Chỉ nhận m4a/mp4: kho ký URL với `audio/mp4`. Việc
/// tải chạy tiếp khi gia sư rời app (xem [ImportKeepAlive]).
Future<void> importRecordingFromPrep(
  BuildContext context,
  WidgetRef ref,
  BeforeLessonArgs args,
) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String m) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  if (ref.read(lessonRecordingProvider).isRecording) {
    say('Đang có buổi ghi âm. Kết thúc buổi đó trước khi nhập file.');
    return;
  }
  final id = args.studentId;
  RecorderStudentDto? student;
  if (id != null) {
    final students = await ref.read(recorderStudentsProvider.future);
    for (final s in students) {
      if (s.studentId == id) student = s;
    }
  }
  if (!context.mounted) return;
  if (student == null) {
    say('Mở hồ sơ học sinh rồi nhập file từ đó.');
    return;
  }
  await importRecordingForStudent(context, ref, student);
}

/// "Nhập file ghi âm" cho một học sinh (màn hồ sơ học sinh và màn chuẩn bị).
Future<void> importRecordingForStudent(
  BuildContext context,
  WidgetRef ref,
  RecorderStudentDto student,
) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String m) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));
  if (ref.read(lessonRecordingProvider).isRecording) {
    say('Đang có buổi ghi âm. Kết thúc buổi đó trước khi nhập file.');
    return;
  }

  final consented = await ensureRecordingConsent(context, ref, student);
  if (consented == null || !context.mounted) return;

  // Việc tải chạy tiếp khi gia sư rời app, có thông báo tiến độ (Android).
  final notices = ref.read(importNoticesProvider);
  _openImports++;
  ImportUpload? upload;
  ImportKeepAlive? keepAlive;
  Future<void>? running;
  try {
    await _pickAndUpload(context, ref, consented, say, notices, (u) {
      upload = u;
      keepAlive = ImportKeepAlive(u, notices)..start();
      return running = u.run();
    });
  } finally {
    // Dừng hẳn việc tải rồi mới xoá file đang đọc.
    upload?.cancel();
    await running;
    await keepAlive?.dispose();
    _openImports--;
    await clearPickedFiles();
  }
}

/// Số lần nhập đang mở: lần nhập trước còn dừng tải thì không xoá file của lần
/// sau.
int _openImports = 0;

/// Xoá bản sao các file đã chọn mà bộ chọn file để lại trong máy (bản ghi của
/// học sinh). Cũng chạy khi mở app, cho lần nhập bị tắt giữa chừng. Chỉ lần nhập
/// này dùng bộ chọn file. iOS xoá cả thư mục tạm: app không để gì khác ở đó.
Future<void> clearPickedFiles() async {
  if (_openImports > 0) return;
  try {
    await FilePicker.clearTemporaryFiles();
  } on Object catch (e) {
    // Máy tính không có bản sao nào, và báo là chưa hỗ trợ.
    debugPrint('[import] picked files not cleared: ${e.runtimeType}');
  }
}

Future<void> _pickAndUpload(
  BuildContext context,
  WidgetRef ref,
  RecorderStudentDto consented,
  void Function(String) say,
  ImportNotices notices,
  Future<void> Function(ImportUpload) run,
) async {
  // Android lọc theo kiểu MIME: đuôi m4a thành audio/mpeg, còn file ghi âm thật là audio/mp4 nên bị
  // mờ, không chọn được (2026-12-13). Hiện mọi file; mp4Info bên dưới loại file sai.
  final picked = Platform.isAndroid
      ? await FilePicker.pickFiles(
          dialogTitle: 'Chọn file ghi âm buổi học',
          allowMultiple: true,
        )
      : await FilePicker.pickFiles(
          dialogTitle: 'Chọn file ghi âm buổi học',
          allowMultiple: true,
          type: FileType.custom,
          allowedExtensions: const ['m4a', 'mp4'],
        );
  if (picked == null || picked.files.isEmpty || !context.mounted) return;

  var files = <ImportFile>[];
  for (final p in picked.files) {
    final file = await readImportFile(p.name, p.path);
    if (!context.mounted) return;
    if (file == null) {
      // "The file … cannot be read. Choose an m4a or mp4 file."
      say('Không đọc được file "${p.name}". Chọn file m4a hoặc mp4.');
      return;
    }
    files.add(file);
  }
  if (files.length > 1) {
    final ordered = await showImportOrderSheet(context, files);
    if (ordered == null || !context.mounted) return;
    files = ordered;
  } else {
    final problem = importProblem(files);
    if (problem != null) {
      say(problem);
      return;
    }
  }

  // Buổi thật của file: file nhập thường là buổi đã qua, nên hỏi gia sư. Không hỏi thì buổi
  // mang ngày nhập, và app với Topi gọi cùng một buổi bằng hai ngày (2026-12-12). Ngày của file
  // không đủ: file lưu 01:21 ngày 9/12 là buổi 19:00 ngày 8/12. Nên gợi ý trước các buổi trong
  // lịch chưa có ghi âm (quyết định 2026-12-18), và "Chọn ngày khác" để gia sư tự nhập ngày.
  final now = DateTime.now();
  final suggestions = importLessonSuggestions(
    await _lessonsOf(ref, consented.studentId, now),
    now,
  );
  if (!context.mounted) return;
  final pick = suggestions.isEmpty
      ? (lesson: null)
      : await showImportLessonSheet(context, suggestions, now);
  if (pick == null || !context.mounted) return;
  final DateTime recordedAt;
  final lesson = pick.lesson;
  if (lesson != null) {
    recordedAt = importRecordedAt(lesson, now);
  } else {
    // Gợi ý lúc ghi viết trong file. Giờ của file trên Android là lúc bộ chọn chép file, nên chỉ
    // dùng khi không có.
    final earliest = now.subtract(const Duration(days: importMaxAgeDays));
    var made = files.first.created ?? File(files.first.path).lastModifiedSync();
    if (made.isAfter(now) || made.isBefore(earliest)) made = now;
    final day = await showDatePicker(
      context: context,
      helpText: 'Buổi học ngày nào?',
      initialDate: made,
      firstDate: earliest,
      lastDate: now,
    );
    if (day == null || !context.mounted) return;
    recordedAt = importStart(day, made, consented.schedule);
  }

  // Hỏi trước khi tải, để hộp thoại chỉ hứa điều máy làm được.
  final showsNotice = await notices.askToShow();
  if (!context.mounted) return;

  final router = GoRouter.of(context);
  // Việc tải nằm ngoài hộp thoại: vẽ lại hộp thoại không làm mất chỗ đang tải.
  final upload = ImportUpload(
    api: ref.read(appRecordingDatasourceProvider),
    studentId: consented.studentId,
    files: files,
    recordedAt: recordedAt.isAfter(now) ? now : recordedAt,
  );
  unawaited(run(upload));
  final status = await showImportProgress(
    context,
    upload,
    keepsRunning: notices.keepsRunning,
    showsNotice: showsNotice,
  );
  if (status == null) {
    // Gia sư huỷ, hoặc hộp thoại bị đóng vì hết phiên: ngừng tải. Server tự dọn
    // các mẩu đã lên, trừ khi lệnh chốt đã tới nơi.
    upload.cancel();
    if (upload.mayBeSaved) {
      if (context.mounted) {
        ref
          ..invalidate(recorderPendingReviewsProvider)
          ..invalidate(recorderStudentLessonsProvider(consented.studentId));
      }
      say(importMaybeSavedMessage);
    }
    return;
  }
  if (context.mounted) ref.invalidate(recorderPendingReviewsProvider);
  unawaited(
    router.push(
      AppRoutes.tutorReportReview,
      extra: ReportReviewArgs(
        recordingId: status.recordingId,
        studentName: consented.fullName,
        subtitle: consented.subject ?? '',
      ),
    ),
  );
}

/// Các buổi của học sinh trong khoảng server còn nhận file; rỗng khi không tải
/// được (khi đó gia sư tự nhập ngày).
Future<List<RecorderLessonDto>> _lessonsOf(
  WidgetRef ref,
  String studentId,
  DateTime now,
) async {
  try {
    return await ref
        .read(recorderDatasourceProvider)
        .lessons(
          studentId: studentId,
          from: now.subtract(const Duration(days: importMaxAgeDays + 1)),
          to: now.add(const Duration(days: 1)),
        );
  } on Object catch (e) {
    debugPrint('[import] lessons not loaded: ${e.runtimeType}');
    return const [];
  }
}

/// Đọc cỡ và độ dài của một file đã chọn; null khi không phải m4a/mp4 đọc được.
@visibleForTesting
Future<ImportFile?> readImportFile(String name, String? path) async {
  if (path == null) return null;
  try {
    final file = File(path);
    final info = await mp4Info(file);
    if (info == null) return null;
    return ImportFile(
      name: name,
      path: path,
      bytes: await file.length(),
      seconds: info.seconds,
      created: info.created,
    );
  } on Object catch (e) {
    // File hỏng (hộp sai kích thước) hoặc không mở được. Không ghi tên file.
    debugPrint('[import] cannot read a picked file: ${e.runtimeType}');
    return null;
  }
}

/// Độ dài (giây) và lúc ghi của file MP4/M4A, đọc từ hộp `mvhd` trong hộp `moov`; null
/// khi không đọc được. Đi theo các hộp cấp trên cùng (ftyp, mdat, moov...) chứ
/// không dò chuỗi "mvhd" trong cả file: dữ liệu âm thanh có thể tình cờ chứa 4
/// byte đó (file buổi 04/12: một chỗ như vậy cho ra 2 giây thay vì 97 phút).
Future<({int seconds, DateTime? created})?> mp4Info(File file) async {
  final raf = await file.open();
  try {
    final length = await raf.length();
    var pos = 0;
    while (pos + 8 <= length) {
      await raf.setPosition(pos);
      final h = ByteData.sublistView(await raf.read(16));
      if (h.lengthInBytes < 8) return null;
      var size = h.getUint32(0);
      final type = String.fromCharCodes([
        h.getUint8(4),
        h.getUint8(5),
        h.getUint8(6),
        h.getUint8(7),
      ]);
      var header = 8;
      if (size == 1) {
        if (h.lengthInBytes < 16) return null;
        size = h.getUint64(8);
        header = 16;
      } else if (size == 0) {
        size = length - pos;
      }
      if (size < header) return null;
      if (type == 'moov') {
        await raf.setPosition(pos + header);
        final moov = await raf.read(size - header);
        return _mvhd(moov);
      }
      pos += size;
    }
    return null;
  } finally {
    await raf.close();
  }
}

/// `mvhd` trong nội dung hộp `moov` (hộp con, đi theo kích thước từng hộp).
({int seconds, DateTime? created})? _mvhd(Uint8List moov) {
  final data = ByteData.sublistView(moov);
  var i = 0;
  while (i + 8 <= moov.length) {
    final size = data.getUint32(i);
    final type = String.fromCharCodes(moov.sublist(i + 4, i + 8));
    if (size < 8) return null;
    if (type == 'mvhd' && i + 32 <= moov.length) {
      final version = moov[i + 8];
      final int scale;
      final int duration;
      final int created;
      if (version == 1) {
        created = data.getUint64(i + 12);
        scale = data.getUint32(i + 28);
        duration = data.getUint64(i + 32);
      } else {
        created = data.getUint32(i + 12);
        scale = data.getUint32(i + 20);
        duration = data.getUint32(i + 24);
      }
      if (scale == 0) return null;
      return (
        seconds: (duration / scale).round(),
        created: _mp4Time(created),
      );
    }
    i += size;
  }
  return null;
}

/// Giờ trong file MP4: số giây từ 1/1/1904 (UTC). Nhiều máy để 0 hoặc số vô lý:
/// chỉ nhận từ năm 2015 trở đi; người gọi bỏ giờ ở tương lai.
DateTime? _mp4Time(int seconds) {
  if (seconds <= 0 || seconds > 0xFFFFFFFF) return null;
  final at = DateTime.utc(1904).add(Duration(seconds: seconds));
  return at.year < 2015 ? null : at.toLocal();
}
