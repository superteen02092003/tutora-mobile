import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/core/network/api_client.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';

/// Mẫu giọng của gia sư trên server.
@immutable
class VoiceSampleStatus {
  const VoiceSampleStatus({
    required this.ready,
    required this.consentVersion,
    this.recordedAt,
    this.seconds,
    this.required = false,
  });

  final bool ready;

  /// Phiên bản lời đồng ý server đang nhận.
  final String consentVersion;
  final DateTime? recordedAt;
  final int? seconds;

  /// Server không cho thêm học sinh mới khi chưa có mẫu giọng (Khánh,
  /// 2026-12-17).
  final bool required;

  /// Phải thu mẫu giọng trước khi thêm học sinh.
  bool get blocksNewStudent => required && !ready;

  /// null khi câu trả lời không phải trạng thái mẫu giọng: coi như server chưa
  /// có tính năng này.
  static VoiceSampleStatus? fromJson(Object? content) {
    if (content is! Map<String, dynamic>) return null;
    final status = content['status'];
    if (status != 'none' && status != 'ready') return null;
    return VoiceSampleStatus(
      ready: status == 'ready',
      consentVersion: content['consentVersion'] as String? ?? '',
      recordedAt: DateTime.tryParse(
        content['recordedAt'] as String? ?? '',
      )?.toLocal(),
      seconds: (content['seconds'] as num?)?.round(),
      required: content['required'] as bool? ?? false,
    );
  }
}

/// Gọi `/api/recorder/voice-sample`. File đi thẳng lên kho qua link đã ký, như
/// các đoạn ghi âm buổi học.
class VoiceSampleDatasource {
  VoiceSampleDatasource(this._dio, this._storage);

  final Dio _dio;
  final AppRecordingDatasource _storage;

  static const _path = '/recorder/voice-sample';

  // GET /recorder/voice-sample
  Future<VoiceSampleStatus?> status() async {
    final res = await _dio.get<Map<String, dynamic>>(_path);
    return VoiceSampleStatus.fromJson(res.data?['content']);
  }

  // POST /recorder/voice-sample/upload-url. Link sống ngắn: mỗi lần gửi xin link
  // mới, không giữ lại và không ghi ra log.
  Future<({String uploadId, String url})> uploadUrl() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '$_path/upload-url',
      data: const <String, dynamic>{},
    );
    final c = res.data?['content'] as Map<String, dynamic>? ?? const {};
    return (
      uploadId: c['uploadId'] as String? ?? '',
      url: c['url'] as String? ?? '',
    );
  }

  /// PUT cả file lên kho.
  Future<void> upload(String url, File file, {CancelToken? cancelToken}) async {
    await _storage.uploadChunk(
      url,
      file,
      start: 0,
      end: await file.length(),
      cancelToken: cancelToken,
    );
  }

  // POST /recorder/voice-sample/complete. Chỉ gọi sau khi gia sư đã đánh dấu
  // đồng ý với [consentVersion].
  Future<VoiceSampleStatus?> complete({
    required String uploadId,
    required int durationSec,
    required String consentVersion,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '$_path/complete',
      data: {
        'uploadId': uploadId,
        'durationSec': durationSec,
        'consent': true,
        'consentVersion': consentVersion,
      },
    );
    return VoiceSampleStatus.fromJson(res.data?['content']);
  }

  // DELETE /recorder/voice-sample: gia sư rút lại đồng ý, server xoá file.
  Future<void> delete() async {
    await _dio.delete<void>(_path);
  }
}

final voiceSampleDatasourceProvider = Provider<VoiceSampleDatasource>(
  (ref) => VoiceSampleDatasource(
    ref.read(apiClientProvider),
    ref.read(appRecordingDatasourceProvider),
  ),
);
