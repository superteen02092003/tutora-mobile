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

  final consented = await ensureRecordingConsent(context, ref, student);
  if (consented == null || !context.mounted) return;

  final picked = await FilePicker.pickFiles(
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
    say('File không đọc được hoặc ngắn hơn 1 phút. Chọn file m4a của buổi học.');
    return;
  }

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
    final status = await api.complete(opened.recordingId, seconds);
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

/// Độ dài (giây) của file MP4/M4A, đọc từ hộp `mvhd`; null khi không đọc được.
/// Chỉ đọc phần đầu và phần cuối file: `moov` nằm ở một trong hai đầu.
Future<int?> mp4DurationSeconds(File file) async {
  final raf = await file.open();
  try {
    final length = await raf.length();
    const window = 4 << 20;
    for (final start in [0, if (length > window) length - window]) {
      await raf.setPosition(start);
      final bytes = await raf.read(window);
      final d = _mvhdSeconds(bytes);
      if (d != null) return d;
    }
    return null;
  } finally {
    await raf.close();
  }
}

int? _mvhdSeconds(Uint8List b) {
  const tag = [0x6d, 0x76, 0x68, 0x64]; // "mvhd"
  final data = ByteData.sublistView(b);
  for (var i = 0; i + 40 < b.length; i++) {
    if (b[i] != tag[0] ||
        b[i + 1] != tag[1] ||
        b[i + 2] != tag[2] ||
        b[i + 3] != tag[3]) {
      continue;
    }
    final version = b[i + 4];
    final int scale;
    final int duration;
    if (version == 1) {
      scale = data.getUint32(i + 4 + 20);
      duration = data.getUint64(i + 4 + 24);
    } else {
      scale = data.getUint32(i + 4 + 12);
      duration = data.getUint32(i + 4 + 16);
    }
    if (scale == 0) return null;
    return (duration / scale).round();
  }
  return null;
}
