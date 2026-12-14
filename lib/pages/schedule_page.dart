/// 课表页（纸墨课表 · Paper & Ink）
///
/// 设计：报头（大周次 + 日期 + 朱砂「本周」印章 + 周次刻度尺）→ 星期日期行 →
/// 整周固定一屏的纸签课程格 → 备注 →（宽屏）右侧「今日」时间线侧栏。
///
/// ===== 加载策略（关键，别改）=====
/// 课表**优先读本地缓存**，网络只是兜底（见 `_load`）。
///
/// ===== 本地编辑 =====
/// 用户可点任意格子增删改课程；改动立即落盘，刷新卡片快照并重排提醒。
/// 「是否改过」走 `Timetable.hasLocalEdits()`（local 标记 + serverIds 基线）。
///
/// ===== 手势 =====
/// 横向滑动切换周次：左滑下一周、右滑上一周（进入「指定周」；在「全部」时
/// 以当前周为基准）。课表页自己吃掉横向手势，所以外壳的翻页 PageView 在
/// 本页被禁用（见 shell.dart）。
library;

import 'package:flutter/material.dart';

import '../common/constants.dart';
import '../common/result.dart';
import '../common/week_calc.dart';
import '../data/app_state.dart';
import '../data/pref_store.dart';
import '../data/re_auth_service.dart';
import '../data/section_time_store.dart';
import '../data/semester_calendar_service.dart';
import '../data/timetable_store.dart';
import '../data/week_service.dart';
import '../model/card_layout.dart';
import '../model/models.dart';
import '../network/qz_api.dart';
import '../parser/timetable_parser.dart';
import '../theme/theme.dart';
import '../widgets/calendar_sheet.dart';
import '../widgets/course_editor.dart';
import '../widgets/glass_picker.dart';
import '../widgets/state_views.dart';

/// 等宽数字字体栈（时间 / 教室号 / 周次等）。
const List<String> _kMonoFallback = <String>[
  'RobotoMono',
  'Roboto Mono',
  'Courier New',
  'Consolas',
];

TextStyle _mono({
  double size = 11,
  FontWeight weight = FontWeight.w600,
  Color? color,
  double? height,
  double? letterSpacing,
}) {
  return TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: _kMonoFallback,
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
  );
}

class SchedulePage extends StatefulWidget {
  const SchedulePage({this.onOpenClassroom, super.key});

