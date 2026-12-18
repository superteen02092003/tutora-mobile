import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tutora/core/errors/app_exception.dart';
import 'package:tutora/core/errors/failure.dart';
import 'package:tutora/core/network/api_client.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/features/auth/domain/repositories/auth_repository.dart';
import 'package:tutora/features/auth/domain/usecases/register_tutor_usecase.dart';
import 'package:tutora/features/auth/presentation/controllers/register_controller.dart';
import 'package:tutora/features/auth/presentation/pages/register_page.dart';

/// S1-2: a sign-up still waiting for its code opens the code screen.
class _PendingRepo implements AuthRepository {
  @override
  Future<Result<String>> registerTutor({
    required String fullName,
    required String phone,
    required String password,
  }) async => (
    data: null,
    failure: const ServerFailure('Đang chờ xác thực.', 'signup_pending'),
  );

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeController extends RegisterController {
  _FakeController() : super(RegisterTutorUseCase(_PendingRepo()));

  void fail(String message, {String? code}) =>
      state = RegisterError(message, code: code, phone: '0901234567');
}

void main() {
  test('the server error code is kept on the exception', () {
    final e = mapDioException(
      DioException(
        requestOptions: RequestOptions(path: '/auth/register'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/auth/register'),
          statusCode: 400,
          data: {
            'message': 'Đang chờ xác thực.',
            'error': {'code': 'signup_pending'},
          },
        ),
      ),
    );
    expect(e, isA<ServerException>());
    expect((e as ServerException).code, 'signup_pending');
  });

  test('the controller passes the code and phone on', () async {
    final c = RegisterController(RegisterTutorUseCase(_PendingRepo()));
    await c.register(
      fullName: 'GS Một',
      phone: '0901234567',
      password: 'abcd1234',
    );
    final s = c.state;
    expect(s, isA<RegisterError>());
    expect((s as RegisterError).code, 'signup_pending');
    expect(s.phone, '0901234567');
  });

  Future<(List<OtpArgs>, _FakeController)> pumpPage(WidgetTester t) async {
    final opened = <OtpArgs>[];
    final controller = _FakeController();
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const RegisterPage()),
        GoRoute(
          path: AppRoutes.otp,
          builder: (_, state) {
            opened.add(state.extra! as OtpArgs);
            return const Scaffold(body: Text('otp'));
          },
        ),
      ],
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          registerControllerProvider.overrideWith((_) => controller),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await t.pump();
    return (opened, controller);
  }

  testWidgets('signup_pending opens the code screen for that phone', (
    t,
  ) async {
    final (opened, controller) = await pumpPage(t);
    controller.fail('Đang chờ xác thực.', code: 'signup_pending');
    await t.pumpAndSettle(const Duration(seconds: 5));
    expect(opened, hasLength(1));
    expect(opened.single.phone, '0901234567');
    expect(opened.single.mode, OtpMode.register);
  });

  testWidgets('another error stays on the page', (t) async {
    final (opened, controller) = await pumpPage(t);
    controller.fail('Lỗi khác.');
    await t.pumpAndSettle(const Duration(seconds: 5));
    expect(opened, isEmpty);
  });
}
