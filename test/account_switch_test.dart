import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutora/core/storage/secure_storage.dart';
import 'package:tutora/features/tutor/data/datasources/recorder_datasource.dart';
import 'package:tutora/features/tutor/data/datasources/tutor_profile_datasource.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/models/tutor_profile_models.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/tutor_profile_provider.dart';

/// Hai gia sư dùng chung một máy: người đăng nhập sau không được thấy tên hay
/// học sinh của người trước (thấy trên máy ảo ngày 2026-12-18).
String token(String userId) {
  final body = base64Url.encode(utf8.encode(jsonEncode({'userId': userId})));
  return 'h.$body.s';
}

class _Recorder implements RecorderDatasource {
  int calls = 0;

  @override
  Future<List<RecorderStudentDto>> students() async {
    calls++;
    return const [];
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Profile implements TutorProfileDatasource {
  String name = 'GS-1';

  @override
  Future<TutorUserDto> getUser() async =>
      TutorUserDto.fromJson({'userid': name, 'fullname': name});

  @override
  Future<TutorVerificationProgressDto> getVerificationProgress() async =>
      TutorVerificationProgressDto.fromJson(const {});

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late SecureStorageService storage;
  late _Recorder recorder;
  late _Profile profile;
  late ProviderContainer container;

  setUp(() {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    storage = SecureStorageService();
    recorder = _Recorder();
    profile = _Profile();
    container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(storage),
        recorderDatasourceProvider.overrideWithValue(recorder),
        tutorProfileDatasourceProvider.overrideWithValue(profile),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<String?> shownName() async {
    container.read(tutorProfileProvider);
    await pumpEventQueue();
    return container.read(tutorProfileProvider).user?.fullName;
  }

  test('another tutor signs in: the data is loaded anew', () async {
    await storage.saveTokens(access: token('a'), refresh: 'r');
    await container.read(recorderStudentsProvider.future);
    expect(await shownName(), 'GS-1');

    await storage.clearTokens();
    profile.name = 'GS-2';
    await storage.saveTokens(access: token('b'), refresh: 'r');

    await container.read(recorderStudentsProvider.future);
    expect(recorder.calls, 2);
    expect(await shownName(), 'GS-2');
  });

  test('the app opened with a saved sign-in, then another tutor', () async {
    FlutterSecureStorage.setMockInitialValues({'access_token': token('a')});
    expect(await shownName(), 'GS-1');

    await storage.clearTokens();
    profile.name = 'GS-2';
    await storage.saveTokens(access: token('b'), refresh: 'r');
    expect(await shownName(), 'GS-2');
  });

  test('a token refresh or the same tutor again keeps the data', () async {
    await storage.saveTokens(access: token('a'), refresh: 'r');
    await container.read(recorderStudentsProvider.future);
    await storage.saveTokens(access: token('a'), refresh: 'r2');
    await storage.clearTokens();
    await storage.saveTokens(access: token('a'), refresh: 'r3');
    await container.read(recorderStudentsProvider.future);
    expect(recorder.calls, 1);
    expect(storage.accountChanges.value, 0);
  });
}
