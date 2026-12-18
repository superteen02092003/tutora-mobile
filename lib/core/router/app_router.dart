import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tutora/core/network/interceptors/auth_interceptor.dart'
    show navigatorKeyProvider;
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/core/router/route_observer.dart';
import 'package:tutora/core/storage/secure_storage.dart';
import 'package:tutora/core/utils/jwt_utils.dart';
import 'package:tutora/features/auth/presentation/pages/forgot_page.dart';
import 'package:tutora/features/auth/presentation/pages/login_page.dart';
import 'package:tutora/features/auth/presentation/pages/otp_page.dart';
import 'package:tutora/features/auth/presentation/pages/register_page.dart';
import 'package:tutora/features/auth/presentation/pages/splash_page.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_home_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_notifications_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_path_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_profile/tutor_profile_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/recording_target.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/topi_before_lesson_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recorded_well_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recorder_entry_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_detail_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_tips_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_report_review_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_voice_onboarding_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_voice_sample_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recordings_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_schedule/tutor_schedule_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_students_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_welcome_screen.dart';
import 'package:tutora/features/tutor/presentation/shell/v2/tutor_shell_v2.dart';

// Auth-only routes — no role guard needed
const Set<String> _publicPaths = {
  AppRoutes.splash,
  AppRoutes.login,
  AppRoutes.register,
  AppRoutes.forgot,
  AppRoutes.otp,
};

bool _isPublic(String path) => _publicPaths.any((p) => path == p);

final appRouterProvider = Provider<GoRouter>((ref) {
  final storage = ref.read(secureStorageProvider);
  final navigatorKey = ref.watch(navigatorKeyProvider);

  return GoRouter(
    navigatorKey: navigatorKey,
    // Hồ sơ học sinh tự tải lại khi gia sư quay về từ màn khác.
    observers: [appRouteObserver],
    initialLocation: AppRoutes.splash,
    debugLogDiagnostics: true,
    redirect: (context, state) async {
      final path = state.matchedLocation;

      // Public pages: never redirect
      if (_isPublic(path)) return null;

      final token = await storage.getAccessToken();

      // No token → login
      if (token == null) return AppRoutes.login;

      final claims = parseJwt(token);

      // Invalid / expired token → login
      if (claims == null || claims.isExpired) return AppRoutes.login;

      // App chỉ dành cho gia sư: vai trò khác về trang đăng nhập (splash và
      // login tự xoá token + báo dùng web tutora.vn).
      if (claims.role != UserRole.tutor) return AppRoutes.login;

      // T1: lần đầu vào Trang chủ trên máy này → màn chào mừng trước.
      if (path == AppRoutes.tutorHome && !await storage.getWelcomeSeen()) {
        return AppRoutes.tutorWelcome;
      }
      // Rồi tới bước thu mẫu giọng, một lần cho mỗi tài khoản, bỏ qua được.
      if (path == AppRoutes.tutorHome &&
          await voiceOnboardingDue(
            storage,
            ref.read(voiceOnboardingPutOffProvider),
            claims.userId,
          )) {
        return AppRoutes.tutorVoiceOnboarding;
      }
      return null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, _) => const SplashPage(),
      ),
      GoRoute(
        path: AppRoutes.login,
        builder: (context, _) => const LoginPage(),
      ),
      GoRoute(
        path: AppRoutes.register,
        builder: (context, _) => const RegisterPage(),
      ),
      GoRoute(
        path: AppRoutes.forgot,
        builder: (context, _) => const ForgotPage(),
      ),
      GoRoute(
        path: AppRoutes.otp,
        builder: (context, state) {
          final args = state.extra as OtpArgs?;
          return OtpPage(
            phone: args?.phone ?? '',
            mode: args?.mode ?? OtpMode.register,
          );
        },
      ),

      // Tutor-only standalone routes
      GoRoute(
        path: AppRoutes.tutorNotifications,
        builder: (context, _) => const TutorNotificationsScreen(),
      ),

      // Hồ sơ (Tôi): màn con đứng riêng, vào từ avatar ở header Trang chủ.
      // Luồng ghi âm — đứng ngoài shell: khi đang ghi, thanh tab biến mất để
      // không ai bấm nhầm sang tab khác giữa buổi.
      GoRoute(
        path: AppRoutes.tutorRecorder,
        // Sheet: trong suốt để trang chủ vẫn nằm phía sau, trượt từ dưới lên.
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          opaque: false,
          barrierColor: Colors.transparent,
          child: const TutorRecorderEntryScreen(),
          transitionsBuilder: (context, animation, _, child) => SlideTransition(
            position:
                Tween(
                  begin: const Offset(0, 1),
                  end: Offset.zero,
                ).animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                ),
            child: child,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.tutorRecording,
        builder: (context, state) {
          return TutorRecordingScreen(target: state.extra! as RecordingTarget);
        },
      ),
      GoRoute(
        path: AppRoutes.tutorRecordingDetail,
        builder: (context, state) => TutorRecordingDetailScreen(
          args: state.extra! as RecordingDetailArgs,
        ),
      ),
      GoRoute(
        path: AppRoutes.tutorReportReview,
        builder: (context, state) =>
            TutorReportReviewScreen(args: state.extra! as ReportReviewArgs),
      ),
      GoRoute(
        path: AppRoutes.tutorRecordedWell,
        builder: (context, state) =>
            TutorRecordedWellScreen(args: state.extra! as RecordedWellArgs),
      ),
      GoRoute(
        path: AppRoutes.tutorBeforeLesson,
        builder: (context, state) =>
            TopiBeforeLessonScreen(args: state.extra! as BeforeLessonArgs),
      ),
      GoRoute(
        path: AppRoutes.tutorRecordingTips,
        builder: (context, _) => const TutorRecordingTipsScreen(),
      ),
      GoRoute(
        path: AppRoutes.tutorVoiceSample,
        builder: (context, _) => const TutorVoiceSampleScreen(),
      ),
      GoRoute(
        path: AppRoutes.tutorVoiceOnboarding,
        builder: (context, _) => const TutorVoiceOnboardingScreen(),
      ),
      GoRoute(
        path: AppRoutes.tutorProfile,
        builder: (context, _) => const TutorProfileScreen(),
      ),
      GoRoute(
        path: AppRoutes.tutorWelcome,
        builder: (context, _) => const TutorWelcomeScreen(),
      ),
      // Danh sách bản ghi âm — màn con (V5.6), mở từ Lộ trình.
      GoRoute(
        path: AppRoutes.tutorRecordings,
        builder: (context, _) => const TutorRecordingsScreen(),
      ),

      // Tutor shell V5.6 — 4 tab: Trang chủ · Lộ trình · Bài học · Học sinh
      StatefulShellRoute.indexedStack(
        builder: (context, _, shell) => TutorShellV2(navigationShell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.tutorHome,
                builder: (context, _) => const TutorHomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.tutorPath,
                builder: (context, _) => const TutorPathScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.tutorSchedule,
                builder: (context, _) => const TutorScheduleScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.tutorStudents,
                builder: (context, _) => const TutorStudentsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
