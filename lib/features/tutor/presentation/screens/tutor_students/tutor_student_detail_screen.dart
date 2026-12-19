import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tutora/core/constants/tutor_colors.dart';
import 'package:tutora/core/router/app_routes.dart';
import 'package:tutora/core/router/route_observer.dart';
import 'package:tutora/core/theme/tutor_design.dart';
import 'package:tutora/features/tutor/data/datasources/recorder_datasource.dart';
import 'package:tutora/features/tutor/data/models/recorder_models.dart';
import 'package:tutora/features/tutor/data/models/topi_models.dart';
import 'package:tutora/features/tutor/presentation/providers/lesson_recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/recorder_provider.dart';
import 'package:tutora/features/tutor/presentation/providers/topi_provider.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/import_recording.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/recording_target.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/topi_before_lesson_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/topi_chat_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_recorder/tutor_recording_detail_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_journal_screen.dart';
import 'package:tutora/features/tutor/presentation/screens/tutor_students/tutor_student_form_screen.dart';
import 'package:tutora/features/tutor/presentation/widgets/canvas_ui.dart';
import 'package:tutora/features/tutor/presentation/widgets/consent_text_dialog.dart';
import 'package:tutora/features/tutor/presentation/widgets/course_renew.dart';
import 'package:tutora/features/tutor/presentation/widgets/recorded_lesson_tile.dart';
import 'package:tutora/features/tutor/presentation/widgets/topi_pupil_skills.dart';
import 'package:tutora/features/tutor/presentation/widgets/topi_ui.dart';

/// Hồ sơ một học sinh ngoài nền tảng (canvas V5.6 Pupil): tên + lớp, kỹ năng,
/// lỗ hổng, từng buổi học, phụ huynh + lịch, đồng ý ghi âm và nút ghi âm.
///
/// Tự tải lại (quyết định 2026-12-18) khi gia sư quay về từ màn khác (vd. báo
/// cáo), khi app trở lại từ nền, và khi có push báo cáo xong (`refreshOnPush`).
/// Chỉ tải lại các buổi và kỹ năng của học sinh này.
class TutorStudentDetailScreen extends ConsumerStatefulWidget {
  const TutorStudentDetailScreen({required this.studentId, super.key});

  final String studentId;

  static Future<void> open(BuildContext context, String studentId) =>
      Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          builder: (_) => TutorStudentDetailScreen(studentId: studentId),
        ),
      );

  @override
  ConsumerState<TutorStudentDetailScreen> createState() =>
      _TutorStudentDetailScreenState();
}

