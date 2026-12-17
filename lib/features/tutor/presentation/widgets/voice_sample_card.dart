import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/core/constants/tutor_colors.dart';
import 'package:tutora/core/storage/secure_storage.dart';
import 'package:tutora/core/theme/tutor_design.dart';
import 'package:tutora/features/tutor/presentation/providers/lesson_recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/voice_sample_provider.dart';

/// Thẻ nhỏ ở chỗ ghi âm, nhắc gia sư thu mẫu giọng. Chỉ hiện khi biết chắc chưa
/// có mẫu; ẩn đi thì 14 ngày sau mới nhắc lại. Không chặn việc ghi âm.
class VoiceSampleCard extends ConsumerWidget {
  const VoiceSampleCard({
    required this.onOpen,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final VoidCallback onOpen;

  /// Khoảng cách quanh thẻ, chỉ có khi thẻ hiện.
  final EdgeInsets padding;

  Future<void> _dismiss(WidgetRef ref) async {
    try {
      await ref
          .read(secureStorageProvider)
          .setVoiceCardDismissedAt(DateTime.now());
    } on Object catch (e) {
      debugPrint('[voice] card not dismissed: ${e.runtimeType}');
    }
    if (ref.context.mounted) ref.invalidate(voiceSampleCardProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(voiceSampleCardProvider).valueOrNull ?? false;
    final recording = ref.watch(
      lessonRecordingProvider.select((s) => s.isRecording),
    );
    if (!show || recording) return const SizedBox.shrink();

    return Padding(
      padding: padding,
      child: Material(
        color: TutorColors.sage,
        borderRadius: BorderRadius.circular(TutorSurface.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
            child: Row(
              children: [
                const Icon(
                  Icons.record_voice_over_outlined,
                  size: 20,
                  color: TutorColors.ink,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Thu mẫu giọng của bạn',
                        style: TutorType.rowTitle(),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Mất một phút, giúp báo cáo phân biệt giọng bạn với '
                        'giọng học sinh.',
                        style: TutorType.rowSub(),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Để sau',
                  onPressed: () => unawaited(_dismiss(ref)),
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: TutorColors.ink3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
