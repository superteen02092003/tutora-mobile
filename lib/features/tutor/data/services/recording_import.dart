import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/models/app_recording_models.dart';
import 'package:tutora/features/tutor/data/models/recorder_insights_models.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';

/// Phần không có giao diện của "Nhập file ghi âm": thứ tự file, giới hạn, cách
/// cắt mẩu và vòng tải lên.

/// Kho không nhận file quá 50 MB, nên mỗi file đi thành các mẩu byte 16 MB (không
/// mã hoá lại); bước chép lời ghép các byte lại.
const int importChunkBytes = 16 * 1024 * 1024;
const int importMaxFiles = 20;

/// Giới hạn của bước chép lời cho cả buổi.
const int importMaxBytes = 400 * 1024 * 1024;
const int importMinSeconds = 60;
const int importMaxSeconds = 24 * 3600;

/// Server nhận buổi trong 80 ngày gần đây và chỉ kiểm khi chốt buổi, sau khi đã
/// tải hết. Ở đây bớt một ngày, vì ngày chọn mang giờ của file.
const int importMaxAgeDays = 79;

/// Số lần thử mỗi mẩu trước khi hỏi gia sư.
const int importTries = 3;

/// Một file gia sư đã chọn.
@immutable
class ImportFile {
  const ImportFile({
    required this.name,
    required this.path,
    required this.bytes,
    required this.seconds,
    this.created,
  });

  final String name;
  final String path;
  final int bytes;
  final int seconds;

  /// Lúc ghi, máy ghi âm viết trong file; null khi không có.
  final DateTime? created;
}

int importTotalBytes(List<ImportFile> files) =>
    files.fold(0, (sum, f) => sum + f.bytes);

int importTotalSeconds(List<ImportFile> files) =>
    files.fold(0, (sum, f) => sum + f.seconds);

/// Câu báo vì sao chưa nhập được các file này; null khi được.
String? importProblem(List<ImportFile> files) {
  if (files.length > importMaxFiles) {
    // "One lesson takes at most 20 files. You chose N."
    return 'Một buổi nhận tối đa $importMaxFiles file. '
        'Bạn đang chọn ${files.length} file.';
  }
  final bytes = importTotalBytes(files);
  if (bytes > importMaxBytes) {
    // "The files of one lesson are at most 400 MB in all. Yours are N MB."
    return 'Các file của một buổi nặng tối đa 400 MB. '
        'Bạn đang chọn ${(bytes / (1024 * 1024)).ceil()} MB.';
  }
  if (importTotalSeconds(files) > importMaxSeconds) {
    // "The recording is over 24 hours. Choose the lesson's files."
    return 'Bản ghi dài hơn 24 giờ. Chọn đúng file của buổi học.';
  }
  if (importTotalSeconds(files) < importMinSeconds) {
    // "The recording is under 1 minute. Choose the lesson's files."
    return 'Bản ghi ngắn hơn 1 phút. Chọn đúng file của buổi học.';
  }
  return null;
}

