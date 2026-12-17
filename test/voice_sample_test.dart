import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutora/core/network/api_client.dart';
import 'package:tutora/features/tutor/data/datasources/app_recording_datasource.dart';
import 'package:tutora/features/tutor/data/datasources/voice_sample_datasource.dart';
import 'package:tutora/features/tutor/data/models/voice_sample_text.dart';
import 'package:tutora/features/tutor/data/services/recording_import.dart';
import 'package:tutora/features/tutor/data/services/voice_clip_recorder.dart';

import '../integration_test/as_built/fake_backend.dart';

/// Kho giả: giữ lại lần PUT.
class _Storage extends AppRecordingDatasource {
  _Storage() : super(Dio());

  final puts = <(String, int, int)>[];

  @override
  Future<void> uploadChunk(
    String url,
    File file, {
    required int start,
    required int end,
    void Function(int sent)? onSent,
    CancelToken? cancelToken,
  }) async => puts.add((url, start, end));
}

/// Mẫu giọng của gia sư: luật của bản đọc và các lệnh gọi server.
void main() {
  group('rules', () {
    List<double> levels(int loud, int quiet) => [
      for (var i = 0; i < loud; i++) -25.0,
      for (var i = 0; i < quiet; i++) -55.0,
    ];

    test('a take of normal speech with pauses is good', () {
      expect(
        judgeVoiceTake(seconds: 45, levels: levels(100, 100)),
        VoiceTakeVerdict.good,
      );
    });

    test('too quiet: hardly any speech heard', () {
      expect(
        judgeVoiceTake(seconds: 45, levels: levels(20, 180)),
        VoiceTakeVerdict.tooQuiet,
      );
    });

    test('a level meter that gave nothing is no reason to refuse', () {
      expect(
        judgeVoiceTake(seconds: 45, levels: const []),
        VoiceTakeVerdict.good,
      );
    });

    test('a file much shorter than 30 s was cut off', () {
      expect(
        judgeVoiceTake(seconds: 28, levels: levels(10, 0)),
        VoiceTakeVerdict.good,
      );
      expect(
        judgeVoiceTake(seconds: 27, levels: levels(10, 0)),
        VoiceTakeVerdict.tooShort,
      );
    });

    test('level bar: silence 0, full scale 1', () {
      expect(voiceLevel(-160), 0);
      expect(voiceLevel(-25), 0.5);
      expect(voiceLevel(3), 1);
      expect(voiceLevel(double.negativeInfinity), 0);
      expect(voiceLevel(double.nan), 0);
    });

    test('card stays hidden for 14 days after it is dismissed', () {
      final now = DateTime(2026, 12, 20);
      expect(isVoiceCardSnoozed(null, now), isFalse);
      expect(isVoiceCardSnoozed(DateTime(2026, 12, 7), now), isTrue);
      expect(isVoiceCardSnoozed(DateTime(2026, 12, 6), now), isFalse);
    });

    test('passage is 110–130 words', () {
      final words = voicePassage.split(RegExp(r'\s+')).length;
      expect(words, inInclusiveRange(110, 130));
    });
  });

  group('datasource', () {
    late FakeBackend fake;
    late _Storage storage;
    late VoiceSampleDatasource api;

    setUp(() {
      fake = FakeBackend(now: DateTime(2026, 12, 17, 10))
        ..voiceSample = {
          'status': 'none',
          'recordedAt': null,
          'seconds': null,
          'consentVersion': 'voice-v1',
        };
      storage = _Storage();
      api = VoiceSampleDatasource(Dio()..httpClientAdapter = fake, storage);
    });

    test('none, then upload, complete, ready, delete', () async {
      final before = (await api.status())!;
      expect(fake.log.last, 'GET /recorder/voice-sample');
      expect(before.ready, isFalse);
      expect(before.recordedAt, isNull);
      expect(before.consentVersion, 'voice-v1');

      final slot = await api.uploadUrl();
      expect(fake.log.last, 'POST /recorder/voice-sample/upload-url');
      expect(fake.voiceSampleBody, isEmpty);
      expect(slot.uploadId, '0123456789abcdef0123456789abcdef');

      final dir = Directory.systemTemp.createTempSync('voice');
      addTearDown(() => dir.deleteSync(recursive: true));
      final clip = File('${dir.path}/a.m4a')..writeAsBytesSync([1, 2, 3]);
      await api.upload(slot.url, clip);
      expect(storage.puts, [(slot.url, 0, 3)]);

      final after = (await api.complete(
        uploadId: slot.uploadId,
        durationSec: 45,
        consentVersion: voiceConsentVersion,
      ))!;
      expect(fake.log.last, 'POST /recorder/voice-sample/complete');
      expect(fake.voiceSampleBody, {
        'uploadId': slot.uploadId,
        'durationSec': 45,
        'consent': true,
        'consentVersion': 'voice-v1',
      });
      expect(after.ready, isTrue);
      expect(after.seconds, 45);
      expect(after.recordedAt, DateTime(2026, 12, 17, 10));

      await api.delete();
      expect(fake.log.last, 'DELETE /recorder/voice-sample');
      expect((await api.status())!.ready, isFalse);
    });

    test('older server: 404 without our code', () async {
      fake.voiceSample = null;
      await expectLater(
        api.status(),
        throwsA(
          predicate<Object>(isServerWithoutImport, 'server without the route'),
        ),
      );
    });

    test('an answer that is no voice-sample status counts as none known', () {
      expect(VoiceSampleStatus.fromJson(null), isNull);
      expect(VoiceSampleStatus.fromJson(const <String, dynamic>{}), isNull);
      expect(VoiceSampleStatus.fromJson(const {'status': 'other'}), isNull);
    });

    test('signed links stay out of the debug log', () {
      expect(isLoggable('/recorder/voice-sample/upload-url'), isFalse);
    });
  });
}