  /// 打开空教室查询页。由外壳传入（页面自己不知道导航结构）。
  final VoidCallback? onOpenClassroom;

  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage> {
  final AppState _app = AppState.instance;

  bool _loading = true;
  String _error = '';
  String _week = '';
  Timetable? _tt;

  String? _requestedSemester;
  bool _reloadFromServer = false;
  int _requestGeneration = 0;

  /// 星期/日期表头行高度（不参与 5 行均分）。
  static const double _kHeaderH = 46;

  bool _isCurrent(QzApi session, int generation) =>
      mounted &&
      _app.loggedIn &&
      _app.isCurrentSession(session) &&
      generation == _requestGeneration;

  @override
  void initState() {
    super.initState();
    _week = PrefStore.loadLastWeek();
    if (_week.isEmpty) {
      _week = kWeekAuto;
    }
    _load();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _load({bool interactive = false}) async {
    final int generation = ++_requestGeneration;
    final QzApi session = _app.api;
    final String account = _app.account;
    bool current() => _isCurrent(session, generation);
    interactive = interactive || ReAuthService.consumeUserIntent();
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      await SectionTimeStore.load();
      if (!current()) return;
      String semester = _requestedSemester ?? '';
      if (semester.isEmpty) {
        // 「当前学期」以校历 / 提醒用的学期为准：换了新学期之后
        // PrefStore.lastSemester 可能还停在上学期，若继续按它找缓存，
        // 就会永远命中上学期的旧课表、再也不会向服务器拉新课表。
        final String active = _app.reminderSemester;
        final String last = PrefStore.loadLastSemester();
        semester = active.isNotEmpty && active != last ? active : last;
      }
      if (!_reloadFromServer) {
        if (semester.isEmpty) {
          final List<String> terms = await TimetableStore.cachedSemesters(account);
          if (!current()) return;
          if (terms.contains(_app.reminderSemester)) {
            semester = _app.reminderSemester;
          } else if (terms.isNotEmpty) {
            semester = terms.first;
          }
        }
        final Timetable? cached = await TimetableStore.load(account, semester);
        if (!current()) return;
        if (cached != null) {
          await _apply(cached, session, current, save: false);
          return;
        }
      }

      final TimetableParseResult result = await session.getTimetable(semester, '');
      if (!current()) return;
      if (!result.hasTable) {
        throw AppError(ErrKind.parse, '教务系统未返回可用的课表');
      }
      final Timetable tt = result.timetable;
      if (_app.currentWeek > 0 && tt.week.isEmpty) {
        tt.week = _app.currentWeek.toString();
      }
      tt.captureServerBaseline();
      await _apply(tt, session, current, save: true);
    } catch (e) {
      if (!current()) return;
      final bool renewed = await ReAuthService.handlePageError(
        e,
        (String msg) => setState(() {
          _loading = false;
          _error = msg;
        }),
        interactive: interactive,
        isCurrent: current,
      );
      if (renewed && current()) await _load();
    }
  }

  Future<void> _apply(
    Timetable tt,
    QzApi session,
    bool Function() current, {
    required bool save,
  }) async {
    final bool saved = await _app.applyTimetable(
      tt,
      session,
      save: save,
      requireSaved: _reloadFromServer,
      isCurrent: current,
    );
    if (!current()) return;
    setState(() {
      _loading = false;
      if (!saved && _reloadFromServer) {
        _error = '未能保存服务器课表，本地修改已保留';
        return;
      }
      _tt = tt;
      _requestedSemester = tt.semester;
      _reloadFromServer = false;
      if (!saved) _error = '本地保存失败，重启后可能无法离线查看';
    });
  }

  Future<void> _openEditor(int row, int col) async {
    final Timetable? tt = _tt;
    if (tt == null || _loading) return;
    final QzApi session = _app.api;
    final int generation = _requestGeneration;
    bool current() => _isCurrent(session, generation) && identical(_tt, tt);
    final List<CourseEntry> initial = tt.findCell(row, col)?.entries
            .map((CourseEntry entry) => entry.clone())
            .toList() ??
        <CourseEntry>[];
    final List<CourseEntry>? result = await showDialog<List<CourseEntry>>(
      context: context,
      builder: (BuildContext ctx) =>
          CourseEditorDialog(row: row, col: col, initial: initial),
    );
    if (result == null || !current()) return;
    setState(() {
      tt.ensureCell(row, col).entries = result;
      tt.pruneEmptyCells();
      tt.edited = tt.hasLocalEdits();
      _error = '';
    });
    final bool saved =
        await _app.applyTimetable(tt, session, save: true, isCurrent: current);
    if (current() && !saved) {
      setState(() => _error = '本地保存失败，修改可能在重启后丢失');
    }
  }

  // ==================== 周次解析（三态语义，务必区分）====================
  //   - `kWeekAuto`：自动跟随本周 → 过滤用「当前周」，日期也用当前周
  //   - `kWeekAll` ：全部周次     → 过滤**不设条件**（0），日期仍用当前周
  //   - `'3'`      ：指定第 3 周  → 过滤与日期都用 3

  /// 过滤用周次：**0 表示不按周次过滤**（即「全部」）
  int _filterWeek() {
    if (_week == kWeekAuto) {
      return _app.currentWeek;
    }
    if (_week.isEmpty || _week == kWeekAll) {
      return 0;
    }
    return int.tryParse(_week) ?? 0;
  }

  /// 日期显示用周次：始终是一个真实周次（「全部」时用当前周）
  int _displayWeek() {
    if (_week == kWeekAuto || _week.isEmpty || _week == kWeekAll) {
      return _app.currentWeek;
    }
    return int.tryParse(_week) ?? _app.currentWeek;
  }

  /// 学期总周数：优先取教学周历（同当前课表学期），否则退回 30。
  int _totalWeeks() {
    final SemesterInfo? info = SemesterCalendarService.current;
    final Timetable? tt = _tt;
    if (info != null &&
        tt != null &&
        info.code == tt.semester &&
        info.totalWeeks > 0) {
      return info.totalWeeks;
    }
    return kMaxWeeks;
  }

  /// 左右滑切换周次：delta = +1 下一周 / -1 上一周。
  ///
  /// 以「当前显示的周」为基准进入指定周模式；「全部」时以当前周（或第 1 周）
  /// 为基准。到 1 / kMaxWeeks 边界后停住。
  Future<void> _shiftWeek(int delta) async {
    if (_loading || _tt == null) return;
    final int cur = _displayWeek();
    final int base = cur > 0 ? cur : (_app.currentWeek > 0 ? _app.currentWeek : 1);
    final int next = (base + delta).clamp(1, kMaxWeeks);
    final String nw = '$next';
    if (nw == _week) return;
    setState(() => _week = nw);
    await _app.saveScheduleWeek(nw, _app.api);
  }

  /// 打开学期选择（沿用通用滚轮）。
  Future<void> _pickSemester() async {
    final Timetable? tt = _tt;
    if (tt == null || _loading) return;
    final QzApi session = _app.api;
    final int generation = _requestGeneration;
    final String? v = await showGlassPicker<String>(
      context,
      title: '选择学期',
      current: tt.semester,
      options: <GlassOption<String>>[
        for (final String x in tt.semesters) GlassOption<String>(x, x),
      ],
    );
    if (v == null || v == tt.semester || !_isCurrent(session, generation)) {
      return;
    }
    _requestedSemester = v;
    _reloadFromServer = false;
    await _load(interactive: true);
  }

  /// 打开周次选择方格弹层。
  Future<void> _pickWeek() async {
    if (_loading) return;
    final QzApi session = _app.api;
    final int generation = _requestGeneration;
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext ctx) => _WeekPickerSheet(
        current: _week,
        currentWeek: _app.currentWeek,
      ),
    );
    if (picked == null || !_isCurrent(session, generation)) return;
    if (picked == _week) return;
    setState(() => _week = picked);
    await _app.saveScheduleWeek(picked, session);
  }

  Future<void> _confirmReset() async {
    final Timetable? tt = _tt;
    if (tt == null || _loading) return;
    final QzApi session = _app.api;
    final int generation = _requestGeneration;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('恢复为服务器数据'),
        content: const Text('将清除本学期的所有本地修改（新增、编辑、删除），并从教务系统重新获取课表。是否继续？'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: context.dangerColor),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (ok != true || !_isCurrent(session, generation)) return;
    _requestedSemester = tt.semester;
    _reloadFromServer = true;
    await _load(interactive: true);
  }

  /// 学期代码缩写：`2026-2027-1` → `26-27-1`。
  String _shortSemester(String code) {
    final List<String> parts = code.split('-');
    if (parts.length != 3) {
      return code;
    }
    String y(String s) => s.length >= 2 ? s.substring(s.length - 2) : s;
    return '${y(parts[0])}-${y(parts[1])}-${parts[2]}';
  }

  String _academicYear(String code) {
    final List<String> parts = code.split('-');
    if (parts.length < 2) {
      return code;
    }
    return '${parts[0]}—${parts[1]} 学年';
  }

  String _weekHeadline() {
    if (_week == kWeekAll) {
      return '全部周次';
    }
    final int d = _displayWeek();
    return d > 0 ? '第 $d 周' : '课表';
  }

  // ==================== 布局 ====================

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const LoadingView(message: '正在获取课表…');
    }
    if (_tt == null) {
      return ErrorView(
        message: _error.isEmpty ? '暂无课表数据' : _error,
        onRetry: () => _load(interactive: true),
      );
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final bool wide = c.maxWidth >= 940;
        final double topInset = MediaQuery.paddingOf(context).top;
        final Timetable tt = _tt!;

        final Widget mainCol = Column(
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 24 : 16,
                topInset + (wide ? 14 : 6),
                wide ? 20 : 14,
                0,
              ),
              child: _masthead(wide: wide),
            ),
            if (_error.isNotEmpty) _errorBar(),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                // 横向滑动切换周次：左滑下一周、右滑上一周
                onHorizontalDragEnd: (DragEndDetails d) {
                  final double v = d.primaryVelocity ?? 0;
                  if (v < -220) {
                    _shiftWeek(1);
                  } else if (v > 220) {
                    _shiftWeek(-1);
                  }
                },
                child: _grid(wide: wide),
              ),
            ),
            _footer(),
          ],
        );

        if (!wide) {
          return ColoredBox(color: context.schedBgColor, child: mainCol);
        }
        // 宽屏（平板横屏）：课表主列 + 右侧「今日」时间线侧栏
        return ColoredBox(
          color: context.schedBgColor,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(child: mainCol),
              _TodayPanel(tt: tt, week: _filterWeek()),
            ],
          ),
        );
      },
    );
  }

  /// 报头：印章行 + 大周次 / 日期 / 印章 + 周次刻度尺。
  Widget _masthead({required bool wide}) {
    final Timetable tt = _tt!;
    final int dispWeek = _displayWeek();
    final bool isCur = _app.currentWeek > 0 && dispWeek == _app.currentWeek;
    final String mon = dispWeek > 0 ? WeekService.dayLabel(dispWeek, 0) : '';
    final String sun = dispWeek > 0 ? WeekService.dayLabel(dispWeek, 6) : '';
    final String sem = tt.semester.isEmpty ? '' : _shortSemester(tt.semester);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            // 朱砂印章 + 字标
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: context.brandColor,
                borderRadius: BorderRadius.circular(4),
              ),
              alignment: Alignment.center,
              child: const Text(
                '财',
                style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFFDF6EC),
                  height: 1.1,
                ),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              'hi山财',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.1,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _academicYear(tt.semester),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _mono(
                  size: 9,
                  color: context.textTertiary,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            const SizedBox(width: 6),
            _chipButton(
              icon: Icons.calendar_month_outlined,
              label: '校历',
              onTap: () =>
                  showAcademicCalendarSheet(context, semesterCode: tt.semester),
            ),
            if (widget.onOpenClassroom != null) ...<Widget>[
              const SizedBox(width: 6),
              _chipButton(
                icon: Icons.meeting_room_outlined,
                label: '空教室',
                onTap: () => widget.onOpenClassroom?.call(),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Expanded(
              child: GestureDetector(
                onTap: _pickWeek,
                behavior: HitTestBehavior.opaque,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            _weekHeadline(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: wide ? 40 : 34,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.8,
                              height: 1.02,
                              color: context.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: wide ? 22 : 20,
                          color: context.textTertiary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: <Widget>[
                        if (mon.isNotEmpty && sun.isNotEmpty) ...<Widget>[
                          Text(
                            '$mon — $sun',
                            style: _mono(
                              size: 10.5,
                              color: context.textSecondary,
                              letterSpacing: 0.3,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              '·',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: context.textTertiary,
                              ),
                            ),
                          ),
                        ],
                        GestureDetector(
                          onTap: _pickSemester,
                          behavior: HitTestBehavior.opaque,
                          child: Text(
                            sem.isEmpty ? '选择学期 ▾' : '$sem ▾',
                            style: _mono(
                              size: 10.5,
                              color: context.textSecondary,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (isCur) _weekStamp('本周'),
          ],
        ),
        const SizedBox(height: 8),
        _ticks(dispWeek),
      ],
    );
  }

  /// 朱砂「本周」印章（两字竖排、微旋）。
  Widget _weekStamp(String text) {
    final String a = text.length > 1 ? text.substring(0, 1) : text;
    final String b = text.length > 1 ? text.substring(1) : '';
    return Transform.rotate(
      angle: -0.07,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: context.brandColor,
          borderRadius: BorderRadius.circular(5),
        ),
        alignment: Alignment.center,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(3),
            border: Border.all(
              color: const Color(0x66FFF4E9),
              width: 1.2,
            ),
          ),
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                a,
                style: const TextStyle(
                  fontFamily: 'serif',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                  height: 1.05,
                  color: Color(0xFFFDF4E9),
                ),
              ),
              if (b.isNotEmpty)
                Text(
                  b,
                  style: const TextStyle(
                    fontFamily: 'serif',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    height: 1.05,
                    color: Color(0xFFFDF4E9),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 学期进度刻度尺：过去 = 淡墨、当前 = 朱砂高条、未来 = 细线。
  Widget _ticks(int now) {
    final int total = _totalWeeks();
    return SizedBox(
      height: 10,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          for (int i = 1; i <= total; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.1),
                child: Container(
                  height: i == now ? 9 : 3,
                  decoration: BoxDecoration(
                    color: i == now
                        ? context.brandColor
                        : (i < now
                            ? context.textTertiary.withValues(alpha: 0.55)
                            : context.dividerColor),
                    borderRadius: BorderRadius.circular(i == now ? 1.5 : 1),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 描边小药丸按钮（校历 / 空教室）。
  Widget _chipButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: context.dividerColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 13.5, color: context.textSecondary),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
                color: context.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Gaps.page, vertical: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              _error,
              style: TextStyle(fontSize: 12, color: context.dangerColor),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => _load(interactive: true),
            behavior: HitTestBehavior.opaque,
            child: Text(
              '重新加载',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: context.brandColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 网格 ====================

  /// 课表网格：**整周固定一屏**（7 天 × 5 节同时可见，无横纵滚动）。
  Widget _grid({required bool wide}) {
    final Timetable tt = _tt!;
    final int week = _filterWeek();
    final int dispWeek = _displayWeek();

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double padL = wide ? 24 : 6;
        final double padR = wide ? 20 : 10;
        final double labelW = wide ? 56.0 : (c.maxWidth * 0.085).clamp(30.0, 42.0);
        const double gap = 3.0;
        final double gridW = c.maxWidth - padL - padR;
        // 节次列 + 7 天，列间与节次列后各留一道缝（共 7 道）
        final double colW = (gridW - labelW - gap * 7) / kWeekdayCols;
        final bool roomy = colW >= 40;
        final double nameFs = wide
            ? (colW * 0.118).clamp(12.0, 13.5)
            : (colW * 0.235).clamp(9.5, 11.5);
        final double metaFs = wide ? 10.0 : (colW * 0.185).clamp(7.5, 9.0);
        final double rowH = ((c.maxHeight - _kHeaderH) / kSectionRows)
            .clamp(20.0, 420.0);

        final bool showToday = dispWeek > 0 &&
            _app.semesterStart.isNotEmpty &&
            WeekCalc.isTodayInWeek(_app.semesterStart, dispWeek, DateTime.now());
        final int todayDay = DateTime.now().weekday - 1;

        return Column(
          children: <Widget>[
            // 表头：星期 + 日期
            SizedBox(
              height: _kHeaderH,
              child: Padding(
                padding: EdgeInsets.only(left: padL, right: padR),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    SizedBox(width: labelW, child: _monthCell(dispWeek)),
                    const SizedBox(width: gap),
                    for (int d = 0; d < kWeekdayCols; d++) ...<Widget>[
                      if (d > 0) const SizedBox(width: gap),
                      SizedBox(
                        width: colW,
                        child: _weekdayHeader(d, dispWeek, compact: !roomy),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: padL, right: padR),
                child: Stack(
                  children: <Widget>[
                    // 今天整列的浅朱砂洗底带
                    if (showToday)
                      Positioned(
                        left: labelW + gap + todayDay * (colW + gap),
                        top: 3,
                        bottom: 2,
                        width: colW,
                        child: Container(
                          decoration: BoxDecoration(
                            color: context.brandColor.withValues(
                              alpha: context.isDark ? 0.11 : 0.055,
                            ),
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: context.brandColor.withValues(
                                alpha: context.isDark ? 0.24 : 0.12,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Column(
                      children: <Widget>[
                        for (int r = 0; r < kSectionRows; r++)
                          Expanded(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 1.5),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  SizedBox(
                                    width: labelW,
                                    child: _timeLabel(
                                      SectionTimeStore.at(r),
                                      roomy: roomy,
                                      availH: rowH,
                                      wide: wide,
                                    ),
                                  ),
                                  const SizedBox(width: gap),
                                  for (int d = 0; d < kWeekdayCols; d++) ...<Widget>[
                                    if (d > 0) const SizedBox(width: gap),
                                    SizedBox(
                                      width: colW,
                                      child: _cell(
                                        tt,
                                        r,
                                        d,
                                        week,
                                        roomy: roomy,
                                        nameFs: nameFs,
                                        metaFs: metaFs,
                                        rowH: rowH,
                                        colW: colW,
                                        wide: wide,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (tt.remark.isNotEmpty)
              _remarkBox(tt.remark)
            else if (tt.edited)
              _editedOnlyStrip(),
          ],
        );
      },
    );
  }

  /// 表头最左侧的月份格（`12月`，等宽小字）。
  Widget _monthCell(int week) {
    final String label = week > 0 ? WeekService.monthLabel(week, 0) : '';
    if (label.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        label,
        style: _mono(size: 8.5, weight: FontWeight.w700, color: context.textTertiary),
      ),
    );
  }

  Widget _weekdayHeader(int day, int week, {required bool compact}) {
    final String date = week > 0 ? WeekService.dayLabel(week, day) : '';
    final bool isToday = week > 0 &&
        WeekCalc.isTodayInWeek(_app.semesterStart, week, DateTime.now()) &&
        DateTime.now().weekday - 1 == day;
    final String wd = kWeekdayLabels[day].replaceFirst('星期', '');
    final String dayNum = date.contains('/') ? date.split('/').last : '';
    final double wdFs = compact ? 10.5 : 11;

    if (isToday && dayNum.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              wd,
              maxLines: 1,
              style: TextStyle(
                fontSize: wdFs,
                fontWeight: FontWeight.w800,
                color: context.brandColor,
              ),
            ),
            const SizedBox(height: 1),
            Container(
              width: 23,
              height: 23,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.brandColor,
                shape: BoxShape.circle,
              ),
              child: Text(
                dayNum,
                maxLines: 1,
                style: _mono(
                  size: 11,
                  weight: FontWeight.w700,
                  color: const Color(0xFFFFF9F0),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            wd,
            maxLines: 1,
            style: TextStyle(
              fontSize: wdFs,
              fontWeight: FontWeight.w700,
              color: context.textSecondary,
            ),
          ),
          if (dayNum.isNotEmpty)
            Text(
              dayNum,
              maxLines: 1,
              style: _mono(
                size: 11.5,
                color: context.textSecondary,
              ),
            )
          else
            const SizedBox(height: 14),
        ],
      ),
    );
  }

  /// 左侧节次标签：节次名 + 起止时刻（逐级降级防溢出）。
  Widget _timeLabel(
    SectionTime? st, {
    required bool roomy,
    required double availH,
    required bool wide,
  }) {
    if (st == null) {
      return const SizedBox.shrink();
    }
    final String name =
        st.label.replaceAll('第', '').replaceAll('节', '').replaceAll('、', '·');
    final double nameFs = wide ? 10.5 : (roomy ? 9.5 : 9);
    final double timeFs = wide ? 8 : 7.5;
    final double lineName = nameFs * 1.2;
    final double lineTime = timeFs * 1.25;
    const double gap = 1;

    final double budget = (availH - 4).clamp(0.0, 9999.0);

    bool fits(int nameLines, bool showStart, bool showEnd) {
      double h = nameLines * lineName;
      if (showStart) {
        h += gap + lineTime;
      }
      if (showEnd) {
        h += lineTime;
      }
      return h <= budget;
    }

    int nameLines = 2;
    if (!fits(nameLines, true, true)) {
      if (fits(nameLines, true, false)) {
        return _labelColumn(name, nameFs, nameLines, st.start, '', timeFs);
      }
      if (fits(nameLines, false, false)) {
        return _labelColumn(name, nameFs, nameLines, '', '', timeFs);
      }
      nameLines = 1;
      if (fits(nameLines, true, false)) {
        return _labelColumn(name, nameFs, nameLines, st.start, '', timeFs);
      }
      return _labelColumn(name, nameFs, 1, '', '', timeFs);
    }
    return _labelColumn(name, nameFs, 2, st.start, st.end, timeFs);
  }

  Widget _labelColumn(
    String name,
    double nameFs,
    int nameLines,
    String start,
    String end,
    double timeFs,
  ) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          name,
          textAlign: TextAlign.center,
          maxLines: nameLines,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: nameFs,
            height: 1.2,
            fontWeight: FontWeight.w800,
            color: context.textSecondary,
          ),
        ),
        if (start.isNotEmpty) ...<Widget>[
          const SizedBox(height: 1),
          Text(
            start,
            maxLines: 1,
            style: _mono(size: timeFs, weight: FontWeight.w500, color: context.textTertiary, height: 1.25),
          ),
        ],
        if (end.isNotEmpty)
          Text(
            end,
            maxLines: 1,
            style: _mono(size: timeFs, weight: FontWeight.w500, color: context.textTertiary, height: 1.25),
          ),
      ],
    );
  }

  Widget _cell(
    Timetable tt,
    int row,
    int day,
    int week, {
    required bool roomy,
    required double nameFs,
    required double metaFs,
    required double rowH,
    required double colW,
    required bool wide,
  }) {
    final CellData? cell = tt.findCell(row, day);
    final List<CourseEntry> active = cell == null
        ? <CourseEntry>[]
        : cell.entries
            .where((CourseEntry e) => e.isActiveInWeek(week))
            .toList();

    const double cellPad = 1.0;
    final double innerH = (rowH - 3 - cellPad * 2).clamp(0.0, 9999.0);
    final double perCourse = active.isEmpty
        ? innerH
        : ((innerH - 3.0 * (active.length - 1)) / active.length)
            .clamp(0.0, 9999.0);
    final double innerW =
        (colW - (wide ? 19.5 : 13.5) - cellPad * 2).clamp(0.0, 9999.0);

    return GestureDetector(
      onTap: () => _openEditor(row, day),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.all(cellPad),
        child: active.isEmpty
            ? const SizedBox.expand()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (final CourseEntry e in active)
                    Expanded(
                      child: _courseCard(
                        e,
                        nameFs: nameFs,
                        metaFs: metaFs,
                        availH: perCourse,
                        innerW: innerW,
                        showMeta: roomy,
                        wide: wide,
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  /// 纸签课程卡：浅色纸底 + 墨色字 + 左侧一道颜料墨条。
  Widget _courseCard(
    CourseEntry e, {
    required double nameFs,
    required double metaFs,
    required double availH,
    required double innerW,
    required bool showMeta,
    required bool wide,
  }) {
    final bool dark = context.isDark;
    final List<Color> colors = CoursePalette.of(e.courseName, dark: dark);
    final Color tint = colors[0];
    final Color fg = colors[1];
    final Color bar = colors[2];
    final String parity = e.parityText();
    final String place = wide
        ? (e.teacher.isNotEmpty
            ? '${e.teacher} · ${e.room.isNotEmpty ? e.room : e.campus}'
            : (e.room.isNotEmpty ? e.room : e.campus))
        : (e.room.isNotEmpty ? e.room : e.campus);

    final CardPlan plan = planCard(
      availH: availH,
      innerW: innerW,
      nameText: e.courseName,
      metaText: showMeta ? place : '',
      hasParity: parity.isNotEmpty,
      nameFs: nameFs,
      metaFs: metaFs,
      maxNameLines: wide ? 4 : 5,
      textScaler: MediaQuery.textScalerOf(context),
    );

    final Widget tag = Container(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: fg.withValues(alpha: 0.6)),
      ),
      child: Text(
        parity,
        maxLines: 1,
        style: TextStyle(
          fontSize: (metaFs - 1.2).clamp(6.5, 12.0),
          height: 1.0,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
          color: fg.withValues(alpha: 0.88),
        ),
      ),
    );

    final Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Text(
          e.courseName,
          maxLines: plan.nameLines,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: nameFs,
            height: 1.16,
            fontWeight: FontWeight.w800,
            letterSpacing: wide ? -0.2 : -0.1,
            color: fg,
          ),
        ),
        if (plan.showParity || (plan.metaLines > 0 && place.isNotEmpty))
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (plan.showParity) tag,
              if (plan.metaLines > 0 && place.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(top: plan.showParity ? 2 : 0),
                  child: Text(
                    place,
                    maxLines: plan.metaLines,
                    overflow: TextOverflow.ellipsis,
                    style: wide
                        ? TextStyle(
                            fontSize: metaFs,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                            color: fg.withValues(alpha: 0.9),
                          )
                        : _mono(
                            size: metaFs,
                            weight: FontWeight.w600,
                            color: fg.withValues(alpha: 0.86),
                            height: 1.15,
                          ),
                  ),
                ),
            ],
          ),
      ],
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(7),
        border: e.local
            ? Border.all(color: bar, width: 1.3)
            : (dark
                ? Border.all(color: Colors.white.withValues(alpha: 0.05))
                : null),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(width: wide ? 3.5 : 2.5, color: bar),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 7 : 5,
                wide ? 7 : 5,
                wide ? 6 : 3,
                wide ? 6 : 4,
              ),
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  maxHeight: double.infinity,
                  minHeight: 0,
                  child: body,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 备注：左侧朱砂短线 + 「备注」标签 + 正文（完整展示，不截断）。
  Widget _remarkBox(String remark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 3, 14, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 2.5,
            height: 12,
            margin: const EdgeInsets.only(top: 2, right: 7),
            color: context.brandColor,
          ),
          Text(
            '备注',
            style: TextStyle(
              fontSize: 10,
              height: 1.4,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
              color: context.textSecondary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              remark,
              style: TextStyle(
                fontSize: 9.5,
                height: 1.5,
                color: context.textTertiary,
              ),
            ),
          ),
          if (_tt?.edited ?? false) ...<Widget>[
            const SizedBox(width: 6),
            _editedChip(),
          ],
        ],
      ),
    );
  }

  /// 「已修改」恢复入口（低频小标签，点它 = 恢复为服务器数据）。
  Widget _editedChip() {
    return GestureDetector(
      onTap: _confirmReset,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: context.brandColor),
        ),
        child: Text(
          '已修改',
          style: TextStyle(
            fontSize: 10,
            height: 1.4,
            fontWeight: FontWeight.w700,
            color: context.brandColor,
          ),
        ),
      ),
    );
  }

  Widget _editedOnlyStrip() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 3, 14, 6),
      child: Align(alignment: Alignment.centerLeft, child: _editedChip()),
    );
  }

  /// 底部提示条：只在真的没设开学日期时出现。
  Widget _footer() {
    if (_displayWeek() > 0 || _app.semesterStart.isNotEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: Gaps.page, vertical: 8),
      child: Text(
        '未设置开学日期，无法自动定位当前周',
        style: TextStyle(fontSize: 11, color: context.textTertiary),
      ),
    );
  }
}

