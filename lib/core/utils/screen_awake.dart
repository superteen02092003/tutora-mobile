import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('toptutor/screen');

/// Giữ màn hình sáng ([on]) trong lúc gia sư đọc mà không chạm màn hình: máy để
/// tự tắt sau 30 giây sẽ ngắt bản đọc giữa chừng. Phần máy ở MainActivity
/// (Android) và AppDelegate (iOS). Hỏng thì bỏ qua, chỉ mất tiện.
Future<void> setScreenAwake({required bool on}) async {
  try {
    await _channel.invokeMethod<void>('keepOn', on);
  } on Object catch (e) {
    debugPrint('[screen] keepOn failed: ${e.runtimeType}');
  }
}
