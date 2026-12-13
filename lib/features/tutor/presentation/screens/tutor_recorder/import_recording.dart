import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/presentation/providers/lesson_recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/topi_before_lesson_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_report_review_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_student_detail_screen.dart';

/// "Nhập file ghi âm" trên màn chuẩn bị (handoff 2026-12-10): gia sư chọn một
/// file đã ghi bằng máy khác, file đi đúng đường của một bản ghi trong app
/// (mở bản ghi → tải lên một đoạn → chốt), nên bước chép lời và báo cáo chạy
/// như cũ. Chỉ nhận m4a/mp4: kho ký URL với `audio/mp4`.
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

  // Android lọc theo kiểu MIME: đuôi m4a thành audio/mpeg, còn file ghi âm thật là audio/mp4 nên bị
  // mờ, không chọn được (2026-12-13). Hiện mọi file; mp4DurationSeconds bên dưới loại file sai.
  final picked = Platform.isAndroid
      ? await FilePicker.pickFiles(dialogTitle: 'Chọn file ghi âm buổi học')
      : await FilePicker.pickFiles(
          dialogTitle: 'Chọn file ghi âm buổi học',
          type: FileType.custom,
          allowedExtensions: const ['m4a', 'mp4'],
        );
  final path = picked?.files.single.path;
  if (path == null || !context.mounted) return;

  final file = File(path);
  final seconds = await mp4DurationSeconds(file);
  if (!context.mounted) return;
  if (seconds == null || seconds < 60) {
    say(
      'File không đọc được hoặc ngắn hơn 1 phút. Chọn file m4a của buổi học.',
    );
    return;
  }

  // Ngày dạy thật của buổi: file nhập thường là buổi đã qua, nên hỏi gia sư, gợi ý ngày tạo file.
  // Không hỏi thì buổi mang ngày nhập, và app với Topi gọi cùng một buổi bằng hai ngày (2026-12-12).
  final now = DateTime.now();
  final earliest = now.subtract(const Duration(days: 180));
  var made = file.lastModifiedSync();
  if (made.isAfter(now) || made.isBefore(earliest)) made = now;
  final day = await showDatePicker(
    context: context,
    helpText: 'Buổi học ngày nào?',
    initialDate: made,
    firstDate: earliest,
    lastDate: now,
  );
  if (day == null || !context.mounted) return;
  final recordedAt = DateTime(
    day.year,
    day.month,
    day.day,
    made.hour,
    made.minute,
  );

  final api = ref.read(appRecordingDatasourceProvider);
  final router = GoRouter.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 16),
              Expanded(child: Text('Đang tải file ghi âm lên…')),
            ],
          ),
        ),
      ),
    ),
  );

  try {
    final opened = await api.startStudent(consented.studentId);
    final slot = await api.uploadUrl(opened.recordingId, opened.uploadedParts);
    await api.uploadPart(slot.url, file);
    final status = await api.complete(
      opened.recordingId,
      seconds,
      recordedAt: recordedAt.isAfter(now) ? now : recordedAt,
    );
    navigator.pop();
    ref.invalidate(recorderPendingReviewsProvider);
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
  } on Object catch (e) {
    navigator.pop();
    debugPrint('[import] $e');
    say('Chưa tải lên được. Kiểm tra mạng rồi thử lại.');
  }
}

/// Độ dài (giây) của file MP4/M4A, đọc từ hộp `mvhd` trong hộp `moov`; null
/// khi không đọc được. Đi theo các hộp cấp trên cùng (ftyp, mdat, moov...) chứ
/// không dò chuỗi "mvhd" trong cả file: dữ liệu âm thanh có thể tình cờ chứa 4
/// byte đó (file buổi 04/12: một chỗ như vậy cho ra 2 giây thay vì 97 phút).
Future<int?> mp4DurationSeconds(File file) async {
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
        return _mvhdSeconds(moov);
      }
      pos += size;
    }
    return null;
  } finally {
    await raf.close();
  }
}

/// `mvhd` trong nội dung hộp `moov` (hộp con, đi theo kích thước từng hộp).
int? _mvhdSeconds(Uint8List moov) {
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
      if (version == 1) {
        scale = data.getUint32(i + 28);
        duration = data.getUint64(i + 32);
      } else {
        scale = data.getUint32(i + 20);
        duration = data.getUint32(i + 24);
      }
      if (scale == 0) return null;
      return (duration / scale).round();
    }
    i += size;
  }
  return null;
}
