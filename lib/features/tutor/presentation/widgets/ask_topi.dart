import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tutora/core/constants/tutor_colors.dart';
import 'package:tutora/core/theme/tutor_design.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/widgets/canvas_ui.dart';

/// Lối vào "Hỏi Topi" (canvas 2026-12-10). Topi chat chưa có trong app: tạm
/// báo "sắp có" để gia sư biết nút này dẫn tới đâu.
void openAskTopi(BuildContext context, {TopiGap? gap}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(
        content: Text(
          'Hỏi Topi sắp có: Topi trả lời từ bản ghi buổi học, kèm mốc giờ '
          'và câu trích.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
}

/// Nút viền tròn "Hỏi Topi …" của canvas.
class AskTopiButton extends StatelessWidget {
  const AskTopiButton({required this.label, required this.onPressed, super.key});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 46,
    width: double.infinity,
    child: OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: TutorColors.ink,
        side: const BorderSide(color: TutorColors.ink),
        shape: const StadiumBorder(),
        textStyle: TutorType.action().copyWith(fontSize: 15),
      ),
      child: Text(label),
    ),
  );
}

/// "Dành cho bạn" trên màn duyệt báo cáo (canvas 2026-12-10): chỉ gia sư thấy.
/// Hiện lỗ hổng trọng tâm của buổi và lối vào "Hỏi Topi về lỗ hổng này"; mọi
/// thứ khác (gợi ý, các lỗ hổng phụ) đi qua Topi chat. Tự ẩn khi chưa có.
class TutorOnlyFocusSection extends ConsumerWidget {
  const TutorOnlyFocusSection({required this.lessonId, super.key});

  final String lessonId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(topiFlagsNowProvider);
    if (!flags.plan) return const SizedBox.shrink();
    final plan = ref.watch(lessonTopiProvider(lessonId)).valueOrNull?.plan;
    TopiGap? focus;
    for (final g in plan?.gaps ?? const <TopiGap>[]) {
      if (g.role == 'focus') focus ??= g;
    }
    focus ??= plan?.gaps.firstOrNull;
    final title = focus?.title;
    if (focus == null || title == null) return const SizedBox.shrink();
    final seen = focus.seenInLessons ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        Text('Dành cho bạn', style: TutorType.sectionTitle()),
        const SizedBox(height: 2),
        Text(
          'Chỉ bạn thấy phần này, phụ huynh không nhận.',
          style: TutorType.caption(color: TutorColors.ink3),
        ),
        const SizedBox(height: 10),
        DecoratedBox(
          decoration: TutorSurface.sage(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          'Lỗ hổng trọng tâm',
                          if (focus.node != null) focus.node!,
                        ].join(' · '),
                        style: TutorType.rowSub(),
                      ),
                    ),
                    const CanvasAiDraftTag(onSage: true),
                  ],
                ),
                const SizedBox(height: 6),
                Text(title, style: TutorType.body()),
                if (seen > 1) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Gặp ở $seen buổi',
                    style: TutorType.caption(color: TutorColors.ink3),
                  ),
                ],
                const SizedBox(height: 12),
                AskTopiButton(
                  label: 'Hỏi Topi về lỗ hổng này',
                  onPressed: () => openAskTopi(context, gap: focus),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
