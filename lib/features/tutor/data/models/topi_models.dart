/// Mô hình dữ liệu Topi v1 (kế hoạch trước buổi, gợi ý cho gia sư, kỹ năng).
///
/// Backend trả nguyên hình dạng của tutora-ai (snake_case), lọc theo cờ. Mọi
/// trường đều có thể thiếu hoặc null — parse khoan dung, không bao giờ ném lỗi
/// vì một trường lạ. Đọc cả khoá camelCase phòng khi backend đổi cách trả.
library;

Map<String, dynamic>? _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : null;

List<Map<String, dynamic>> _list(Object? v) => v is List
    ? v
          .whereType<Map<dynamic, dynamic>>()
          .map((e) => e.cast<String, dynamic>())
          .toList()
    : const [];

/// Đọc khoá snake_case, rơi về camelCase.
Object? _get(Map<String, dynamic> j, String snake) {
  if (j.containsKey(snake)) return j[snake];
  final camel = snake.replaceAllMapped(
    RegExp('_([a-z])'),
    (m) => m.group(1)!.toUpperCase(),
  );
  return j[camel];
}

String? _str(Map<String, dynamic> j, String k) {
  final v = _get(j, k);
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int? _int(Map<String, dynamic> j, String k) {
  final v = _get(j, k);
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

bool _bool(Map<String, dynamic> j, String k) {
  final v = _get(j, k);
  if (v is bool) return v;
  if (v is String) return v.toLowerCase() == 'true';
  return false;
}

// ── Cờ ───────────────────────────────────────────────────────────────────────

/// `GET /recording/app/topi/flags` — mặc định tắt hết.
class TopiFlags {
  const TopiFlags({
    this.report = false,
    this.plan = false,
    this.tips = false,
    this.skills = false,
  });

  factory TopiFlags.fromJson(Map<String, dynamic> j) => TopiFlags(
    report: _bool(j, 'report'),
    plan: _bool(j, 'plan'),
    tips: _bool(j, 'tips'),
    skills: _bool(j, 'skills'),
  );

  static const off = TopiFlags();

  final bool report;
  final bool plan;
  final bool tips;
  final bool skills;

  bool get any => report || plan || tips || skills;
}

// ── Mức kỹ năng ──────────────────────────────────────────────────────────────

/// Bốn mức của bộ phát hiện kỹ năng, thứ tự từ thấp lên cao.
enum TopiLevel {
  toDo('to_do'),
  improving('improving'),
  standard('standard'),
  mastered('mastered');

  const TopiLevel(this.wire);

  final String wire;

  static TopiLevel? parse(String? v) {
    if (v == null) return null;
    final s = v.trim().toLowerCase().replaceAll('-', '_');
    for (final l in values) {
      if (l.wire == s || l.name.toLowerCase() == s.replaceAll('_', '')) {
        return l;
      }
    }
    return null;
  }
}

// ── Kế hoạch trước buổi (plan) ───────────────────────────────────────────────

/// topi-v2 ghi mốc là chữ `t` ("0:31:19"), không có `ts`.
int? _clockSeconds(String? t) {
  final parts = t?.split(':').map(int.tryParse).toList();
  if (parts == null || parts.contains(null)) return null;
  return parts.fold<int>(0, (sum, p) => sum * 60 + p!);
}

class TopiGap {
  const TopiGap({
    required this.rank,
    this.node,
    this.title,
    this.wrong,
    this.right,
    this.role,
    this.seenInLessons,
    this.level,
    this.nameOpen = false,
    this.nodes = const [],
    this.moments = const [],
  });

  factory TopiGap.fromJson(Map<String, dynamic> j, int index) => TopiGap(
    rank: _int(j, 'rank') ?? index + 1,
    node: _str(j, 'node'),
    title: _str(j, 'title'),
    wrong: _str(j, 'wrong') ?? _str(j, 'mistake'),
    right: _str(j, 'right'),
    role: _str(j, 'role'),
    seenInLessons: _int(j, 'seen_in_lessons'),
    level: TopiLevel.parse(_str(j, 'level')),
    nameOpen: _list(_get(j, 'names')).length > 1,
    nodes: {
      ?_str(j, 'node'),
      for (final n in _list(_get(j, 'names'))) ?_str(n, 'node'),
    }.toList(),
    moments: [
      for (final m in _list(_get(j, 'moments'))) ?_clockSeconds(_str(m, 't')),
    ],
  );

  final int rank;
  final String? node;
  final String? title;
  final String? wrong;
  final String? right;

  /// focus | next | watch
  final String? role;
  final int? seenInLessons;

  /// Không có trong hợp đồng v1 — đọc nếu backend gắn thêm.
  final TopiLevel? level;

  /// Các lần đọc cùng thấy em vướng nhưng gọi tên kỹ năng khác nhau (`names`): tiêu đề đã ghi hai khả năng.
  final bool nameOpen;

  /// Mã của mọi kỹ năng lỗ hổng này có thể là (`node` và `names`).
  final List<String> nodes;

  /// Giây của từng lúc em vướng, tính từ đầu buổi.
  final List<int> moments;
}

class TopiAsk {
  const TopiAsk({this.say, this.problem, this.answer, this.verified});

  factory TopiAsk.fromJson(Map<String, dynamic> j) => TopiAsk(
    say: _str(j, 'say'),
    problem: _str(j, 'problem'),
    answer: _str(j, 'answer'),
    verified: switch (_get(j, 'verified')) {
      final bool b => b,
      _ => null,
    },
  );

  final String? say;
  final String? problem;
  final String? answer;
  final bool? verified;

  bool get isEmpty => say == null && problem == null;
}

class TopiStep {
  const TopiStep({required this.name, this.minutes, this.asks = const []});

  factory TopiStep.fromJson(Map<String, dynamic> j) => TopiStep(
    name: (_str(j, 'name') ?? '').toLowerCase(),
    minutes: _int(j, 'minutes'),
    asks: _list(
      _get(j, 'asks'),
    ).map(TopiAsk.fromJson).where((a) => !a.isEmpty).toList(),
  );

  /// check | homework | memory | warmup
  final String name;
  final int? minutes;
  final List<TopiAsk> asks;
}

class TopiPlan {
  const TopiPlan({
    this.gaps = const [],
    this.steps = const [],
    this.runsRead,
    this.runsAsked,
  });

  factory TopiPlan.fromJson(Map<String, dynamic> j) {
    final gaps = _list(_get(j, 'gaps'));
    final runs = _map(_get(j, 'runs'));
    return TopiPlan(
      gaps: [for (var i = 0; i < gaps.length; i++) TopiGap.fromJson(gaps[i], i)]
        ..sort((a, b) => a.rank.compareTo(b.rank)),
      steps: _steps(j),
      runsRead: runs == null ? null : _int(runs, 'read'),
      runsAsked: runs == null ? null : _int(runs, 'asked'),
    );
  }

  /// v1 sends `steps`; v2 sends only `check` (the next lesson's check
  /// questions with answers): make it one 'check' step the screen can draw.
  static List<TopiStep> _steps(Map<String, dynamic> j) {
    final steps = _list(_get(j, 'steps')).map(TopiStep.fromJson).toList();
    if (steps.isNotEmpty) return steps;
    final check = TopiStep.fromJson({
      'name': 'check',
      'asks': _get(j, 'check'),
    });
    return check.asks.isEmpty ? steps : [check];
  }

  /// Topi đọc một buổi nhiều lần rồi bỏ phiếu (`runs`); thiếu lần đọc thì kết quả kém chắc hơn.
  final int? runsRead;
  final int? runsAsked;

  bool get readShort =>
      runsRead != null && runsAsked != null && runsRead! < runsAsked!;

  final List<TopiGap> gaps;
  final List<TopiStep> steps;

  bool get isEmpty => gaps.isEmpty && steps.isEmpty;
}

// ── Gợi ý cho gia sư (tips) ──────────────────────────────────────────────────

class TopiTip {
  const TopiTip({required this.text, this.seg, this.quote, this.ts});

  final String text;
  final int? seg;
  final String? quote;

  /// Giây tính từ đầu buổi của câu trích (`ts`), để hiện "31:05".
  final int? ts;

  static TopiTip? fromJson(Object? v) {
    final j = _map(v);
    if (j == null) return null;
    final text = _str(j, 'text');
    if (text == null) return null;
    return TopiTip(
      text: text,
      seg: _int(j, 'seg'),
      quote: _str(j, 'quote'),
      ts: _int(j, 'ts') ?? _clockSeconds(_str(j, 't')),
    );
  }
}

class TopiTips {
  const TopiTips({this.didWell, this.tryNext, this.talkMore});

  factory TopiTips.fromJson(Map<String, dynamic> j) => TopiTips(
    didWell: TopiTip.fromJson(_get(j, 'did_well')),
    tryNext: TopiTip.fromJson(_get(j, 'try_next')),
    talkMore: TopiTip.fromJson(_get(j, 'talk_more')),
  );

  final TopiTip? didWell;
  final TopiTip? tryNext;
  final TopiTip? talkMore;

  bool get isEmpty => didWell == null && tryNext == null && talkMore == null;
}

// ── Kỹ năng (skills) ─────────────────────────────────────────────────────────

class TopiSkillChange {
  const TopiSkillChange({
    required this.node,
    this.from,
    this.to,
    this.star = false,
  });

  factory TopiSkillChange.fromJson(Map<String, dynamic> j) => TopiSkillChange(
    node: _str(j, 'node') ?? '',
    from: TopiLevel.parse(_str(j, 'from')),
    to: TopiLevel.parse(_str(j, 'to')),
    star: _bool(j, 'star'),
  );

  final String node;
  final TopiLevel? from;
  final TopiLevel? to;
  final bool star;
}

class TopiFirstSeen {
  const TopiFirstSeen({required this.node, this.level});

  factory TopiFirstSeen.fromJson(Map<String, dynamic> j) => TopiFirstSeen(
    node: _str(j, 'node') ?? '',
    level: TopiLevel.parse(_str(j, 'level')),
  );

  final String node;
  final TopiLevel? level;
}

/// Một kỹ năng tìm thấy trong buổi, với mức hiện tại và số sao lên mức.
class TopiSkillItem {
  const TopiSkillItem({
    required this.node,
    required this.level,
    this.name,
    this.stars = 0,
  });

  final String node;
  final String? name;
  final TopiLevel level;
  final int stars;
}

class TopiSkills {
  const TopiSkills({
    this.proposedChanges = const [],
    this.firstSeen = const [],
    this.observedNodes = const [],
    this.names = const {},
  });

  factory TopiSkills.fromJson(Map<String, dynamic> j) {
    final names = <String, String>{};
    final observed = <String>[];
    for (final o in _list(_get(j, 'observations'))) {
      final node = _str(o, 'node');
      if (node == null) continue;
      if (!observed.contains(node)) observed.add(node);
      final name = _str(o, 'name_vi') ?? _str(o, 'name');
      if (name != null) names[node] = name;
    }
    final changes = _list(
      _get(j, 'proposed_changes'),
    ).map(TopiSkillChange.fromJson).where((c) => c.node.isNotEmpty).toList();
    final first = _list(
      _get(j, 'first_seen'),
    ).map(TopiFirstSeen.fromJson).where((f) => f.node.isNotEmpty).toList();
    for (final m in [
      ..._list(_get(j, 'proposed_changes')),
      ..._list(_get(j, 'first_seen')),
    ]) {
      final node = _str(m, 'node');
      final name = _str(m, 'name_vi') ?? _str(m, 'name');
      if (node != null && name != null) names[node] = name;
    }
    return TopiSkills(
      proposedChanges: changes,
      firstSeen: first,
      observedNodes: observed,
      names: names,
    );
  }

  final List<TopiSkillChange> proposedChanges;
  final List<TopiFirstSeen> firstSeen;
  final List<String> observedNodes;
  final Map<String, String> names;

  /// Kỹ năng có mức biết được: lần đầu thấy (không sao) và đổi mức (một sao
  /// mỗi bậc lên). Kỹ năng chỉ có quan sát mà chưa có mức thì bỏ qua.
  List<TopiSkillItem> get items {
    final level = <String, TopiLevel>{};
    final stars = <String, int>{};
    for (final f in firstSeen) {
      if (f.level != null) level[f.node] = f.level!;
    }
    for (final c in proposedChanges) {
      if (c.to != null) level[c.node] = c.to!;
      if (c.star) stars[c.node] = (stars[c.node] ?? 0) + 1;
    }
    return [
      for (final e in level.entries)
        TopiSkillItem(
          node: e.key,
          name: names[e.key],
          level: e.value,
          stars: stars[e.key] ?? 0,
        ),
    ]..sort((a, b) => a.node.compareTo(b.node));
  }
}

// ── Kết quả Topi của một buổi ────────────────────────────────────────────────

/// `GET /recording/app/{lessonId}/topi` — chỉ có các phần đang bật cờ; phần
/// tắt hoặc lỗi là null.
class LessonTopi {
  const LessonTopi({this.lessonId, this.plan, this.tips, this.skills});

  factory LessonTopi.fromJson(Map<String, dynamic> j) {
    final plan = _map(_get(j, 'plan'));
    final tips = _map(_get(j, 'tips'));
    final skills = _map(_get(j, 'skills'));
    return LessonTopi(
      lessonId: _str(j, 'lesson_id'),
      plan: plan == null ? null : TopiPlan.fromJson(plan),
      tips: tips == null ? null : TopiTips.fromJson(tips),
      skills: skills == null ? null : TopiSkills.fromJson(skills),
    );
  }

  final String? lessonId;
  final TopiPlan? plan;
  final TopiTips? tips;
  final TopiSkills? skills;
}

// ── Mọi kỹ năng của một học sinh (hồ sơ học sinh, V57-Skills) ───────────────

/// Một kỹ năng toán Topi đã thấy ở học sinh, mức hiện tại và ngày ôn lại
/// (`GET /recording/app/topi/students/{id}/skills`, camelCase).
class TopiPupilSkill {
  const TopiPupilSkill({
    required this.node,
    required this.level,
    this.name,
    this.grade,
    this.firstSeen,
    this.lastChange,
    this.standardSince,
    this.reviewFrom,
    this.lessonsSeen = 0,
  });

  static TopiPupilSkill? fromJson(Map<String, dynamic> j) {
    final node = _str(j, 'node');
    final level = TopiLevel.parse(_str(j, 'level'));
    if (node == null || level == null) return null;
    DateTime? d(String k) => DateTime.tryParse(_str(j, k) ?? '');
    return TopiPupilSkill(
      node: node,
      level: level,
      name: _str(j, 'nameVi'),
      grade: _int(j, 'grade'),
      firstSeen: d('firstSeen'),
      lastChange: d('lastChange'),
      standardSince: d('standardSince'),
      reviewFrom: d('reviewFrom'),
      lessonsSeen: _int(j, 'lessonsSeen') ?? 0,
    );
  }

  final String node;
  final TopiLevel level;
  final String? name;
  final int? grade;
  final DateTime? firstSeen;
  final DateTime? lastChange;
  final DateTime? standardSince;

  /// Chuẩn: ngày sớm nhất kiểm tra lại để lên Vững.
  final DateTime? reviewFrom;
  final int lessonsSeen;

  /// Chuẩn và đã đến hạn kiểm tra lại (tính theo ngày [today]).
  bool reviewDue(DateTime today) =>
      level == TopiLevel.standard &&
      reviewFrom != null &&
      !reviewFrom!.isAfter(DateTime(today.year, today.month, today.day));
}

List<TopiPupilSkill> parsePupilSkills(Map<String, dynamic> j) => _list(
  _get(j, 'skills'),
).map(TopiPupilSkill.fromJson).whereType<TopiPupilSkill>().toList();

/// Một dòng Topi tìm thấy ở buổi của gia sư mà gia sư chưa bấm "Đúng" hay
/// "Không đúng" (`pendingConfirmations`). Từ 2026-12-18 dòng chỉ được tính vào
/// mức và sao sau khi gia sư bấm "Đúng".
class TopiPendingRow {
  const TopiPendingRow({
    required this.lessonId,
    required this.rowId,
    required this.node,
    this.lessonDate,
    this.name,
    this.fromLevel,
    this.toLevel,
    this.firstSeen = false,
    this.exercise,
  });

  static TopiPendingRow? fromJson(Map<String, dynamic> j) {
    final lessonId = _str(j, 'lessonId');
    final rowId = _str(j, 'rowId');
    final node = _str(j, 'node');
    if (lessonId == null || rowId == null || node == null) return null;
    return TopiPendingRow(
      lessonId: lessonId,
      rowId: rowId,
      node: node,
      lessonDate: DateTime.tryParse(_str(j, 'lessonDate') ?? ''),
      name: _str(j, 'nameVi'),
      fromLevel: TopiLevel.parse(_str(j, 'fromLevel')),
      toLevel: TopiLevel.parse(_str(j, 'toLevel')),
      firstSeen: _bool(j, 'firstSeen'),
      exercise: _str(j, 'exercise'),
    );
  }

  final String lessonId;

  /// Id của dòng trong "Kỹ năng tìm thấy trong buổi".
  final String rowId;
  final String node;

  /// Ngày học (giờ Việt Nam).
  final DateTime? lessonDate;
  final String? name;

  /// Null khi lần đầu gặp.
  final TopiLevel? fromLevel;
  final TopiLevel? toLevel;
  final bool firstSeen;

  /// Đề bài ngắn (tối đa 120 ký tự).
  final String? exercise;

  String get title => name ?? node;
}

/// `GET /recording/app/topi/students/{id}/skills`: các kỹ năng đã tính, và các
/// dòng đang chờ gia sư xác nhận (chưa tính).
class TopiPupilSkills {
  const TopiPupilSkills({
    this.skills = const [],
    this.pending = const [],
    int? pendingCount,
  }) : _pendingCount = pendingCount;

  factory TopiPupilSkills.fromJson(Map<String, dynamic> j) => TopiPupilSkills(
    skills: parsePupilSkills(j),
    pending: _list(
      _get(j, 'pendingConfirmations'),
    ).map(TopiPendingRow.fromJson).whereType<TopiPendingRow>().toList(),
    pendingCount: _int(j, 'pendingCount'),
  );

  /// Cờ `skills` tắt, backend cũ hoặc lỗi mạng.
  static const none = TopiPupilSkills();

  final List<TopiPupilSkill> skills;

  /// Cũ nhất trước.
  final List<TopiPendingRow> pending;
  final int? _pendingCount;

  int get pendingCount => _pendingCount ?? pending.length;

  /// Lỗ hổng trong kế hoạch của buổi [lessonId] đã được gia sư bấm "Đúng" chưa
  /// (quyết định 2026-12-18): kỹ năng đã có mức và dòng của nó ở buổi đó không
  /// còn chờ. Lỗ hổng có hai tên: một trong hai là đủ.
  bool counts(TopiGap gap, String lessonId) => gap.nodes.any(
    (n) =>
        skills.any((s) => s.node == n) &&
        !pending.any((r) => r.lessonId == lessonId && r.node == n),
  );
}
