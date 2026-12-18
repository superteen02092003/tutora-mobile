import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/core/storage/secure_storage.dart';
import 'package:tutora/features/tutor/data/datasources/topi_datasource.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';

/// Cờ Topi v1. Không autoDispose: đọc một lần khi mở app, mọi màn dùng chung.
/// Lỗi mạng hay backend cũ chưa có endpoint → tắt hết, app chạy như trước.
final topiFlagsProvider = FutureProvider<TopiFlags>((ref) async {
  ref.watch(accountEpochProvider);
  try {
    return await ref.read(topiDatasourceProvider).getFlags();
  } on Object catch (e) {
    debugPrint('Topi flags unavailable, all off: $e');
    return TopiFlags.off;
  }
});

/// Cờ hiện có, tắt hết khi đang tải hoặc lỗi — dùng trong `build` để quyết
/// định có vẽ phần Topi hay không mà không phải xử lý ba trạng thái.
final topiFlagsNowProvider = Provider<TopiFlags>(
  (ref) => ref.watch(topiFlagsProvider).valueOrNull ?? TopiFlags.off,
);

/// Kết quả Topi của một buổi (lessonId = recordingId của buổi ghi âm). Null
/// khi buổi chưa có kết quả.
final AutoDisposeFutureProviderFamily<LessonTopi?, String> lessonTopiProvider =
    FutureProvider.autoDispose.family<LessonTopi?, String>(
      (ref, lessonId) =>
          ref.read(topiDatasourceProvider).getLessonTopi(lessonId),
    );

/// Mọi kỹ năng Topi đã tính của một học sinh (hồ sơ, danh sách theo mức), và
/// các dòng chờ gia sư xác nhận. Rỗng khi cờ `skills` tắt, backend cũ, hoặc
/// lỗi mạng (thẻ cũ thay thế).
final AutoDisposeFutureProviderFamily<TopiPupilSkills, String>
pupilSkillsProvider = FutureProvider.autoDispose
    .family<TopiPupilSkills, String>((ref, studentId) async {
      if (!ref.watch(topiFlagsNowProvider).skills) return TopiPupilSkills.none;
      try {
        return await ref.read(topiDatasourceProvider).getPupilSkills(studentId);
      } on Object catch (e) {
        debugPrint('Pupil skills unavailable: $e');
        return TopiPupilSkills.none;
      }
    });
