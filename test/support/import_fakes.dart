import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';

DioException networkError() => DioException(
  requestOptions: RequestOptions(path: '/x'),
  type: DioExceptionType.connectionError,
);

/// Câu trả lời lỗi của backend; [code] null: backend cũ, không có mã lỗi.
DioException apiError(int status, String? code, String message) {
  final req = RequestOptions(path: '/x');
  return DioException(
    requestOptions: req,
    type: DioExceptionType.badResponse,
    response: Response<Object?>(
      requestOptions: req,
      statusCode: status,
      data: code == null
          ? ''
          : {
              'statusCode': status,
              'message': message,
              'error': {'code': code},
              'content': null,
            },
    ),
  );
}

/// File m4a nhỏ nhất đọc được độ dài: ftyp + moov(mvhd bản 0), 124 byte.
/// [created]: lúc ghi trong file.
Uint8List m4a(int seconds, {DateTime? created}) {
  final b = ByteData(8 + 8 + 108);
  void box(int at, int size, String type) {
    b.setUint32(at, size);
    for (var i = 0; i < 4; i++) {
      b.setUint8(at + 4 + i, type.codeUnitAt(i));
    }
  }

  box(0, 8, 'ftyp');
  box(8, 116, 'moov');
  box(16, 108, 'mvhd');
  final since1904 = created?.difference(DateTime.utc(1904)).inSeconds ?? 0;
  b
    ..setUint32(16 + 12, since1904)
    ..setUint32(16 + 20, 1000)
    ..setUint32(16 + 24, seconds * 1000);
  return b.buffer.asUint8List();
}

/// API giả của bước nhập file: ghi lại thứ tự gọi, lỗi theo yêu cầu.
class FakeImportApi extends AppRecordingDatasource {
  FakeImportApi() : super(Dio());

  final log = <String>[];
  final urls = <String>[];
  Exception? urlError;
  Exception? completeError;

  /// Lỗi của lần chốt thứ n (từ 1).
  Exception? Function(int n)? onComplete;
  int _completes = 0;
  DateTime? recordedAt;
  Exception? oldCompleteError;

  /// Số lần PUT đầu tiên bị lỗi, và lỗi đó.
  int failPuts = 0;
  Exception? putError;

  /// Mẩu thứ `chunk` lỗi `times` lần.
  ({int chunk, int times})? failPutsFrom;

  /// Lỗi của lần xin link thứ n (từ 1).
  Exception? Function(int n)? onUrl;
  void Function()? onPut;
  int _chunk = 0;

  static AppRecordingStatusDto _status(String id) =>
      AppRecordingStatusDto.fromJson({
        'recordingId': id,
        'status': 'processing',
        'aiStatus': 'pending',
      });

  @override
  Future<String> importUploadUrl(
    String studentId, {
    required String importId,
    required int file,
    required int chunk,
  }) async {
    log.add('url $file/$chunk');
    final err = urlError ?? onUrl?.call(urls.length + 1);
    if (err != null) throw err;
    _chunk = chunk;
    urls.add('https://storage.test/${urls.length}');
    return urls.last;
  }

  @override
  Future<void> uploadChunk(
    String url,
    File file, {
    required int start,
    required int end,
    void Function(int sent)? onSent,
    CancelToken? cancelToken,
  }) async {
    log.add('put $start-$end');
    onPut?.call();
    onSent?.call((end - start) ~/ 2);
    final from = failPutsFrom;
    if (from != null && from.chunk == _chunk && from.times > 0) {
      failPutsFrom = (chunk: from.chunk, times: from.times - 1);
      throw networkError();
    }
    if (failPuts > 0) {
      failPuts--;
      throw putError ?? networkError();
    }
    onSent?.call(end - start);
  }

  @override
  Future<AppRecordingStatusDto> importComplete(
    String studentId, {
    required String importId,
    required List<int> chunks,
    required int durationSec,
    required DateTime recordedAt,
  }) async {
    log.add('complete $importId $chunks $durationSec');
    this.recordedAt = recordedAt;
    final err = completeError ?? onComplete?.call(++_completes);
    if (err != null) throw err;
    return _status('rec-1');
  }

  // Đường cũ của app 1.1.0.
  @override
  Future<AppRecordingStartDto> startStudent(String studentId) async {
    log.add('start $studentId');
    return AppRecordingStartDto.fromJson(const {
      'recordingId': 'rec-old',
      'uploadedParts': 2,
    });
  }

  @override
  Future<AppRecordingUploadUrlDto> uploadUrl(
    String recordingId,
    int partNumber,
  ) async {
    log.add('old url $recordingId $partNumber');
    return AppRecordingUploadUrlDto(partNumber: partNumber, url: 'u');
  }

  @override
  Future<void> uploadPart(String url, File file) async =>
      log.add('old put ${file.path}');

  @override
  Future<AppRecordingStatusDto> complete(
    String recordingId,
    int durationSec, {
    DateTime? recordedAt,
  }) async {
    log.add('old complete $recordingId $durationSec $recordedAt');
    final err = oldCompleteError;
    if (err != null) throw err;
    return _status(recordingId);
  }
}