/// So tên file theo cách người đọc: REC2 trước REC10, "REC" trước "REC 2".
int compareNaturally(String a, String b) {
  final x = _nameParts(a);
  final y = _nameParts(b);
  for (var i = 0; i < x.length && i < y.length; i++) {
    final m = BigInt.tryParse(x[i]);
    final n = BigInt.tryParse(y[i]);
    final c = m != null && n != null ? m.compareTo(n) : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  final c = x.length.compareTo(y.length);
  return c != 0 ? c : a.compareTo(b);
}

/// Tên không có đuôi, chữ thường, tách thành các khúc số và khúc không phải số.
List<String> _nameParts(String name) {
  final dot = name.lastIndexOf('.');
  final stem = (dot > 0 ? name.substring(0, dot) : name).toLowerCase();
  return [
    for (final m in RegExp('[0-9]+|[^0-9]+').allMatches(stem)) m.group(0)!,
  ];
}

/// Một mẩu: các byte [start, end) của file thứ [file].
@immutable
class ImportChunk {
  const ImportChunk(this.file, this.chunk, this.start, this.end);

  final int file;
  final int chunk;
  final int start;
  final int end;

  int get length => end - start;
}

/// Cắt từng file thành các mẩu liền nhau, theo thứ tự tải lên.
List<ImportChunk> planChunks(
  List<int> sizes, {
  int chunkBytes = importChunkBytes,
}) => [
  for (final (file, size) in sizes.indexed)
    for (var start = 0, c = 0; start < size; start += chunkBytes, c++)
      ImportChunk(file, c, start, min(start + chunkBytes, size)),
];

/// "The lesson may already be saved. Look at this student's lessons before you
/// import again."
const String importMaybeSavedMessage =
    'Buổi học có thể đã được lưu. Xem các buổi của học sinh này trước khi '
    'nhập lại.';

/// 32 chữ số hex ngẫu nhiên: tên của một lần nhập.
String newImportId([Random? random]) {
  final r = random ?? Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// Server chưa có đường nhập nhiều mẩu. Backend cũ (.NET) trả 404 không có mã
/// lỗi; backend mới bản trước trả mã chung của router (`not_found`). Học sinh
/// không còn thì có mã riêng: `student_not_found`.
bool isServerWithoutImport(Object e) {
  if (e is! DioException) return false;
  final status = e.response?.statusCode;
  if (status != 404 && status != 405) return false;
  final code = _errorCode(e);
  return code == null || code == 'not_found' || code == 'method_not_allowed';
}

/// Mã lỗi trong câu trả lời của API; null khi không có.
String? _errorCode(Object e) {
  final data = e is DioException ? e.response?.data : null;
  final error = data is Map ? data['error'] : null;
  final code = error is Map ? error['code'] : null;
  return code is String ? code : null;
}

enum ImportPhase { uploading, finishing, failed, done }

/// Một lần nhập: tải từng mẩu rồi chốt buổi. Sống ngoài giao diện, nhớ mẩu đã
/// xong, nên [run] gọi lại sau lỗi thì đi tiếp từ mẩu bị lỗi.
class ImportUpload extends ChangeNotifier {
  ImportUpload({
    required AppRecordingDatasource api,
    required this.studentId,
    required this.files,
    required this.recordedAt,
    String? importId,
    int chunkBytes = importChunkBytes,
    Future<void> Function(Duration)? wait,
  }) : _api = api,
       importId = importId ?? newImportId(),
       _wait = wait ?? Future<void>.delayed,
       _chunks = planChunks([
         for (final f in files) f.bytes,
       ], chunkBytes: chunkBytes);

  final AppRecordingDatasource _api;
  final String studentId;
  final List<ImportFile> files;
  final DateTime recordedAt;
  final String importId;
  final Future<void> Function(Duration) _wait;
  final List<ImportChunk> _chunks;
  final CancelToken _cancel = CancelToken();

  int _next = 0;
  int _sent = 0;
  bool _running = false;
  bool _serverKnown = false;
  bool _oldWay = false;

  ImportPhase _phase = ImportPhase.uploading;
  ImportPhase get phase => _phase;

  /// Câu báo lỗi khi [phase] là failed.
  String? get error => _error;
  String? _error;

  /// Thử lại có ích không (mạng lỗi), hay server đã từ chối hẳn.
  bool get canRetry => _canRetry;
  bool _canRetry = false;

  /// Đã gửi lệnh chốt mà không rõ server đã lưu buổi chưa (mất mạng, hết giờ
  /// chờ). Nhập lại file khi đó có thể thành buổi thứ hai.
  bool get mayBeSaved => _mayBeSaved;
  bool _mayBeSaved = false;

  /// Buổi đã nhập khi [phase] là done.
  AppRecordingStatusDto? get status => _status;
  AppRecordingStatusDto? _status;

  /// Đang tải theo đường mới thì dừng được: chưa có buổi nào được mở.
  bool get canCancel => _phase == ImportPhase.uploading && !_oldWay;

  int get percent {
    final total = importTotalBytes(files);
    final done = _chunks.take(_next).fold(0, (sum, c) => sum + c.length);
    return total == 0 ? 0 : min(100, (done + _sent) * 100 ~/ total);
  }

  Future<void> run() async {
    if (_running || _cancel.isCancelled || _phase == ImportPhase.done) return;
    _running = true;
    _error = null;
    _set(ImportPhase.uploading);
    try {
      while (_next < _chunks.length) {
        await _sendChunk(_chunks[_next]);
        _sent = 0;
        _next++;
      }
      if (_cancel.isCancelled) return;
      _set(ImportPhase.finishing);
      _status = await _complete();
      _set(ImportPhase.done);
    } on _ServerWithoutImport {
      await _runOldWay();
    } on _Failure catch (e) {
      _fail(e.message, retry: e.retry);
    } on Object catch (e) {
      _log('complete', e);
      final incomplete = _errorCode(e) == 'import_incomplete';
      // Kho thiếu mẩu: "Thử lại" tải lại từ đầu, vẫn là lần nhập này.
      if (incomplete) _next = 0;
      final retry = incomplete || !_isRefusal(e);
      _fail(
        _mayBeSaved && !retry
            ? importMaybeSavedMessage
            : _mayBeSaved
            // "Not clear whether the lesson was saved. Check the network and
            // try again."
            ? 'Chưa rõ buổi học đã được lưu chưa. '
                  'Kiểm tra mạng rồi thử lại.'
            : _serverMessage(e) ??
                  // "The files are up but the lesson is not saved yet. …"
                  'Đã tải xong nhưng chưa lưu được buổi học. '
                      'Kiểm tra mạng rồi thử lại.',
        retry: retry,
      );
    } finally {
      _running = false;
    }
  }

  /// Chốt buổi. Kho có thể liệt kê chậm mẩu vừa lên, nên khi server báo thiếu
  /// mẩu (chưa đổi gì) thì chờ một chút và hỏi thêm một lần.
  Future<AppRecordingStatusDto> _complete() async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await _asking(
          () => _api.importComplete(
            studentId,
            importId: importId,
            chunks: [
              for (var f = 0; f < files.length; f++)
                _chunks.where((c) => c.file == f).length,
            ],
            durationSec: importTotalSeconds(files),
            recordedAt: recordedAt,
          ),
        );
      } on DioException catch (e) {
        if (attempt > 1 || _errorCode(e) != 'import_incomplete') rethrow;
        _log('complete, asked again', e);
        await _wait(const Duration(seconds: 3));
        if (_cancel.isCancelled) rethrow;
      }
    }
  }

  /// Gọi lệnh chốt và nhớ [mayBeSaved]: đúng từ lúc gửi tới khi server trả lời
  /// rõ là chưa lưu.
  Future<T> _asking<T>(Future<T> Function() call) async {
    final before = _mayBeSaved;
    _mayBeSaved = true;
    try {
      final answer = await call();
      _mayBeSaved = false;
      return answer;
    } on Object catch (e) {
      final status = e is DioException ? e.response?.statusCode : null;
      if (status == 401 || status == 429) {
        _mayBeSaved = before; // server chưa xét tới lệnh này
      } else if (_isRefusal(e) || _errorCode(e) == 'storage_unavailable') {
        _mayBeSaved = false;
      }
      rethrow;
    }
  }

  /// Ngừng tải. Các mẩu đã lên không thuộc buổi nào, server tự xoá.
  void cancel() => _cancel.cancel();

  Future<void> _sendChunk(ImportChunk c) async {
    for (var attempt = 1; ; attempt++) {
      if (_cancel.isCancelled) throw const _Failure('', retry: false);
      _sent = 0;
      // Câu server trả lời, chỉ lấy từ API: lời báo của kho là tiếng Anh.
      String? message;
      var fromApi = true;
      try {
        final url = await _api.importUploadUrl(
          studentId,
          importId: importId,
          file: c.file,
          chunk: c.chunk,
        );
        _serverKnown = true;
        fromApi = false;
        if (!_cancel.isCancelled) {
          await _api.uploadChunk(
            url,
            File(files[c.file].path),
            start: c.start,
            end: c.end,
            cancelToken: _cancel,
            onSent: _onSent,
          );
          return;
        }
      } on Object catch (e) {
        if (_cancel.isCancelled) throw const _Failure('', retry: false);
        _log('file ${c.file} chunk ${c.chunk} try $attempt', e);
        if (fromApi) {
          if (!_serverKnown && isServerWithoutImport(e)) {
            throw const _ServerWithoutImport();
          }
          message = _serverMessage(e);
          if (_isRefusal(e)) {
            throw _Failure(message ?? _networkMessage, retry: false);
          }
        }
        if (e is FileSystemException ||
            (e is DioException && e.error is FileSystemException)) {
          throw _Failure(
            // "The file … on this phone can no longer be read. Choose it again."
            'Không đọc được file "${files[c.file].name}" trên máy nữa. '
            'Chọn lại file.',
            retry: false,
          );
        }
        if (attempt == importTries) {
          throw _Failure(message ?? _networkMessage, retry: true);
        }
        await _wait(Duration(seconds: 2 * attempt));
      }
    }
  }

  // "Not uploaded yet. Check the network and try again."
  static const _networkMessage =
      'Chưa tải lên được. Kiểm tra mạng rồi thử lại.';

  /// Server cũ: một file đi nguyên như app 1.1.0 (mở bản ghi, tải một đoạn,
  /// chốt). Chưa mẩu nào lên theo đường mới nên không lẫn hai đường. Không cho
  /// "Thử lại" vì đường này không nhớ chỗ đã tải.
  Future<void> _runOldWay() async {
    if (files.length > 1) {
      _fail(
        // "This server cannot take several files for one lesson yet. …"
        'Máy chủ này chưa nhận được nhiều file cho một buổi. '
        'Bạn nhập buổi có một file, hoặc thử lại sau.',
        retry: false,
      );
      return;
    }
    if (_cancel.isCancelled) return;
    _oldWay = true;
    _set(ImportPhase.uploading);
    var inStorage = false;
    try {
      final opened = await _api.startStudent(studentId);
      final slot = await _api.uploadUrl(
        opened.recordingId,
        opened.uploadedParts,
      );
      inStorage = true;
      await _api.uploadPart(slot.url, File(files.single.path));
      inStorage = false;
      _set(ImportPhase.finishing);
      _status = await _asking(
        () => _api.complete(
          opened.recordingId,
          files.single.seconds,
          recordedAt: recordedAt,
        ),
      );
      _set(ImportPhase.done);
    } on Object catch (e) {
      _log('one-file way', e);
      _fail(
        _mayBeSaved
            ? importMaybeSavedMessage
            : (inStorage ? null : _serverMessage(e)) ?? _networkMessage,
        retry: false,
      );
    }
  }

  void _onSent(int sent) {
    final before = percent;
    _sent = sent;
    if (percent != before && !_cancel.isCancelled) notifyListeners();
  }

  void _fail(String message, {required bool retry}) {
    _error = message;
    _canRetry = retry;
    _set(ImportPhase.failed);
  }

  void _set(ImportPhase phase) {
    _phase = phase;
    if (!_cancel.isCancelled) notifyListeners();
  }

  /// Server đã trả lời và từ chối (4xx): gửi lại y như cũ cũng vậy.
  static bool _isRefusal(Object e) {
    final code = e is DioException ? e.response?.statusCode : null;
    return code != null &&
        code >= 400 &&
        code < 500 &&
        code != 408 &&
        code != 429;
  }

  static String? _serverMessage(Object e) {
    final data = e is DioException ? e.response?.data : null;
    final msg = data is Map ? (data['message'] ?? data['Message']) : null;
    return msg is String && msg.trim().isNotEmpty ? msg : null;
  }

  /// Chỉ bước, loại lỗi và mã HTTP: không link đã ký, không tên file.
  static void _log(String step, Object e) {
    final why = e is DioException
        ? '${e.response?.statusCode ?? e.type.name}'
        : '${e.runtimeType}';
    debugPrint('[import] $step: $why');
  }
}

