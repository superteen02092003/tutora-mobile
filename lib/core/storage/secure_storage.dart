import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tutora/core/utils/jwt_utils.dart';

const _keyAccessToken = 'access_token';
const _keyRefreshToken = 'refresh_token';
const _keyLiveSessionDeviceId = 'live_session_device_id';
const _keyWelcomeSeen = 'tutor_welcome_seen';
const _keyVoiceCardDismissedAt = 'voice_sample_card_dismissed_at';
const _keyVoiceOnboardingDone = 'voice_onboarding_done_';

final secureStorageProvider = Provider<SecureStorageService>(
  (_) => SecureStorageService(),
);

/// Đổi giá trị khi một tài khoản KHÁC đăng nhập trên máy này. Provider không
/// autoDispose giữ dữ liệu của gia sư phải `ref.watch` nó: đăng xuất chỉ xoá
/// token, nên thiếu nó thì gia sư đăng nhập sau thấy tên, học sinh và lịch của
/// người trước cho tới khi tắt hẳn app.
final accountEpochProvider = Provider<int>((ref) {
  final changes = ref.watch(secureStorageProvider).accountChanges
    ..addListener(ref.invalidateSelf);
  ref.onDispose(() => changes.removeListener(ref.invalidateSelf));
  return changes.value;
});

class SecureStorageService {
  final _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  /// Tăng một mỗi khi token của một tài khoản khác được lưu (không tăng khi làm
  /// mới token, hay khi cùng người đó đăng nhập lại). Xem [accountEpochProvider].
  final ValueNotifier<int> accountChanges = ValueNotifier<int>(0);

  /// Người dùng của token vừa bị xoá, để lần đăng nhập sau biết có đổi người.
  String? _lastUserId;

  Future<String?> _currentUserId() async {
    final token = await getAccessToken();
    return token == null ? null : parseJwt(token)?.userId;
  }

  Future<String?> getAccessToken() => _storage.read(key: _keyAccessToken);
  Future<String?> getRefreshToken() => _storage.read(key: _keyRefreshToken);

  Future<void> saveTokens({
    required String access,
    required String refresh,
  }) async {
    final before = await _currentUserId() ?? _lastUserId;
    await Future.wait([
      _storage.write(key: _keyAccessToken, value: access),
      _storage.write(key: _keyRefreshToken, value: refresh),
    ]);
    final now = parseJwt(access)?.userId;
    _lastUserId = now;
    if (before != null && before != now) accountChanges.value++;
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
    _lastUserId = await _currentUserId() ?? _lastUserId;
    await Future.wait([
      _storage.delete(key: _keyAccessToken),
      _storage.delete(key: _keyRefreshToken),
    ]);
  }
}
