import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _keyAccessToken = 'access_token';
const _keyRefreshToken = 'refresh_token';
const _keyLiveSessionDeviceId = 'live_session_device_id';
const _keyWelcomeSeen = 'tutor_welcome_seen';
const _keyVoiceCardDismissedAt = 'voice_sample_card_dismissed_at';
const _keyVoiceOnboardingDone = 'voice_onboarding_done_';

final secureStorageProvider = Provider<SecureStorageService>(
  (_) => SecureStorageService(),
);

class SecureStorageService {
  final _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  Future<String?> getAccessToken() => _storage.read(key: _keyAccessToken);
  Future<String?> getRefreshToken() => _storage.read(key: _keyRefreshToken);

  Future<void> saveTokens({
    required String access,
    required String refresh,
  }) async {
    await Future.wait([
      _storage.write(key: _keyAccessToken, value: access),
      _storage.write(key: _keyRefreshToken, value: refresh),
    ]);
  }

  /// Persistent device id cho phiên học trực tuyến (UUID .NET "N", 32 hex).
  /// Không xóa khi logout — nhận diện thiết bị, không phải dữ liệu nhạy cảm.
  Future<String?> getLiveSessionDeviceId() =>
      _storage.read(key: _keyLiveSessionDeviceId);

  Future<void> saveLiveSessionDeviceId(String value) =>
      _storage.write(key: _keyLiveSessionDeviceId, value: value);

  /// Màn chào mừng T1 đã xem trên máy này chưa. Không xoá khi đăng xuất.
  Future<bool> getWelcomeSeen() async =>
      (await _storage.read(key: _keyWelcomeSeen)) == '1';

  Future<void> setWelcomeSeen() =>
      _storage.write(key: _keyWelcomeSeen, value: '1');

  /// Tài khoản này đã được hỏi thu mẫu giọng ở lần đầu vào app trên máy này
  /// chưa. Theo tài khoản, và không xoá khi đăng xuất.
  Future<bool> getVoiceOnboardingDone(String userId) async =>
      (await _storage.read(key: '$_keyVoiceOnboardingDone$userId')) == '1';

  Future<void> setVoiceOnboardingDone(String userId) =>
      _storage.write(key: '$_keyVoiceOnboardingDone$userId', value: '1');

  /// Lúc gia sư ẩn thẻ nhắc thu mẫu giọng trên máy này; null khi chưa ẩn.
  Future<DateTime?> getVoiceCardDismissedAt() async => DateTime.tryParse(
    await _storage.read(key: _keyVoiceCardDismissedAt) ?? '',
  );

  Future<void> setVoiceCardDismissedAt(DateTime at) => _storage.write(
    key: _keyVoiceCardDismissedAt,
    value: at.toUtc().toIso8601String(),
  );

  Future<void> clearTokens() async {
    await Future.wait([
      _storage.delete(key: _keyAccessToken),
      _storage.delete(key: _keyRefreshToken),
    ]);
  }
}