class _ServerWithoutImport implements Exception {
  const _ServerWithoutImport();
}

class _Failure implements Exception {
  const _Failure(this.message, {required this.retry});

  final String message;
  final bool retry;
}

/// Lý do vắng cho biết buổi không diễn ra: không gợi ý nhập file vào buổi đó.
const Set<String> _noLessonHeld = {
  RecorderAbsenceReason.cancelled,
  RecorderAbsenceReason.pupilAbsent,
};

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Buổi gợi ý cho một file nhập (quyết định 2026-12-18): tối đa [max] buổi theo
/// lịch của học sinh chưa có ghi âm, gần [now] nhất; buổi đã qua trước (mới
/// nhất trước), rồi buổi sắp tới (sớm nhất trước).
///
/// Server chọn buổi theo ngày của giờ ghi gửi lên: buổi theo lịch chưa có ghi
/// âm của ngày đó, gần giờ ấy nhất. Server không nhận giờ ghi quá 1 giờ sau
/// lúc chốt, và chưa có cách nêu thẳng buổi nào. Vì vậy buổi sắp tới chỉ được
/// gợi ý khi rơi vào hôm nay và gửi giờ ghi là [now] thì server chọn đúng nó
/// (xem [importRecordedAt]); buổi sắp tới ở ngày khác chưa nhập vào được.
List<RecorderLessonDto> importLessonSuggestions(
  List<RecorderLessonDto> lessons,
  DateTime now, {
  int max = 2,
}) {
  final earliest = now.subtract(const Duration(days: importMaxAgeDays));
  // Các buổi server có thể gắn file vào: theo lịch, chưa có ghi âm.
  final open = [
    for (final l in lessons)
      if (l.status == 'scheduled' && l.scheduledStart != null) l,
  ];
  final held = open.where(
    (l) => !(l.isAbsent && _noLessonHeld.contains(l.absenceReason)),
  );
  final past =
      held
          .where(
            (l) =>
                !l.scheduledStart!.isAfter(now) &&
                !l.scheduledStart!.isBefore(earliest),
          )
          .toList()
        ..sort((a, b) => b.scheduledStart!.compareTo(a.scheduledStart!));

  /// Server chọn đúng [l] khi nhận giờ ghi [now]: không buổi nào cùng ngày gần
  /// [now] bằng hoặc hơn.
  bool serverPicks(RecorderLessonDto l) {
    final off = l.scheduledStart!.difference(now).abs();
    return open.every(
      (o) =>
          identical(o, l) ||
          !_sameDay(o.scheduledStart!, now) ||
          o.scheduledStart!.difference(now).abs() > off,
    );
  }

  final ahead =
      held
          .where(
            (l) =>
                l.scheduledStart!.isAfter(now) &&
                _sameDay(l.scheduledStart!, now) &&
                serverPicks(l),
          )
          .toList()
        ..sort((a, b) => a.scheduledStart!.compareTo(b.scheduledStart!));
  return [...past, ...ahead].take(max).toList();
}