// ==================== 周次选择方格弹层 ====================

class _WeekPickerSheet extends StatefulWidget {
  const _WeekPickerSheet({required this.current, required this.currentWeek});

  /// 当前生效的周次取值（kWeekAuto / kWeekAll / 'N'）
  final String current;

  /// 今天实际处在第几周（0 = 算不出）
  final int currentWeek;

  @override
  State<_WeekPickerSheet> createState() => _WeekPickerSheetState();
}

class _WeekPickerSheetState extends State<_WeekPickerSheet> {
  late String _pending = widget.current;

  String _describe(String v) {
    if (v == kWeekAuto) {
      return widget.currentWeek > 0
          ? '跟随本周（第 ${widget.currentWeek} 周）'
          : '跟随本周';
    }
    if (v == kWeekAll) {
      return '全部周次';
    }
    return '第 $v 周';
  }

  @override
  Widget build(BuildContext context) {
    final double bottom = MediaQuery.paddingOf(context).bottom;
    final int cw = widget.currentWeek;
    return Container(
      decoration: BoxDecoration(
        color: context.schedBgColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(18, 10, 18, 16 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: context.textTertiary.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                '选择周次',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: context.textPrimary,
                ),
              ),
              const Spacer(),
              Text(
                'WEEK · $kMaxWeeks',
                style: _mono(
                  size: 9.5,
                  color: context.textTertiary,
                  letterSpacing: 1.4,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _modeRow(
            selected: _pending == kWeekAuto,
            title: '跟随本周',
            subtitle: '按开学日期自动定位当前周',
            trailing: _pending == kWeekAuto
                ? Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: context.brandColor),
                    ),
                    child: Text(
                      '当前',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: context.brandColor,
                      ),
                    ),
                  )
                : null,
            onTap: () => setState(() => _pending = kWeekAuto),
          ),
          const SizedBox(height: 8),
          _modeRow(
            selected: _pending == kWeekAll,
            title: '全部周次',
            subtitle: '不按周过滤，显示整学期课程',
            onTap: () => setState(() => _pending = kWeekAll),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Text(
                '指定周次',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: context.textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Container(height: 1, color: context.dividerColor)),
              const SizedBox(width: 10),
              Text(
                '1 — $kMaxWeeks',
                style: _mono(size: 9, color: context.textTertiary, letterSpacing: 0.6),
              ),
            ],
          ),
          const SizedBox(height: 9),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: kMaxWeeks,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 6,
              crossAxisSpacing: 7,
              mainAxisSpacing: 7,
              childAspectRatio: 1.24,
            ),
            itemBuilder: (BuildContext context, int i) {
              final int w = i + 1;
              final bool isNow = cw > 0 && w == cw;
              final bool selected = _pending == '$w';
              // 被「指定选中」时朱砂实心；未指定具体周时「本周」格也朱砂实心并标注「本周」
              final bool highlight = selected || (isNow && !_isNumericPending());
              final bool past = cw > 0 && w < cw;
              final Color fg = highlight
                  ? const Color(0xFFFFF9F0)
                  : (past ? context.textTertiary : context.textPrimary);
              return GestureDetector(
                onTap: () => setState(() => _pending = '$w'),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  decoration: BoxDecoration(
                    color: highlight ? context.brandColor : context.surfaceColor,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: highlight
                          ? context.brandColor
                          : context.dividerColor,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        '$w',
                        style: _mono(
                          size: 13,
                          weight: highlight ? FontWeight.w700 : FontWeight.w600,
                          color: fg,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        isNow ? '本周' : '',
                        style: TextStyle(
                          fontSize: 7,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: highlight
                              ? const Color(0xCCFFF6EC)
                              : context.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Text(
            '当前：${_describe(_pending)}',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: context.textTertiary,
            ),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () => Navigator.pop(context, _pending),
            behavior: HitTestBehavior.opaque,
            child: Container(
              height: 47,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.textPrimary,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Text(
                '完 成',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2,
                  color: context.schedBgColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _isNumericPending() => int.tryParse(_pending) != null;

  Widget _modeRow({
    required bool selected,
    required String title,
    required String subtitle,
    Widget? trailing,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: context.surfaceColor,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? context.textPrimary : context.dividerColor,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? context.brandColor : context.textTertiary,
                  width: 1.6,
                ),
              ),
              alignment: Alignment.center,
              child: selected
                  ? Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: context.brandColor,
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: context.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                      color: context.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

// ==================== 宽屏「今日」时间线侧栏 ====================

class _TodayPanel extends StatelessWidget {
  const _TodayPanel({required this.tt, required this.week});

  final Timetable tt;

  /// 过滤周次（0 = 全部）
  final int week;

  @override
  Widget build(BuildContext context) {
    final DateTime now = DateTime.now();
    final int dow = now.weekday - 1;
    final int nowMin = now.hour * 60 + now.minute;
    final AppState app = AppState.instance;

    // 今天这一列在该周次下激活的课程（按节次顺序）
    final List<_AgendaItem> items = <_AgendaItem>[];
    for (int r = 0; r < kSectionRows; r++) {
      final CellData? cell = tt.findCell(r, dow);
      if (cell == null) continue;
      final SectionTime? st = SectionTimeStore.at(r);
      if (st == null) continue;
      for (final CourseEntry e in cell.entries) {
        if (e.courseName.isEmpty || !e.isActiveInWeek(week)) continue;
        items.add(_AgendaItem(e, st));
      }
    }
    int nextIdx = -1;
    for (int i = 0; i < items.length; i++) {
      final int endMin = items[i].st.endMinutes();
      if (endMin < 0 || endMin > nowMin) {
        nextIdx = i;
        break;
      }
    }

    // 统计：本周课次（按当前查看周）/ 本学期课程（去重）/ 剩余周数
    final int statWeek = week > 0 ? week : app.currentWeek;
    int weekCount = 0;
    final Set<String> names = <String>{};
    for (final CellData c in tt.cells) {
      for (final CourseEntry e in c.entries) {
        if (e.courseName.isEmpty) continue;
        names.add(e.courseName);
        if (e.isActiveInWeek(statWeek)) weekCount++;
      }
    }
    final int total = (() {
      final SemesterInfo? info = SemesterCalendarService.current;
      if (info != null && info.code == tt.semester && info.totalWeeks > 0) {
        return info.totalWeeks;
      }
      return kMaxWeeks;
    })();
    final int remain = app.currentWeek > 0
        ? (total - app.currentWeek).clamp(0, total)
        : 0;

    final double top = MediaQuery.paddingOf(context).top;

    return Container(
      width: 282,
      padding: EdgeInsets.fromLTRB(18, top + 18, 16, 12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          context.textPrimary.withValues(alpha: 0.02),
          context.schedBgColor,
        ),
        border: Border(left: BorderSide(color: context.dividerColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'TODAY · 今日',
            style: _mono(size: 9, color: context.textTertiary, letterSpacing: 1.6),
          ),
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                '${now.month} 月 ${now.day} 日',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: context.textPrimary,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '星期${kWeekdayLabels[dow].replaceFirst('星期', '')}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: context.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                '今天没有课',
                style: TextStyle(fontSize: 12, color: context.textTertiary),
              ),
            )
          else
            for (int i = 0; i < items.length; i++)
              _agendaRow(context, items[i], i == nextIdx, nowMin),
          Container(height: 1, color: context.dividerColor, margin: const EdgeInsets.symmetric(vertical: 12)),
          Row(
            children: <Widget>[
              Text(
                '学期进度',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: context.textSecondary,
                ),
              ),
              const Spacer(),
              Text(
                app.currentWeek > 0
                    ? '第 ${app.currentWeek} / $total 周'
                    : '共 $total 周',
                style: _mono(size: 9, color: context.textTertiary, letterSpacing: 0.4),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 10,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                for (int i = 1; i <= total; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.1),
                      child: Container(
                        height: i == app.currentWeek ? 9 : 3,
                        decoration: BoxDecoration(
                          color: i == app.currentWeek
                              ? context.brandColor
                              : (app.currentWeek > 0 && i < app.currentWeek
                                  ? context.textTertiary.withValues(alpha: 0.55)
                                  : context.dividerColor),
                          borderRadius:
                              BorderRadius.circular(i == app.currentWeek ? 1.5 : 1),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.only(top: 10),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.dividerColor)),
            ),
            child: Row(
              children: <Widget>[
                _stat(context, '$weekCount', '本周课次'),
                _stat(context, '${names.length}', '本学期课程'),
                _stat(context, '$remain', '剩余周数'),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (tt.remark.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 2.5,
                  height: 11,
                  margin: const EdgeInsets.only(top: 2, right: 7),
                  color: context.brandColor,
                ),
                Text(
                  '备注',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    tt.remark,
                    style: TextStyle(
                      fontSize: 9,
                      height: 1.6,
                      color: context.textTertiary,
                    ),
                  ),
                ),
              ],
            ),
          const Spacer(),
          Text(
            '左右滑动课表切换周次',
            style: TextStyle(fontSize: 9, color: context.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String value, String label) {
    return Expanded(
      child: Column(
        children: <Widget>[
          Text(
            value,
            style: _mono(
              size: 19,
              weight: FontWeight.w700,
              color: context.textPrimary,
              letterSpacing: -1,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: context.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _agendaRow(BuildContext context, _AgendaItem it, bool isNext, int nowMin) {
    final bool done = it.st.endMinutes() >= 0 && it.st.endMinutes() <= nowMin;
    final String place = <String>[
      if (it.e.room.isNotEmpty) it.e.room,
      if (it.e.campus.isNotEmpty) it.e.campus,
      if (it.e.teacher.isNotEmpty) it.e.teacher,
    ].join(' · ');
    final String parity = it.e.parityText();

    final Widget timeCol = SizedBox(
      width: 42,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            it.st.start,
            style: _mono(
              size: 11.5,
              weight: FontWeight.w700,
              color: context.textPrimary,
              letterSpacing: -0.2,
            ),
          ),
          Text(
            it.st.end,
            style: _mono(size: 8.5, weight: FontWeight.w500, color: context.textTertiary),
          ),
        ],
      ),
    );

    final Widget bodyCol = Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            parity.isEmpty ? it.e.courseName : '${it.e.courseName}  $parity',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.3,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.1,
              color: context.textPrimary,
            ),
          ),
          if (place.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                place,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: context.textTertiary,
                ),
              ),
            ),
        ],
      ),
    );

    Widget tag(String text, {bool hot = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            color: hot ? context.brandColor : null,
            border: hot ? null : Border.all(color: context.dividerColor),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 8,
              height: 1.2,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: hot ? const Color(0xFFFFF6EC) : context.textTertiary,
            ),
          ),
        );

    if (isNext) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(10, 9, 9, 9),
        decoration: BoxDecoration(
          color: context.surfaceColor,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: context.dividerColor),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 3,
              height: 34,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: context.brandColor,
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
            timeCol,
            const SizedBox(width: 8),
            bodyCol,
            const SizedBox(width: 4),
            tag('下一节', hot: true),
          ],
        ),
      );
    }
    return Opacity(
      opacity: done ? 0.5 : 1.0,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.dividerColor)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            timeCol,
            const SizedBox(width: 8),
            bodyCol,
            const SizedBox(width: 4),
            tag(done ? '已上完' : '待上'),
          ],
        ),
      ),
    );
  }
}

class _AgendaItem {
  _AgendaItem(this.e, this.st);
  final CourseEntry e;
  final SectionTime st;
}
