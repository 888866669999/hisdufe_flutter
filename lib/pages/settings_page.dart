/// 应用设置与系统权限入口。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

import '../common/constants.dart';
import '../data/app_state.dart';
import '../data/card_snapshot_store.dart';
import '../data/campus_calendar_service.dart';
import '../data/pref_store.dart';
import '../data/reminder_service.dart';
import '../data/section_time_store.dart';
import '../data/week_service.dart';
import '../network/qz_api.dart';
import '../theme/theme.dart';
import '../widgets/calendar_sheet.dart';
import '../widgets/glass_picker.dart';
import '../widgets/section_time_dialog.dart';
import '../widgets/state_views.dart';
import '../widgets/top_fade_blur.dart';

typedef _ReminderState = ({
  bool? permission,
  ReminderOverview? overview,
  bool readFailed,
});

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  final AppState _app = AppState.instance;

  /// 当前外观材质（RadioGroup 的选中值）

  static const MethodChannel _systemSettings = MethodChannel(
    'com.sdufe.hisdufe_jw/settings',
  );
  final ValueNotifier<_ReminderState> _reminderState = ValueNotifier(const (
    permission: null,
    overview: null,
    readFailed: false,
  ));
  bool get _reminderOn => PrefStore.loadReminderOn();
  int get _advance => PrefStore.loadReminderAdvance();
  bool? _batteryExempt;
  bool _changingReminder = false;
  int _planRead = 0;
  String _cardHint = '';
  String _hint = '';
  String _calendarHint = '从学校官网获取官方校历与作息表';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ReminderService.changes.addListener(_onRemindersChanged);
    unawaited(_load());
    unawaited(_readBatteryStatus());
    _onRemindersChanged();
  }

  @override
  void dispose() {
    ReminderService.changes.removeListener(_onRemindersChanged);
    _reminderState.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_readBatteryStatus());
      _onRemindersChanged();
    }
  }

  Future<void> _load() async {
    bool sectionFailed = false;
    bool calendarFailed = false;
    bool cardFailed = false;
    CampusCalendar? calendar;
    String cardHint = _cardHint;

    // 设置页是离线可用的入口。作息、校历和桌面卡片各自读取，
    // 某一份偏好或文件损坏时仍要让其余设置正常显示。
    try {
      await SectionTimeStore.load();
    } catch (_) {
      sectionFailed = true;
    }
    try {
      calendar = await CampusCalendarService.load();
    } catch (_) {
      calendarFailed = true;
    }
    try {
      cardHint = CardSnapshotStore.load() == null ? '打开一次课表后即可使用' : '';
    } catch (_) {
      cardFailed = true;
    }

    if (!mounted) {
      return;
    }
    final List<String> failures = <String>[
      if (sectionFailed) '作息读取失败',
      if (calendarFailed) '校历读取失败',
      if (cardFailed) '桌面卡片状态读取失败',
    ];
    setState(() {
      _cardHint = cardHint;
      if (calendar != null) {
        _calendarHint = CampusCalendarService.hint(calendar);
      }
      if (failures.isNotEmpty) {
        _hint = '${failures.join('，')}，其余设置仍可使用';
      }
    });
  }

  Future<void> _readBatteryStatus() async {
    bool? exempt;
    try {
      exempt = await _systemSettings.invokeMethod<bool>(
        'batteryOptimizationExempt',
      );
    } on PlatformException {
      // 系统未提供状态时，仍可尝试打开设置。
    } on MissingPluginException {
      // 测试与其他平台可能没有 Android 通道。
    }
    if (mounted) {
      setState(() => _batteryExempt = exempt);
    }
  }

  Future<void> _openSystemSettings(String method, String failure) async {
    try {
      if (await _systemSettings.invokeMethod<bool>(method) == true) {
        return;
      }
    } on PlatformException {
      // 部分厂商系统没有对应的设置入口。
    } on MissingPluginException {
      // 当前平台没有 Android 通道。
    }
    if (mounted) {
      setState(() => _hint = failure);
    }
  }

  void _onRemindersChanged() => unawaited(_readReminderState());

  Future<void> _readReminderState({bool showLoading = false}) async {
    final int read = ++_planRead;
    final QzApi session = _app.api;
    final bool enabled = _reminderOn;
    if (showLoading) _clearPlanOverview();
    bool? notificationOk;
    ReminderOverview? plan;
    bool failed = false;
    try {
      notificationOk = await ReminderService.notificationEnabled();
      if (enabled && notificationOk) {
        plan = await ReminderService.overview();
      }
    } catch (_) {
      failed = true;
    }
    if (mounted &&
        _app.isCurrentSession(session) &&
        read == _planRead &&
        enabled == _reminderOn) {
      _reminderState.value = (
        permission: notificationOk,
        overview: plan,
        readFailed: failed,
      );
    }
  }

  void _clearPlanOverview() {
    _reminderState.value = (
      permission: _reminderState.value.permission,
      overview: null,
      readFailed: false,
    );
  }

  Future<void> _openCalendar() async {
    await showAcademicCalendarSheet(
      context,
      semesterCode: _app.timetable?.semester ?? PrefStore.loadLastSemester(),
    );
    if (mounted) {
      await _load();
    }
  }

  // ==================== 学期与周次 ====================

  Future<void> _pickStartDate() async {
    final String cur = _app.semesterStart;
    // 用自绘的三列玻璃滚轮（年/月/日）替代系统日历对话框 ——
    // 系统弹窗与本应用其余玻璃弹窗风格割裂，且用户要求上下滑动的效果。
    final DateTime? picked = await showGlassDatePicker(
      context,
      initial: cur.isEmpty
          ? DateTime.now()
          : (DateTime.tryParse(cur) ?? DateTime.now()),
    );
    if (picked == null) {
      return;
    }
    try {
      await WeekService.setStartMonday(
        '${picked.year}-${_two(picked.month)}-${_two(picked.day)}',
      );
      await WeekService.align(true);
      if (!mounted) {
        return;
      }
      setState(
        () => _hint = '已设为 ${_app.semesterStart}，当前第 ${_app.currentWeek} 周',
      );
    } catch (e) {
      if (mounted) {
        setState(() => _hint = '日期无效，保存失败');
      }
    }
  }

  String _two(int n) => n < 10 ? '0$n' : '$n';

  // ==================== 上课提醒 ====================

  Future<void> _toggleReminder(bool on) async {
    if (_changingReminder) {
      return;
    }
    final QzApi session = _app.api;
    setState(() => _changingReminder = true);
    try {
      await PrefStore.saveReminderOn(on);
      if (on && mounted && _app.isCurrentSession(session)) {
        await ReminderService.ensurePermission();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _hint = '无法更新上课提醒设置');
      }
    } finally {
      if (mounted) {
        setState(() => _changingReminder = false);
      }
      if (_app.isCurrentSession(session)) {
        await _syncReminderPlan();
      }
    }
  }

  Future<void> _syncReminderPlan() async {
    if (mounted) {
      _planRead++;
      _clearPlanOverview();
    }
    try {
      await _app.syncReminders();
    } catch (_) {
      if (mounted) {
        setState(() => _hint = '无法更新计划通知，稍后可重试');
      }
    }
    if (mounted) {
      await _readReminderState();
    }
  }

  String _planStatus(_ReminderState state) {
    if (!_reminderOn) return '开启上课提醒后自动排定';
    if (state.readFailed) return '暂时无法读取计划';
    if (state.permission == false) return '系统通知未开启';
    if (_app.semesterStart.isEmpty) return '请先设置开学日期';
    final ReminderOverview? plan = state.overview;
    if (plan == null) return '正在读取计划…';
    if (plan.incomplete) return '提醒未能全部排定';
    if (plan.planned.isNotEmpty) {
      final ReminderItem next = plan.planned.first;
      return '下次 ${_noticeTime(next.time)} · ${next.course}';
    }
    if (plan.count > 0) return '暂无时间详情';
    if (_app.reminderTimetable == null) return '请先打开本学期课表';
    return '本学期暂无待发提醒';
  }

  String _noticeTime(DateTime time) =>
      '${time.month}月${time.day}日 ${_two(time.hour)}:${_two(time.minute)}';

  Future<void> _openPlan() {
    _onRemindersChanged();
    return showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) =>
          ValueListenableBuilder<_ReminderState>(
            valueListenable: _reminderState,
            builder: (BuildContext context, _ReminderState state, Widget? _) {
              final ReminderOverview? plan = _reminderOn
                  ? state.overview
                  : null;
              final List<ReminderItem> entries =
                  plan?.planned ?? const <ReminderItem>[];
              final int count = plan?.count ?? 0;
              final String status = _planStatus(state);
              final String summary = count == 0
                  ? status
                  : <String>[
                      '已排定 $count 条 · 北京时间',
                      if (plan!.incomplete) status,
                      if (count > entries.length)
                        '${count - entries.length} 条暂无时间详情',
                    ].join('\n');
              return AlertDialog(
                title: const Text('计划通知'),
                content: SizedBox(
                  width: 360,
                  child: ListView.separated(
                    primary: false,
                    shrinkWrap: true,
                    itemCount: entries.length + 1,
                    separatorBuilder: (_, _) => const Divider(height: 16),
                    itemBuilder: (BuildContext context, int index) {
                      if (index == 0) {
                        return Semantics(
                          liveRegion: true,
                          child: Text(summary),
                        );
                      }
                      final ReminderItem item = entries[index - 1];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            _noticeTime(item.time),
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(color: context.brandColor),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            item.course,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          if (item.details.isNotEmpty)
                            Text(
                              item.details,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      );
                    },
                  ),
                ),
                actions: <Widget>[
                  if (_reminderOn && state.readFailed)
                    TextButton(
                      onPressed: () => _readReminderState(showLoading: true),
                      child: const Text('重试'),
                    )
                  else if (plan?.incomplete == true)
                    TextButton(
                      onPressed: _syncReminderPlan,
                      child: const Text('重新排期'),
                    )
                  else if (_reminderOn && state.permission == false)
                    TextButton(
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        _openNotificationSettings();
                      },
                      child: const Text('通知设置'),
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('关闭'),
                  ),
                ],
              );
            },
          ),
    );
  }

  Future<void> _openNotificationSettings() =>
      _openSystemSettings('openNotificationSettings', '无法打开系统通知设置');

  Future<void> _pickAdvance() async {
    final int? v = await showDialog<int>(
      context: context,
      builder: (BuildContext ctx) => SimpleDialog(
        title: const Text('提前多久提醒'),
        children: <Widget>[
          for (final int m in <int>[5, 10, 15, 20, 30])
            ListTile(
              title: Text('课前 $m 分钟'),
              trailing: m == _advance
                  ? Icon(Icons.check, size: 18, color: ctx.brandColor)
                  : null,
              onTap: () => Navigator.pop(ctx, m),
            ),
        ],
      ),
    );
    if (!mounted || v == null || v == _advance) {
      return;
    }
    await PrefStore.saveReminderAdvance(v);
    if (mounted) {
      setState(() {});
    }
    await _syncReminderPlan();
  }

  // ==================== 桌面卡片 ====================

  /// 把卡片「钉」到桌面（一键添加）。
  ///
  /// 用系统的 requestPinAppWidget 流程：兼容的启动器会直接弹确认框，
  /// 用户点一下就把卡片放好，不必再去长按 → 找小部件 → 翻应用列表。
  ///
  /// 兼容性处理（国内启动器实现程度差别很大，必须有兜底）：
  ///   - 系统版本低于 8.0，或桌面没实现该接口 → 给一句操作指引，
  ///     让用户走长按那条路，而不是点了没反应；
  ///   - 接口存在但调用抛错（部分定制 ROM 会崩）→ 同样退到指引文案。
  Future<void> _addWidget() async {
    bool supported = false;
    try {
      supported = (await HomeWidget.isRequestPinWidgetSupported()) ?? false;
    } catch (_) {
      supported = false;
    }

    if (!supported) {
      if (mounted) {
        setState(() => _hint = '当前桌面不支持一键添加，请长按桌面空白处手动添加');
      }
      return;
    }

    try {
      await HomeWidget.requestPinWidget(
        androidName: 'TodayCourseWidgetProvider',
        qualifiedAndroidName: 'com.sdufe.hisdufe_jw.TodayCourseWidgetProvider',
      );
      // 确认框由系统弹，这里不假设用户点了「添加」——因此只给中性提示，
      // 不说「已添加」（他可能点了取消）。
      if (mounted) {
        setState(() => _hint = '已请求添加桌面卡片，请在桌面确认');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _hint = '添加失败，请长按桌面空白处手动添加');
      }
    }
  }

  // ==================== 账号 ====================

  Future<void> _confirmLogout() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('将清除本地会话，需重新登录。是否继续？'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: context.dangerColor),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok != true) {
      return;
    }
    if (mounted) {
      await _app.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        Positioned.fill(child: _buildList(context)),
        const TopFadeBlur(),
      ],
    );
  }

  Widget _buildList(BuildContext context) {
    return ListView(
      // 顶部让位放进**滚动内容**（不是视口），内容因此会从顶栏下经过、
      // 被上面的 TopFadeBlur 糊掉。见 shell.dart 的 _settingsScreen。
      //
      // 底部额外留出玻璃导航栏的高度：extendBody 后内容会滚到 dock 下面，
      // 不留这段空白最后一项会被玻璃压住
      padding: EdgeInsets.fromLTRB(
        Gaps.page,
        appBarInset(context) + Gaps.page,
        Gaps.page,
        Gaps.page + Gaps.scrollTail,
      ),
      children: <Widget>[
        if (_hint.isNotEmpty) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(Gaps.m),
            decoration: BoxDecoration(
              color: context.brandSoftColor,
              borderRadius: BorderRadius.circular(Gaps.radiusSm),
            ),
            child: Text(
              _hint,
              style: TextStyle(fontSize: 12, color: context.brandColor),
            ),
          ),
          const SizedBox(height: Gaps.m),
        ],

        // ---- 学期与周次 ----
        const GroupTitle('学期与周次'),
        GroupBox(
          children: <Widget>[
            SettingRow(
              label: '开学日期（第 1 周周一）',
              subtitle: _app.semesterStart.isEmpty
                  ? '未设置 —— 设置后可自动定位当前周'
                  : '已设为 ${_app.semesterStart}',
              value: _app.semesterStart.isEmpty ? '设置' : '修改',
              onTap: _pickStartDate,
            ),
            SettingRow(
              label: '当前教学周',
              value: _app.currentWeek > 0 ? '第 ${_app.currentWeek} 周' : '未知',
            ),
            SettingRow(
              label: '节次作息',
              subtitle: SectionTimeStore.isDefault() ? '跟随学校官网时刻表' : '已自定义',
              value: SectionTimeStore.hint(),
              onTap: _editSectionTimes,
            ),
            // 「恢复官方」只在自定义过之后出现 —— 没改过的用户不需要它，
            // 而改过的用户必须有一条回到「跟随官网」的路：
            // 否则一旦保存过，就再也不会被官网同步覆盖了。
            if (!SectionTimeStore.isDefault())
              SettingRow(
                label: '恢复官方作息',
                subtitle: '清除自定义，之后跟随学校官网自动更新',
                value: '恢复',
                onTap: _restoreOfficialSectionTimes,
              ),
            SettingRow(
              label: '校历与作息表',
              subtitle: _calendarHint,
              value: '查看',
              onTap: _openCalendar,
            ),
          ],
        ),
        const SizedBox(height: Gaps.m),

        const GroupTitle('上课提醒'),
        ValueListenableBuilder<_ReminderState>(
          valueListenable: _reminderState,
          builder: (BuildContext context, _ReminderState state, Widget? _) {
            final int count = _reminderOn ? (state.overview?.count ?? 0) : 0;
            return GroupBox(
              children: <Widget>[
                SwitchListTile(
                  title: Text(
                    '上课提醒',
                    style: TextStyle(fontSize: 15, color: context.textPrimary),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: Gaps.m,
                  ),
                  value: _reminderOn,
                  onChanged: _changingReminder ? null : _toggleReminder,
                ),
                if (state.permission == false)
                  SettingRow(
                    label: '系统通知权限',
                    value: '前往设置',
                    onTap: _openNotificationSettings,
                  ),
                SettingRow(
                  label: '提前提醒',
                  value: '课前 $_advance 分钟',
                  onTap: _pickAdvance,
                ),
                SettingRow(
                  label: '计划通知',
                  subtitle: _planStatus(state),
                  value: count > 0 ? '$count 条' : '',
                  onTap: _openPlan,
                ),
                SettingRow(
                  label: '后台存活保护',
                  subtitle: '在 Android 系统设置中管理电池优化',
                  value: switch (_batteryExempt) {
                    true => '已豁免',
                    false => '未豁免',
                    null => '查看',
                  },
                  onTap: () => _openSystemSettings(
                    'openBatteryOptimizationSettings',
                    '无法打开系统电池优化设置',
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: Gaps.m),

        // ---- 桌面卡片 ----
        const GroupTitle('桌面卡片'),
        GroupBox(
          children: <Widget>[
            SettingRow(
              label: '今日课程卡片',
              // 副标题在「还不能用」时说明原因，否则留空 ——
              // 卡片本身在桌面上一眼可见，这里不必重复它的内容。
              subtitle: _cardHint,
              // 「刷新」改成「添加桌面卡片」。
              //
              // ===== 为什么换 =====
              // 原来的「刷新」只是把快照重推一次，而课表**任何**改动都已经
              // 自动同步了（见 CardSnapshotStore 的调用点），用户没有需要
              // 手动刷新的场景 —— 它基本是空操作，反而让人以为
              // 「卡片不会自动更新，得点这里」。
              //
              // 用户真正会遇到的困难是**第一次怎么把卡片放到桌面**：
              // 要长按空白 → 找小部件 → 翻到「hi山财」，路径不直观。
              // 因此改成「一键添加」，点击直接向系统发起添加请求。
              //
              // 按钮用液态玻璃（`GlassButton.custom`），与校历按钮同一套 ——
              // 保持整个应用的控件语言一致，而不是混进一个 Material 文字按钮。
              // 这一行的 `onTap` 不再设置：交互收敛到按钮上，
              // 否则「点行」与「点按钮」是两件都触发添加的事，语义重复。
              action: GestureDetector(
                onTap: _addWidget,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(Gaps.radiusSm),
                    border: Border.all(color: context.dividerColor),
                    color: context.surfaceVariant,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.add_to_home_screen_outlined,
                        size: 15,
                        color: context.brandColor,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '添加桌面卡片',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: context.brandColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(Gaps.m, 0, Gaps.m, 12),
              child: Text(
                '长按桌面空白处添加桌面卡片，或点击「添加桌面卡片」按钮一键添加到桌面',
                style: TextStyle(fontSize: 11, height: 1.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: Gaps.m),

        const SizedBox(height: Gaps.m),

        // ---- 账号 ----
        const GroupTitle('账号'),
        GroupBox(
          children: <Widget>[
            SettingRow(
              label: '学号',
              value: _app.studentId.isNotEmpty ? _app.studentId : _app.account,
            ),
            if (_app.studentName.isNotEmpty)
              SettingRow(label: '姓名', value: _app.studentName),
            SettingRow(label: '退出登录', danger: true, onTap: _confirmLogout),
          ],
        ),
        const SizedBox(height: Gaps.m),

        const SizedBox(height: Gaps.m),

        // ---- 关于 ----
        const GroupTitle('关于'),
        GroupBox(
          children: <Widget>[
            const SettingRow(label: 'hi山财 v1.2.0'),
            // 开源地址：点按用系统浏览器打开。
            //
            // 为什么放在这里（而不是项目主页那种独立入口）：它属于
            // 「这是谁做的、代码在哪」这类信息，与版本号同一层级；
            // 而设置页是用户想找这类信息的唯一去处。
            SettingRow(label: '开源地址', subtitle: kRepoUrl, onTap: _openRepo),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gaps.m, 0, Gaps.m, 12),
              child: Text(
                '数据来源：$kBaseOrigin\n'
                '本应用为个人学习用途的第三方客户端，仅供查询本人教务数据。'
                '应用不保存密码（除非你主动勾选记住），仅在本机保存会话与偏好设置。'
                '课表可离线查看。',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.6,
                  color: context.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 用系统浏览器打开开源仓库地址。
  ///
  /// 走原生通道（见 MainActivity 的 openUrl）而不是引 url_launcher：
  /// 本项目在插件兼容上多次踩坑，而这里只需一个 ACTION_VIEW Intent。
  ///
  /// 失败时给一条页面内提示 —— 本应用的壳是 GlassScaffold
  /// （内部 CupertinoPageScaffold），树里**没有 Material 的 Scaffold**，
  /// 而 `ScaffoldMessenger.showSnackBar` 断言必须有已注册的 Scaffold，
  /// 所以 SnackBar 在这里既显示不出来、debug 下还会直接抛断言
  /// （这个坑在 PDF 下载那里踩过）。
  Future<void> _openRepo() async {
    try {
      final bool? ok = await const MethodChannel(
        'com.sdufe.hisdufe_jw/pdf',
      ).invokeMethod<bool>('openUrl', <String, String>{'url': kRepoUrl});
      if (ok == true || !mounted) {
        return;
      }
      setState(() => _hint = '无法打开浏览器');
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() => _hint = '无法打开浏览器');
    }
  }

  /// 节次作息编辑（保留，因为提醒时间完全依赖它）
  Future<void> _editSectionTimes() async {
    final List<SectionTime> draft = SectionTimeStore.all()
        .map((SectionTime s) => SectionTime(s.index, s.label, s.start, s.end))
        .toList();
    final List<TextEditingController> start = draft
        .map((SectionTime s) => TextEditingController(text: s.start))
        .toList();
    final List<TextEditingController> end = draft
        .map((SectionTime s) => TextEditingController(text: s.end))
        .toList();

    final bool? saved = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) =>
          SectionTimeDialog(draft: draft, start: start, end: end),
    );

    if (saved == true) {
      // 校验与规范化交给 store 里的纯函数（见 validateAndBuild）。
      //
      // 这段逻辑曾经**写错过**：校验读输入框的新值，保存却写了打开弹窗时的
      // 旧 `draft`，表现为「改了时间点保存没反应」。抽成纯函数后可以直接
      // 对着契约写用例，不必再靠真机点。
      String? problem;
      final List<SectionTime>? edited = SectionTimeStore.validateAndBuild(
        starts: start.map((TextEditingController c) => c.text).toList(),
        ends: end.map((TextEditingController c) => c.text).toList(),
        labels: draft.map((SectionTime s) => s.label).toList(),
        error: (String m) => problem = m,
      );
      if (edited == null) {
        if (mounted && problem != null) {
          setState(() => _hint = problem!);
        }
        for (final TextEditingController c in <TextEditingController>[
          ...start,
          ...end,
        ]) {
          c.dispose();
        }
        return;
      }
      if (mounted) {
        await SectionTimeStore.saveAll(edited);
        await _app.syncScheduleOutputs();
        if (mounted) {
          setState(() => _hint = '作息时间已保存');
        }
      }
    }
    for (final TextEditingController c in <TextEditingController>[
      ...start,
      ...end,
    ]) {
      c.dispose();
    }
  }

  /// 清除自定义作息，回到「跟随官网」。
  ///
  /// 两个作用：把时刻恢复成内置的官方值，并**清掉自定义标记**，
  /// 使后续的官网同步重新生效（判据见 [SectionTimeStore.isDefault]）。
  Future<void> _restoreOfficialSectionTimes() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('恢复官方作息'),
        content: const Text(
          '将清除你自定义的节次时间，恢复为学校官方时刻表，'
          '之后随官网自动更新。是否继续？',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      return;
    }
    await SectionTimeStore.resetToDefault();
    await _app.syncScheduleOutputs();
    if (mounted) {
      setState(() => _hint = '已恢复官方作息');
    }
  }
}