/// Giờ ghi gửi server cho buổi gợi ý [l]: giờ bắt đầu theo lịch; buổi chưa tới
/// thì [now] (file đã có, nên đã ghi trước lúc này).
DateTime importRecordedAt(RecorderLessonDto l, DateTime now) {
  final start = l.scheduledStart ?? now;
  return start.isAfter(now) ? now : start;
}

const _weekdays = [
  'Thứ Hai',
  'Thứ Ba',
  'Thứ Tư',
  'Thứ Năm',
  'Thứ Sáu',
  'Thứ Bảy',
  'Chủ nhật',
];

/// "Thứ Ba 8/12 · 19:00 · đã qua, chưa ghi âm" / "… · sắp tới".
String importLessonLabel(RecorderLessonDto l, DateTime now) {
  final d = l.scheduledStart ?? now;
  final hm =
      '${d.hour.toString().padLeft(2, '0')}:'
      '${d.minute.toString().padLeft(2, '0')}';
  final when = d.isAfter(now) ? 'sắp tới' : 'đã qua, chưa ghi âm';
  return '${_weekdays[d.weekday - 1]} ${d.day}/${d.month} · $hm · $when';
}

/// Giờ bắt đầu của buổi nhập trong [day]: giờ [made] viết trong file, trừ khi
/// hôm đó có lịch học mà giờ ấy lệch lịch quá hai tiếng. File xuất từ app khác
/// mang giờ xuất (02:32 sáng cho buổi 19:00, thấy ngày 2026-12-18), khi đó lấy
/// giờ của lịch.
DateTime importStart(
  DateTime day,
  DateTime made,
  List<RecorderScheduleSlot> schedule,
) {
  const slack = 120;
  int minutes(String hhmm) {
    final p = hhmm.split(':');
    return (int.tryParse(p.first) ?? 0) * 60 +
        (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
  }

  final at = made.hour * 60 + made.minute;
  int? nearest;
  var start = at;
  for (final s in schedule.where((s) => s.dayOfWeek == day.weekday)) {
    final from = minutes(s.start);
    final to = minutes(s.end);
    final off = at < from
        ? from - at
        : at > to
        ? at - to
        : 0;
    if (nearest == null || off < nearest) {
      nearest = off;
      start = off > slack ? from : at;
    }
  }
  return DateTime(day.year, day.month, day.day, start ~/ 60, start % 60);
}