class _TutorStudentDetailScreenState
    extends ConsumerState<TutorStudentDetailScreen>
    with RouteAware {
  late final AppLifecycleListener _lifecycle;
  PageRoute<dynamic>? _route;

  String get studentId => widget.studentId;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        // Phụ huynh có thể đã đồng ý ghi âm trong lúc app ở nền.
        ref.invalidate(recorderStudentsProvider);
        _reload();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute && route != _route) {
      if (_route != null) appRouteObserver.unsubscribe(this);
      _route = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _lifecycle.dispose();
    super.dispose();
  }

  /// Quay về từ màn phía trên (báo cáo, phân tích, nhật ký…).
  @override
  void didPopNext() => _reload();

  /// Các buổi, kỹ năng và dòng chờ xác nhận của học sinh này. Dữ liệu cũ vẫn
  /// hiện trong lúc tải.
  void _reload() {
    ref
      ..invalidate(recorderStudentLessonsProvider(studentId))
      ..invalidate(pupilSkillsProvider(studentId));
  }

  @override
  Widget build(BuildContext context) {
    final students =
        ref.watch(recorderStudentsProvider).valueOrNull ?? const [];
    RecorderStudentDto? s;
    for (final x in students) {
      if (x.studentId == studentId) s = x;
    }
    final lessons = ref.watch(recorderStudentLessonsProvider(studentId));

    if (s == null) {
      return Scaffold(
        backgroundColor: TutorColors.bg,
        body: DecoratedBox(
          decoration: TutorSurface.paper,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    TutorSurface.gutter,
                    16,
                    TutorSurface.gutter,
                    0,
                  ),
                  child: CanvasBackButton(
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final student = s;

    Future<void> edit() async {
      await TutorStudentFormScreen.open(context, student: student);
      // Đã xoá học sinh ở form → màn hồ sơ không còn gì để xem.
      final list = await ref.read(recorderStudentsProvider.future);
      if (!list.any((x) => x.studentId == studentId) && context.mounted) {
        await Navigator.of(context).maybePop();
      }
    }

    const gutter = EdgeInsets.symmetric(horizontal: TutorSurface.gutter);

    return Scaffold(
      backgroundColor: TutorColors.bg,
      // "Hỏi Topi" nổi trên hồ sơ học sinh: hỏi về em qua mọi buổi; nhắc ngày trong câu hỏi
      // ("buổi 4/12") thì Topi đọc bản ghi buổi đó. Đặt trên chân màn ghi âm.
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 150),
        child: FloatingActionButton.extended(
          heroTag: 'ask-topi-$studentId',
          onPressed: () => TopiChatScreen.open(
            context,
            TopiChatArgs(studentId: studentId, subtitle: student.fullName),
          ),
          backgroundColor: TutorColors.primary,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.chat_bubble_outline_rounded),
          label: const Text('Hỏi Topi'),
        ),
      ),
      body: DecoratedBox(
        decoration: TutorSurface.paper,
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: RefreshIndicator(
                  color: TutorColors.ink2,
                  onRefresh: () async {
                    ref
                      ..invalidate(recorderStudentsProvider)
                      ..invalidate(recorderStudentLessonsProvider(studentId))
                      // Topi có thể đã chạy lại: tải lại kế hoạch và kỹ năng.
                      ..invalidate(lessonTopiProvider)
                      ..invalidate(pupilSkillsProvider(studentId));
                  },
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      _Top(
                        onBack: () => Navigator.of(context).maybePop(),
                        onEdit: edit,
                      ),
                      _Identity(student: student),
                      ...lessons.when<List<Widget>>(
                        loading: () => [
                          const Padding(
                            padding: EdgeInsets.all(28),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        ],
                        error: (_, _) => [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              TutorSurface.gutter,
                              20,
                              TutorSurface.gutter,
                              0,
                            ),
                            child: Text(
                              'Không tải được danh sách buổi. Kéo xuống để thử lại.',
                              style: TutorType.rowSub(),
                            ),
                          ),
                        ],
                        data: (list) {
                          final now = DateTime.now();
                          // Sắp tới: 3 buổi đã lên lịch gần nhất, tăng dần theo giờ.
                          final upcoming =
                              list
                                  .where(
                                    (l) =>
                                        l.status == 'scheduled' &&
                                        (l.scheduledEnd ?? l.when ?? now)
                                            .isAfter(now),
                                  )
                                  .toList()
                                ..sort((a, b) => a.when!.compareTo(b.when!));
                          // Đã ghi: mới nhất trước.
                          final recorded =
                              list
                                  .where((l) => l.status != 'scheduled')
                                  .toList()
                                ..sort(
                                  (a, b) =>
                                      (b.when ?? now).compareTo(a.when ?? now),
                                );
                          // Topi v1: buổi đã có báo cáo gần nhất — kế hoạch của
                          // nó dành cho buổi tới, kỹ năng của nó là ảnh chụp gần
                          // nhất. Các widget Topi tự ẩn khi cờ tắt.
                          final latestReported = latestReportedLesson(recorded);
                          return [
                            if (latestReported != null)
                              Padding(
                                padding: gutter,
                                child: PupilSkillsCard(
                                  studentId: student.studentId,
                                  studentName: student.fullName,
                                  fallbackLessonId: latestReported.lessonId,
                                ),
                              ),
                            // Dòng Topi tìm thấy chưa được chốt: chưa tính vào
                            // mức ở trên. Tự ẩn khi không có.
                            Padding(
                              padding: gutter,
                              child: PupilPendingSkills(
                                studentId: student.studentId,
                                onOpen: (row) =>
                                    TutorRecordingDetailScreen.open(
                                      context,
                                      RecordingDetailArgs(
                                        recordingId: row.lessonId,
                                        studentName: student.fullName,
                                        initialTab: 0,
                                        skillRowId: row.rowId,
                                      ),
                                    ),
                              ),
                            ),
                            // Gợi ý trước buổi luôn hiện khi đã có buổi có báo
                            // cáo — kể cả khi chưa lên lịch buổi tới.
                            if (latestReported != null)
                              _GapsBlock(
                                studentId: student.studentId,
                                planFrom: latestReported.when,
                                args: BeforeLessonArgs(
                                  lessonId: latestReported.lessonId,
                                  studentName: student.fullName,
                                  nextLessonAt: upcoming.firstOrNull?.when,
                                  studentId: student.studentId,
                                ),
                              ),
                            // Chuẩn → Vững: kỹ năng đến hạn kiểm tra lại.
                            Padding(
                              padding: gutter,
                              child: PupilReviewRow(
                                studentId: student.studentId,
                                studentName: student.fullName,
                              ),
                            ),
                            if (upcoming.isNotEmpty) ...[
                              const _SectionTitle('Sắp tới'),
                              Padding(
                                padding: gutter,
                                child: Column(
                                  children: [
                                    for (
                                      var i = 0;
                                      i < upcoming.length && i < 3;
                                      i++
                                    )
                                      _LessonTile(
                                        lesson: upcoming[i],
                                        studentName: student.fullName,
                                        subtitle: student.subtitle,
                                        first: i == 0,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            _SectionTitle(
                              'Từng buổi học',
                              action: 'Nhật ký →',
                              onAction: () => unawaited(
                                TutorJournalScreen.open(
                                  context,
                                  studentId,
                                  student.fullName,
                                ),
                              ),
                            ),
                            Padding(
                              padding: gutter,
                              child: recorded.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        'Chưa có buổi nào. Bấm "Ghi âm buổi học" khi bắt đầu dạy.',
                                        style: TutorType.rowSub(),
                                      ),
                                    )
                                  : Column(
                                      children: [
                                        for (final l in recorded)
                                          RecordedLessonTile(
                                            lesson: l,
                                            studentName: student.fullName,
                                          ),
                                        Container(
                                          decoration: BoxDecoration(
                                            border: Border(
                                              top: TutorSurface.rule,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ];
                        },
                      ),
                      const _SectionTitle('Phụ huynh và lịch học'),
                      Padding(
                        padding: gutter,
                        child: Column(
                          children: [
                            _Row(
                              first: true,
                              icon: Icons.person_outline_rounded,
                              title: student.parentName?.isNotEmpty ?? false
                                  ? student.parentName!
                                  : 'Chưa có tên phụ huynh',
                              sub: student.parentPhone?.isNotEmpty ?? false
                                  ? 'Phụ huynh · ${student.parentPhone}'
                                  : 'Chưa có SĐT — chưa gửi được báo cáo qua Zalo',
                              warn: student.parentPhone?.isEmpty ?? true,
                            ),
                            _Row(
                              icon: Icons.event_repeat_rounded,
                              title: student.schedule.isEmpty
                                  ? 'Chưa có lịch học'
                                  : RecorderScheduleSlot.summary(
                                      student.schedule,
                                    ),
                              sub: student.schedule.isEmpty
                                  ? 'Bấm Sửa để thêm lịch — buổi học sẽ hiện trong tab Bài học'
                                  : [
                                      _range(student),
                                      ?courseStatusText(student),
                                    ].join(' · '),
                              warn:
                                  student.schedule.isEmpty ||
                                  const {
                                    CourseStatus.ended,
                                    CourseStatus.endingSoon,
                                  }.contains(student.courseStatus()),
                            ),
                            if (student.courseStatus() ==
                                CourseStatus.ended) ...[
                              const SizedBox(height: 8),
                              CourseRenewPanel(student: student),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _BottomBar(
                student: student,
                onRecord: student.isDeclined
                    ? null
                    : () => startStudentRecording(context, ref, student),
                onImport: student.isDeclined
                    ? null
                    : () => importRecordingForStudent(context, ref, student),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hàng đầu: nút quay lại tròn, "Hồ sơ học sinh", nút Sửa.
class _Top extends StatelessWidget {
  const _Top({required this.onBack, required this.onEdit});

  final VoidCallback onBack;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      TutorSurface.gutter,
      16,
      TutorSurface.gutter - 8,
      0,
    ),
    child: Row(
      children: [
        CanvasBackButton(onTap: onBack),
        const Spacer(),
        Text('Hồ sơ học sinh', style: TutorType.rowSub()),
        const SizedBox(width: 4),
        TextButton(
          onPressed: onEdit,
          style: TextButton.styleFrom(
            foregroundColor: TutorColors.ink,
            minimumSize: const Size(44, 44),
            shape: const StadiumBorder(),
          ),
          child: Text('Sửa', style: TutorType.action()),
        ),
      ],
    ),
  );
}

/// Avatar chữ cái đầu + tên lớn + "Toán · Lớp 8".
class _Identity extends StatelessWidget {
  const _Identity({required this.student});

  final RecorderStudentDto student;

  String get _initials {
    final words = student.fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return '?';
    final picked = words.length == 1
        ? [words.first]
        : words.sublist(words.length - 2);
    return picked.map((w) => w.characters.first.toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      TutorSurface.gutter,
      14,
      TutorSurface.gutter,
      0,
    ),
    child: Row(
      children: [
        ExcludeSemantics(
          child: Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: TutorColors.ink,
              shape: BoxShape.circle,
            ),
            child: Text(
              _initials,
              style: TutorType.display(
                size: 20,
                weight: FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                student.fullName,
                style: TutorType.display(size: 26, weight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                student.subtitle.isEmpty ? 'Ngoài nền tảng' : student.subtitle,
                style: TutorType.rowSub(),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.action, this.onAction});

  final String text;

  /// Liên kết chữ xám bên phải ("Nhật ký →").
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      TutorSurface.gutter,
      22,
      action == null ? TutorSurface.gutter : TutorSurface.gutter - 10,
      6,
    ),
    child: action == null
        ? Text(text, style: TutorType.sectionTitle())
        : Row(
            children: [
              Expanded(child: Text(text, style: TutorType.sectionTitle())),
              InkWell(
                onTap: onAction,
                borderRadius: BorderRadius.circular(22),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Center(
                      widthFactor: 1,
                      child: Text(action!, style: TutorType.rowSub()),
                    ),
                  ),
                ),
              ),
            ],
          ),
  );
}

String _gapLabel(String? role, int number) => switch (role) {
  'focus' => 'Ưu tiên $number · luyện ngay',
  'next' => 'Ưu tiên $number · tiếp theo',
  'watch' => 'Ưu tiên $number · chỉ theo dõi',
  _ => 'Ưu tiên $number',
};

int _dots(TopiLevel l) => switch (l) {
  TopiLevel.toDo => 1,
  TopiLevel.improving => 2,
  TopiLevel.standard => 3,
  TopiLevel.mastered => 4,
};

/// "Cần luyện tập" (V57-Pupil): thẻ sage dẫn sang Chuẩn bị buổi học, rồi các
/// kỹ năng tiếp theo (mức bằng chữ cạnh chấm), rồi "Ôn lại để lên Vững".
/// Ẩn cả khối khi cờ `plan` tắt hoặc buổi gần nhất chưa có kế hoạch.
/// Chỉ nêu lỗ hổng gia sư đã bấm "Đúng" (quyết định 2026-12-18, Khanh
/// 2026-12-19); lỗ hổng chưa chốt nằm ở "Chờ bạn xác nhận". Chưa có lỗ hổng
/// nào được chốt: chỉ còn thẻ dẫn sang Chuẩn bị buổi học.
class _GapsBlock extends ConsumerWidget {
  const _GapsBlock({
    required this.args,
    required this.studentId,
    this.planFrom,
  });

  final BeforeLessonArgs args;
  final String studentId;

  /// Ngày của buổi đã sinh ra kế hoạch (buổi có báo cáo gần nhất).
  final DateTime? planFrom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(topiFlagsNowProvider).plan) return const SizedBox.shrink();
    final plan = ref.watch(lessonTopiProvider(args.lessonId)).valueOrNull?.plan;
    if (plan == null || plan.isEmpty) return const SizedBox.shrink();

    // Thứ tự như màn Chuẩn bị: lỗ hổng đang luyện, rồi "tiếp theo".
    int rank(TopiGap g) => switch (g.role) {
      'focus' => 0,
      'next' => 1,
      _ => 2,
    };
    // Mọi kỹ năng cần luyện (kể cả "chỉ theo dõi"), đánh số liên tục.
    final pupil =
        ref.watch(pupilSkillsProvider(studentId)).valueOrNull ??
        TopiPupilSkills.none;
    // Cờ `skills` tắt thì gia sư không có chỗ bấm "Đúng": giữ như trước.
    final canConfirm = ref.watch(topiFlagsNowProvider).skills;
    final shown = [
      for (final g in plan.gaps)
        if (!canConfirm || pupil.counts(g, args.lessonId)) g,
    ]..sort((a, b) => rank(a).compareTo(rank(b)));
    // A2 (Michael 16/11): cùng một kỹ năng thì cùng một mức với thẻ kỹ năng.
    final skills = pupil.skills;
    TopiLevel? levelOf(TopiGap g) => gapLevel(g, skills);
    final from = planFrom;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          shown.isEmpty
              ? 'Chuẩn bị buổi tới'
              : 'Cần luyện tập · ${shown.length}',
        ),
        // A2: nói rõ danh sách này lấy từ đâu, khác thẻ kỹ năng ở trên.
        if (shown.isNotEmpty && from != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              TutorSurface.gutter,
              2,
              TutorSurface.gutter,
              0,
            ),
            child: Text(
              'Theo kế hoạch sau buổi ${from.day}/${from.month}',
              style: TutorType.rowSub(),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            TutorSurface.gutter,
            4,
            TutorSurface.gutter,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TopiBeforeLessonEntry(
                args: args,
                levelOf: levelOf,
                gaps: shown,
              ),
              for (var i = 1; i < shown.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  decoration: BoxDecoration(
                    border: Border(
                      top: i == 1 ? BorderSide.none : TutorSurface.rule,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              shown[i].title ?? shown[i].node ?? '—',
                              style: TutorType.body(),
                            ),
                            Text(
                              [
                                _gapLabel(shown[i].role, i + 1),
                                if (levelOf(shown[i]) != null)
                                  topiLevelPlain(levelOf(shown[i])!),
                              ].join(' · '),
                              style: TutorType.rowSub(),
                            ),
                          ],
                        ),
                      ),
                      if (levelOf(shown[i]) != null) ...[
                        const SizedBox(width: 10),
                        CanvasSkillDots(level: _dots(levelOf(shown[i])!)),
                        const SizedBox(width: 6),
                        Text(
                          topiLevelLabel(levelOf(shown[i])!),
                          style: TutorType.caption(
                            color: const Color(0xFF4A514C),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Chân màn: dòng khoá "đồng ý ghi âm", nút "Ghi âm buổi học" và "Nhập file
/// ghi âm" (file ghi bằng máy khác, handoff 2026-12-10).
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.student,
    required this.onRecord,
    required this.onImport,
  });

  final RecorderStudentDto student;
  final VoidCallback? onRecord;
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    final consent = switch (student.consentStatus) {
      'parent_confirmed' => 'Phụ huynh đã xác nhận đồng ý ghi âm',
      'tutor_confirmed' => 'Chờ phụ huynh đồng ý',
      'declined' => 'Phụ huynh từ chối ghi âm',
      _ => 'Chưa có đồng ý ghi âm',
    };
    final ok = student.parentConfirmed;
    final note = ok ? consent : '$consent · chưa ghi âm được';
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        TutorSurface.gutter,
        8,
        TutorSurface.gutter,
        14,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                ok ? Icons.lock_outline_rounded : Icons.mic_off_outlined,
                size: 16,
                color: ok ? TutorColors.ink3 : TutorColors.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  note,
                  style: TutorType.caption(
                    color: ok ? TutorColors.ink3 : TutorColors.warning,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          CanvasCta(
            label: 'Ghi âm buổi học',
            icon: const Icon(Icons.mic_none_rounded, size: 18),
            onPressed: onRecord,
          ),
          const SizedBox(height: 8),
          CanvasCta(
            label: 'Nhập file ghi âm',
            icon: const Icon(Icons.upload_file_rounded, size: 18),
            secondary: true,
            onPressed: onImport,
          ),
        ],
      ),
    );
  }
}

/// "21/09/2026 – 21/12/2026 · 26 buổi"
String _range(RecorderStudentDto s) {
  String d(DateTime x) =>
      '${x.day.toString().padLeft(2, '0')}/${x.month.toString().padLeft(2, '0')}/${x.year}';
  final from = s.scheduleFrom;
  final until = s.scheduleUntil;
  if (from == null) return 'Lịch học hằng tuần';
  if (until == null) return 'Từ ${d(from)} · không giới hạn';
  return '${d(from)} – ${d(until)} · ${countScheduledLessons(s.schedule, from, until)} buổi';
}

/// Phụ huynh phải đồng ý trước khi ghi âm hoặc nhập file ghi âm: chưa có thì
/// hiện lời đồng ý và lưu lại. Trả về học sinh đã cập nhật, null khi gia sư
/// huỷ hoặc chưa lưu được.
Future<RecorderStudentDto?> ensureRecordingConsent(
  BuildContext context,
  WidgetRef ref,
  RecorderStudentDto student,
) async {
  var s = student;
  if (!s.hasConsent || s.needsReconsent) {
    final ok = await showConsentTextDialog(context, askConfirm: true);
    if (ok != true || !context.mounted) return null;
    try {
      s = await ref
          .read(recorderDatasourceProvider)
          .updateStudent(
            s.studentId,
            RecorderStudentInput(
              fullName: s.fullName,
              grade: s.grade,
              subject: s.subject,
              parentName: s.parentName,
              parentPhone: s.parentPhone,
              parentConsent: true,
              note: s.note,
            ),
          );
      reloadRecorderStudentData(ref);
    } on Object {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chưa lưu được đồng ý. Kiểm tra mạng rồi thử lại.'),
          ),
        );
      }
      return null;
    }
  }
  return s;
}

/// Bấm ghi cho học sinh ngoài nền tảng. Chưa có đồng ý thì hỏi gia sư xác nhận
/// trước (lưu lại vào hồ sơ), từ chối thì chặn.
///
/// [onBeforeStart] chạy ngay trước khi mở màn "Đang ghi" — sheet chọn buổi
/// dùng nó để tự đóng, sau khi mọi hộp thoại (cần `ref` còn sống) đã xong.
Future<void> startStudentRecording(
  BuildContext context,
  WidgetRef ref,
  RecorderStudentDto student, {
  VoidCallback? onBeforeStart,
}) async {
  final router = GoRouter.of(context);
  if (ref.read(lessonRecordingProvider).isRecording) {
    final target = ref.read(lessonRecordingProvider.notifier).target;
    onBeforeStart?.call();
    if (target != null) {
      unawaited(router.push(AppRoutes.tutorRecording, extra: target));
    }
    return;
  }

  final s = await ensureRecordingConsent(context, ref, student);
  if (s == null || !context.mounted) return;

  onBeforeStart?.call();
  unawaited(
    router.push(
      AppRoutes.tutorRecording,
      extra: RecordingTarget.fromStudent(s),
    ),
  );
}

/// Buổi sắp tới: hàng kẻ mảnh — ngày nhỏ bên trái, giờ + thời lượng, thẻ
/// trạng thái bên phải.
class _LessonTile extends StatelessWidget {
  const _LessonTile({
    required this.lesson,
    required this.studentName,
    required this.subtitle,
    required this.first,
  });

  final RecorderLessonDto lesson;
  final String studentName;
  final String subtitle;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final d = lesson.when;
    final day = d == null ? '—' : '${d.day}/${d.month}';
    final time = d == null
        ? ''
        : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final label = switch (lesson.status) {
      'sent' =>
        lesson.deliveryStatus == 'sent' ? 'Đã gửi' : 'Đã duyệt · chờ gửi Zalo',
      'awaiting_approval' => 'Chờ duyệt',
      'processing' => 'AI đang viết',
      'failed' => 'Lỗi',
      'recording' || 'uploading' => 'Đang ghi',
      _ => 'Đã lên lịch',
    };
    final recorded = !{
      'scheduled',
      'recording',
      'uploading',
    }.contains(lesson.status);
    final body = Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: Border(top: first ? BorderSide.none : TutorSurface.rule),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 46,
            child: Text(day, style: TutorType.caption(color: TutorColors.ink3)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(time.isEmpty ? '—' : time, style: TutorType.body()),
                if (lesson.durationSec > 0)
                  Text(
                    '${(lesson.durationSec / 60).round()} phút',
                    style: TutorType.rowSub(),
                  ),
              ],
            ),
          ),
          CanvasTag(label),
          if (recorded) ...[const SizedBox(width: 6), const CanvasChevron()],
        ],
      ),
    );
    if (!recorded) return body;
    return InkWell(
      onTap: () => TutorRecordingDetailScreen.open(
        context,
        RecordingDetailArgs(
          recordingId: lesson.lessonId,
          studentName: studentName,
        ),
      ),
      child: body,
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.sub,
    this.warn = false,
    this.first = false,
  });

  final IconData icon;
  final String title;
  final String sub;
  final bool warn;
  final bool first;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 13),
    decoration: BoxDecoration(
      border: Border(top: first ? BorderSide.none : TutorSurface.rule),
    ),
    child: Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: TutorSurface.well(),
          child: Icon(
            icon,
            size: 19,
            color: warn ? TutorColors.warning : TutorColors.ink,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TutorType.body()),
              const SizedBox(height: 1),
              Text(
                sub,
                style: TutorType.rowSub(
                  color: warn ? TutorColors.warning : TutorColors.ink3,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
