import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/features/tutor/presentation/providers/voice_sample_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_voice_sample_screen.dart';

/// Trước khi thêm học sinh mới: server bắt buộc mẫu giọng mà gia sư chưa có thì
/// mời thu ngay. true = đi tiếp được.
///
/// Không hỏi được server thì cho đi tiếp: server kiểm tra lại lúc lưu và nói lý
/// do.
Future<bool> ensureVoiceSample(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final sub = container.listen(voiceSampleStatusProvider, (_, _) {});
  try {
    if (!await _blocked(container) || !context.mounted) return true;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Thu mẫu giọng trước nhé'),
        content: const Text(
          'TopTutor cần nghe giọng bạn một lần, khoảng một phút, để báo cáo '
          'không nhầm lời bạn với lời học sinh. Xong bước này là thêm được học '
          'sinh.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Đóng'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Thu giọng'),
          ),
        ],
      ),
    );
    if (!(go ?? false) || !context.mounted) return false;
    final navigator = Navigator.of(context, rootNavigator: true);
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => TutorVoiceSampleScreen(onFinished: navigator.pop),
      ),
    );
    return context.mounted && !await _blocked(container);
  } finally {
    sub.close();
  }
}

Future<bool> _blocked(ProviderContainer container) async {
  try {
    final status = await container
        .read(voiceSampleStatusProvider.future)
        .timeout(const Duration(seconds: 8));
    return status?.blocksNewStudent ?? false;
  } on Object catch (e) {
    debugPrint('[voice] gate: ${e.runtimeType}');
    return false;
  }
}
