import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tutora/core/constants/tutor_colors.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/core/storage/secure_storage.dart';
import 'package:tutora/core/utils/jwt_utils.dart';
import 'package:tutora/features/auth/presentation/controllers/auth_controller.dart';
import 'package:tutora/features/tutor/data/models/voice_sample_text.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/voice_sample_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_voice_sample_screen.dart';

/// Các tài khoản chưa hỏi được ở lần mở app này (mất mạng): cho vào Trang chủ,
/// lần mở sau hỏi lại. Chỉ giữ trong bộ nhớ.
final voiceOnboardingPutOffProvider = Provider<Set<String>>((_) => <String>{});

/// Gia sư [userId] có cần qua bước thu mẫu giọng trước khi vào Trang chủ không.
Future<bool> voiceOnboardingDue(
  SecureStorageService storage,
  Set<String> putOff,
  String userId,
) async =>
    userId.isNotEmpty &&
    !putOff.contains(userId) &&
    !await storage.getVoiceOnboardingDone(userId);

/// Bước thu mẫu giọng ở lần đầu gia sư vào app, ngay sau màn chào mừng (Khánh,
/// 2026-12-17). Khi server bắt buộc mẫu giọng thì không có "Để sau": gia sư thu
/// xong mới vào tiếp, hoặc đăng xuất. Server không bắt buộc thì bỏ qua được.
///
/// Đi thẳng vào Trang chủ khi không có gì để hỏi (đã có mẫu, server cũ, lời đồng
/// ý khác phiên bản), khi gia sư đã có học sinh (họ có thể sắp vào buổi dạy; chỗ
/// thêm học sinh mới vẫn đòi mẫu giọng), và khi server chậm hoặc mất mạng.
class TutorVoiceOnboardingScreen extends ConsumerStatefulWidget {
  const TutorVoiceOnboardingScreen({super.key});

  @override
  ConsumerState<TutorVoiceOnboardingScreen> createState() =>
      _TutorVoiceOnboardingScreenState();
}

class _TutorVoiceOnboardingScreenState
    extends ConsumerState<TutorVoiceOnboardingScreen> {
  static const _patience = Duration(seconds: 8);

  /// Đã biết là cần hỏi: từ đây màn thu giọng tự lo, không tự thoát nữa.
  bool _asking = false;
  bool _required = false;
  bool _leaving = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_patience, () => unawaited(_leave(asked: false)));
    unawaited(_look());
  }

  Future<void> _look() async {
    // Giữ provider sống tới khi màn này đóng.
    final sub = ref.listenManual(voiceSampleStatusProvider, (_, _) {});
    try {
      final status = await ref.read(voiceSampleStatusProvider.future);
      if (!mounted) return;
      if (status == null ||
          status.ready ||
          status.consentVersion != voiceConsentVersion) {
        return await _leave(asked: true);
      }
      final students = await ref.read(recorderStudentsProvider.future);
      if (!mounted || _leaving) return;
      if (students.isNotEmpty) return await _leave(asked: true);
      _timer?.cancel();
      setState(() {
        _asking = true;
        _required = status.required;
      });
    } on Object catch (e) {
      debugPrint('[voice] onboarding: ${e.runtimeType}');
      await _leave(asked: false);
    } finally {
      if (!_asking) sub.close();
    }
  }

  Future<void> _logout() async {
    await ref.read(authControllerProvider.notifier).logout();
    if (mounted) context.go(AppRoutes.login);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// [asked]: gia sư đã trả lời (thu xong hoặc để sau), hoặc không cần hỏi.
  Future<void> _leave({required bool asked}) async {
    if (_leaving) return;
    _leaving = true;
    _timer?.cancel();
    final storage = ref.read(secureStorageProvider);
    final putOff = ref.read(voiceOnboardingPutOffProvider);
    try {
      final token = await storage.getAccessToken();
      final userId = token == null ? '' : parseJwt(token)?.userId ?? '';
      // Luôn ghi vào bộ nhớ: nếu ghi xuống máy hỏng, Trang chủ không đưa gia sư
      // quay lại đây mãi.
      putOff.add(userId);
      if (asked) await storage.setVoiceOnboardingDone(userId);
    } on Object catch (e) {
      debugPrint('[voice] onboarding not saved: ${e.runtimeType}');
    }
    if (mounted) context.go(AppRoutes.tutorHome);
  }

  @override
  Widget build(BuildContext context) {
    if (_asking) {
      return TutorVoiceSampleScreen(
        onFinished: () => unawaited(_leave(asked: true)),
        onLogout: _required ? () => unawaited(_logout()) : null,
      );
    }
    return const Scaffold(
      backgroundColor: TutorColors.bg,
      body: Center(
        child: CircularProgressIndicator(color: TutorColors.primary),
      ),
    );
  }
}
