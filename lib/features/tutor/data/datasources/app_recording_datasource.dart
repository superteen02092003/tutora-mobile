import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/core/network/api_client.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/recorder_insights_models.dart';

/// Gọi nhóm endpoint ghi âm buổi dạy tại nhà (`/api/recording/app/...`).
///
/// Lưu ý về upload: file đi THẲNG từ điện thoại lên kho qua URL presigned, không
/// đi vòng qua backend. Mỗi buổi ~22 MB — cho nó chạy qua server chỉ tốn gấp đôi
/// băng thông và biến backend thành nút thắt khi nhiều gia sư cùng dạy tối thứ
/// Bảy.
class AppRecordingDatasource {
  AppRecordingDatasource(this._dio);

  final Dio _dio;

  /// Dio riêng cho việc PUT lên kho: KHÔNG dùng client chính vì nó gắn
  /// baseUrl `/api` và interceptor đính token Tutora — gửi token của mình sang
  /// S3 vừa thừa vừa lộ.
  static final Dio _uploadDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(minutes: 5),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );

  // POST /recording/app/{lessonId}/start
  Future<AppRecordingStartDto> start(
    int lessonId, {
    String? consentSnapshot,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/$lessonId/start',
      data: {'consentSnapshot': consentSnapshot},
    );
    return AppRecordingStartDto.fromJson(
      res.data?['content'] as Map<String, dynamic>? ?? const {},
    );
  }

  // POST /recording/app/lesson/{lessonId}/start — buổi đã tạo sẵn (ngoài nền tảng)
  Future<AppRecordingStartDto> startLesson(String lessonId) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/lesson/$lessonId/start',
      data: const <String, dynamic>{},
    );
    return AppRecordingStartDto.fromJson(
      res.data?['content'] as Map<String, dynamic>? ?? const {},
    );
  }

  // POST /recording/app/student/{studentId}/start — ghi ngay, server tự tạo buổi
  Future<AppRecordingStartDto> startStudent(String studentId) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/student/$studentId/start',
      data: const <String, dynamic>{},
    );
    return AppRecordingStartDto.fromJson(
      res.data?['content'] as Map<String, dynamic>? ?? const {},
    );
  }

  // POST /recording/app/{recordingId}/approve — gia sư duyệt báo cáo đã sửa
  Future<AppRecordingStatusDto> approve(
    String recordingId, {
    required String lessonContent,
    String? homework,
    String? tutorNotes,
    String? zaloContent,
    String? zaloHomework,
    String? zaloNotes,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/$recordingId/approve',
      data: {
        'lessonContent': lessonContent,
        'homework': homework,
        'tutorNotes': tutorNotes,
        'zaloContent': ?zaloContent,
        'zaloHomework': ?zaloHomework,
        'zaloNotes': ?zaloNotes,
      },
    );
    return AppRecordingStatusDto.fromJson(
      res.data?['content'] as Map<String, dynamic>? ?? const {},
    );
  }

  // POST /recording/app/{recordingId}/upload-url?partNumber=n
  Future<AppRecordingUploadUrlDto> uploadUrl(
    String recordingId,
    int partNumber,
  ) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/$recordingId/upload-url',
      queryParameters: {'partNumber': partNumber},
    );
    return AppRecordingUploadUrlDto.fromJson(
      res.data?['content'] as Map<String, dynamic>? ?? const {},
    );
  }

  /// PUT một đoạn lên kho.
  ///
  /// Content-Type phải đúng `audio/mp4` vì backend đã ký URL với giá trị đó —
  /// gửi khác đi thì S3 từ chối chữ ký, và lỗi trả về không nói gì về nguyên
  /// nhân thật.
  Future<void> uploadPart(String url, File file) async {
    final length = await file.length();
    await _uploadDio.put<void>(
      url,
      data: file.openRead(),
      options: Options(
        headers: {
          Headers.contentLengthHeader: length,
          Headers.contentTypeHeader: 'audio/mp4',
        },
      ),
    );
  }

  // POST /recording/app/{recordingId}/complete
  Future<AppRecordingStatusDto> complete(
    String recordingId,
    int durationSec, {
    DateTime? recordedAt,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/$recordingId/complete',
      data: {
        'durationSec': durationSec,
        if (recordedAt != null)
          'recordedAt': recordedAt.toUtc().toIso8601String(),
      },
    );
    return AppRecordingStatusDto.fromJson(
      res.data?['content'] as Map<String, dynamic>? ?? const {},
    );
  }

  // POST /recording/app/student/{studentId}/import/upload-url — link PUT cho
  // một mẩu của một file nhập. Không mở buổi nào: buổi chỉ có khi gọi
  // [importComplete].
  Future<String> importUploadUrl(
    String studentId, {
    required String importId,
    required int file,
    required int chunk,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/student/$studentId/import/upload-url',
      data: {'importId': importId, 'file': file, 'chunk': chunk},
    );
    final c = res.data?['content'] as Map<String, dynamic>? ?? const {};
    return c['url'] as String? ?? '';
  }

  /// PUT các byte [start, end) của [file] lên kho, đọc dần từ đĩa. Content-Type
  /// như [uploadPart]; link đã ký với `audio/mp4`.
  Future<void> uploadChunk(
    String url,
    File file, {
    required int start,
    required int end,
    void Function(int sent)? onSent,
    CancelToken? cancelToken,
  }) async {
    await _uploadDio.put<void>(
      url,
      data: file.openRead(start, end),
      cancelToken: cancelToken,
      onSendProgress: onSent == null ? null : (sent, _) => onSent(sent),
      options: Options(
        // 16 MB trên mạng di động chậm có thể quá 5 phút.
        sendTimeout: const Duration(minutes: 10),
        headers: {
          Headers.contentLengthHeader: end - start,
          Headers.contentTypeHeader: 'audio/mp4',
        },
      ),
    );
  }

  // POST /recording/app/student/{studentId}/import/complete — chốt buổi từ các
  // mẩu đã tải; [chunks] là số mẩu của từng file. Gọi lại cùng importId là an
  // toàn: server trả về đúng buổi đã tạo.
  Future<AppRecordingStatusDto> importComplete(
    String studentId, {
    required String importId,
    required List<int> chunks,
    required int durationSec,
    required DateTime recordedAt,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/student/$studentId/import/complete',
      data: {
        'importId': importId,
        'files': chunks,
        'durationSec': durationSec,
        'recordedAt': recordedAt.toUtc().toIso8601String(),
      },
    );
    return AppRecordingStatusDto.fromJson(
      res.data?['content'] as Map<String, dynamic>? ?? const {},
    );
  }

  // GET /recording/app/{recordingId}
  Future<AppRecordingStatusDto> status(String recordingId) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/recording/app/$recordingId',
    );
    return AppRecordingStatusDto.fromJson(
      res.data?['content'] as Map<String, dynamic>? ?? const {},
    );
  }

  // POST /recording/app/topi/students/{studentId}/chat — hỏi Topi về học sinh qua các buổi.
  // [lessonId] khi câu hỏi về một buổi. Trả {answer, citations, skills, unsure, citation_check}.
  Future<Map<String, dynamic>> topiChat(
    String studentId,
    String question, {
    String? lessonId,
    List<Map<String, dynamic>> history = const [],
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/recording/app/topi/students/$studentId/chat',
      data: {'question': question, 'lessonId': ?lessonId, 'history': history},
      options: Options(receiveTimeout: const Duration(seconds: 100)),
    );
    return res.data?['content'] as Map<String, dynamic>? ?? const {};
  }

  // GET /recording/app/{recordingId}/audio-url — link nghe lại (2 giờ)
  Future<String> audioUrl(String recordingId) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/recording/app/$recordingId/audio-url',
    );
    final c = res.data?['content'] as Map<String, dynamic>? ?? const {};
    return c['url'] as String? ?? '';
  }

  // GET /recording/app/{lessonId}/insights — số liệu từ transcript.
  // `available` = false cho tới khi có transcript + số liệu.
  Future<LessonInsightsDto> getInsights(String lessonId) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/recording/app/$lessonId/insights',
    );
    final c = res.data?['content'];
    return c is Map<String, dynamic>
        ? LessonInsightsDto.fromJson(c)
        : LessonInsightsDto(lessonId: lessonId);
  }

  // DELETE /recording/app/{recordingId}
  Future<void> discard(String recordingId) async {
    await _dio.delete<void>('/recording/app/$recordingId');
  }

  // POST /recording/app/{recordingId}/ai-feedback — báo nội dung AI sai
  // (yêu cầu của Google Play với app có AI tạo nội dung).
  // reason: wrong_content | wrong_student | inappropriate | other.
  Future<void> reportAiFeedback(
    String recordingId, {
    required String reason,
    String? note,
  }) async {
    await _dio.post<void>(
      '/recording/app/$recordingId/ai-feedback',
      data: {
        'reason': reason,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      },
    );
  }
}

final appRecordingDatasourceProvider = Provider<AppRecordingDatasource>(
  (ref) => AppRecordingDatasource(ref.read(apiClientProvider)),
);
