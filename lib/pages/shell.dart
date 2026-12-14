/// 应用外壳：响应式布局 + 登录门卫 + 主导航（纸墨版）
///
/// 重设计后：
///   - 窄屏（< 600）：底部纸面 dock（5 个主 tab）；其它页左右滑切换主页面，
///     课表页左右滑切换周次（页面自己处理，所以课表页禁用 PageView 翻页）。
///   - 宽屏（>= 600）：左侧 88px 墨线导航轨（图标 + 标签 + 朱砂标线）。
///   - 顶栏是实心纸面细线栏：课表页不显示（它自带「第 N 周」报头）；
///     其余页面显示页面标题；设置页整屏覆盖并带返回按钮。
///
/// ===== 会话失效的处理 =====
/// 会话失效**不会**把用户踢回登录页：课表来自本地缓存，只看课表必须安静。
/// 只有用户点到需要联网的功能、请求被打回登录页时，才弹重新验证弹窗。
library;

import 'package:flutter/material.dart';

import '../data/app_state.dart';
import '../data/campus_calendar_service.dart';
import '../data/credential_store.dart';
import '../data/pref_store.dart';
import '../data/re_auth_service.dart';
import '../data/semester_calendar_service.dart';
import '../data/week_service.dart';
import '../model/models.dart';
import '../network/qz_api.dart';
import '../theme/theme.dart';
import '../widgets/reauth_dialog.dart';
import 'classroom_page.dart';
import 'elective_page.dart';
import 'login_page.dart';
import 'plan_page.dart';
import 'profile_page.dart';
import 'schedule_page.dart';
import 'score_page.dart';
import 'settings_page.dart';

class NavItem {
  const NavItem(this.key, this.label, this.icon);

  final String key;
  final String label;
  final IconData icon;
}

/// 底部 dock 与宽屏侧栏的导航项（不含「空教室」：只保留课表页右上角入口）。
const List<NavItem> kNavItems = <NavItem>[
  NavItem('schedule', '课表', Icons.calendar_month_outlined),
  NavItem('score', '成绩', Icons.bar_chart_outlined),
  NavItem('plan', '培养', Icons.menu_book_outlined),
  NavItem('elective', '通选', Icons.extension_outlined),
  NavItem('profile', '我的', Icons.person_outline),
];

/// 不在导航项里、但有独立标题的页面。
const Map<String, String> kExtraPageTitles = <String, String>{
  'settings': '设置',
  'classroom': '空教室',
};

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final AppState _app = AppState.instance;
  bool _restoring = true;
  String _active = 'schedule';

  /// 每个页面的重建代数：切账号/重新验证后自增，强制页面重建以丢弃旧数据
  int _epoch = 0;

  /// 主页面（5 个 nav 项）的分页控制器：左右滑切换页面。
  final PageController _pager = PageController();

  /// 进入设置前的页面（仅用于退出设置时回退）
  String _settingsFrom = 'schedule';

  @override
  void initState() {
    super.initState();
    _app.addListener(_onAppChanged);
    _restore();
  }

  @override
  void dispose() {
    _app.removeListener(_onAppChanged);
    _pager.dispose();
    super.dispose();
  }

  void _onAppChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  bool _isNavKey(String key) => kNavItems.any((NavItem n) => n.key == key);

  /// 切换页面（用户主动点 dock / 侧栏的唯一入口）。
  ///
  /// 除了改 `_active`，还要给 ReAuthService 留一个「这次是用户发起的」标记：
  /// 新页面的 `initState` 会自动拉数据，若此时会话已失效，需要立刻尝试
  /// 静默续期而不是等用户再点一次「重试」。见 ReAuthService.noteUserIntent。
  void _go(String key) {
    if (key == _active) {
      return;
    }
    ReAuthService.noteUserIntent();
    final int idx = kNavItems.indexWhere((NavItem n) => n.key == key);
    final bool fromNav = _isNavKey(_active);
    setState(() => _active = key);
    if (idx >= 0) {
      if (fromNav && _pager.hasClients) {
        // 同一棵 PageView 内滑动切页（元素保留，位置仍有效）
        _pager.animateToPage(
          idx,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      } else {
        // 从非导航页（空教室）回来：PageView 是重新挂载的（初始页 0），
        // 帧后在新的 ScrollPosition 上对齐到 idx。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pager.hasClients) {
            _pager.jumpToPage(idx);
          }
        });
      }
    }
  }

  /// 左右滑切页（PageView 的 onPageChanged）。
  ///
  /// 滑动是用户发起的导航行为，同样算「主动意图」。
  void _onPageSwiped(int index) {
    if (index < 0 || index >= kNavItems.length) {
      return;
    }
    final String key = kNavItems[index].key;
    if (key == _active) {
      return;
    }
    ReAuthService.noteUserIntent();
    setState(() {
      _active = key;
      _settingsFrom = key;
    });
  }

  /// 进入/退出设置时记住来路，实现「从哪来到哪去」。
  void _toggleSettings() {
    if (_active == 'settings') {
      final String back = _settingsFrom;
      _settingsFrom = 'schedule';
      _go(back);
    } else {
      _settingsFrom = _active;
      _go('settings');
    }
  }

  Future<void> _restore() async {
    final QzApi session = _app.api;
    await _app.restoreSession();
    final bool hasCred = await CredentialStore.exists();
    if (!mounted || !_app.isCurrentSession(session)) return;
    _app.hasCredential = hasCred;

    // 本地没有会话但密钥库里有账号密码 → 直接自动登录（超时兜底防卡启动页）。
    if (!_app.loggedIn && hasCred) {
      try {
        await ReAuthService.autoLoginAtStartup(attempts: 2)
            .timeout(const Duration(seconds: 30));
      } catch (_) {
        _app.expirePendingLogin(session);
      }
    }

    await WeekService.align();
    await _deriveSemesterStartIfMissing();
    if (mounted) {
      setState(() => _restoring = false);
    }
    _trySilentRenewal();
    _autoUpdateSemesterIfOutdated();
    _rescheduleReminders();
    _refreshCampusCalendarIfStale();
  }

  /// 开学日期为空时，用教学周历补上。失败静默。
  Future<void> _deriveSemesterStartIfMissing() async {
    if (_app.semesterStart.isNotEmpty) {
      return;
    }
    String code = _app.timetable?.semester ?? '';
    if (code.isEmpty) {
      code = PrefStore.loadLastSemester();
    }
    if (code.isEmpty) {
      final List<ChoiceItem> sems = await SemesterCalendarService.semesters();
      if (sems.isEmpty) {
        return;
      }
      code = sems.first.value;
    }
    await SemesterCalendarService.load(code);
  }

  /// 后台确认「当前学期是不是换了」（每天最多一次，仍在学期内不发请求）。
  Future<void> _autoUpdateSemesterIfOutdated() async {
    try {
      final String term = _app.reminderSemester.isNotEmpty
          ? _app.reminderSemester
          : (_app.timetable?.semester ?? PrefStore.loadLastSemester());
      if (term.isEmpty) {
        return;
      }
      await SemesterCalendarService.autoFetchIfOutdated(term);
    } catch (_) {
      // 学期探测失败不影响任何主流程
    }
  }

  /// 校历缓存超过 7 天就后台静默刷新一次。
  Future<void> _refreshCampusCalendarIfStale() async {
    try {
      if (!CampusCalendarService.isStale()) {
        return;
      }
      await CampusCalendarService.refresh();
    } catch (_) {
      // 校历抓取失败不应影响任何主流程
    }
  }

  /// 启动时的静默续期：成功无感，失败什么都不做（不弹窗、不登出）。
  Future<void> _trySilentRenewal() async {
    try {
      await ReAuthService.renewSilently();
    } catch (_) {
      // 任何异常都不该影响进入界面
    }
  }

  Future<void> _rescheduleReminders() async {
    try {
      await _app.syncScheduleOutputs();
    } catch (_) {
      // 提醒失败不应影响主流程
    }
  }

  Widget _pageFor(String key) {
    switch (key) {
      case 'schedule':
        return SchedulePage(
          key: ValueKey<String>('schedule-$_epoch'),
          onOpenClassroom: () => _go('classroom'),
        );
      case 'score':
        return ScorePage(key: ValueKey<String>('score-$_epoch'));
      case 'plan':
        return PlanPage(key: ValueKey<String>('plan-$_epoch'));
      case 'elective':
        return ElectivePage(key: ValueKey<String>('elective-$_epoch'));
      case 'classroom':
        return ClassroomPage(key: ValueKey<String>('classroom-$_epoch'));
      case 'profile':
        return ProfilePage(
          key: ValueKey<String>('profile-$_epoch'),
          onOpenSettings: _toggleSettings,
        );
      case 'settings':
        return SettingsPage(key: ValueKey<String>('settings-$_epoch'));
      default:
        return SchedulePage(key: ValueKey<String>('schedule-$_epoch'));
    }
  }

  String _titleOf() {
    final String? extra = kExtraPageTitles[_active];
    if (extra != null) {
      return extra;
    }
    for (final NavItem n in kNavItems) {
      if (n.key == _active) {
        return n.label;
      }
    }
    return 'hi山财';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _active == 'schedule',
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) {
          return;
        }
        if (_active == 'settings') {
          _toggleSettings();
        } else {
          _go('schedule');
        }
      },
      child: _buildScaffold(context),
    );
  }

  /// 设置页：整屏纸面（顶栏带返回 + 内容），不带 dock / 侧栏。
  Widget _settingsScreen(BuildContext context) {
    return Scaffold(
      backgroundColor: context.schedBgColor,
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: SettingsPage(key: ValueKey<String>('settings-$_epoch')),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _PaperTopBar(
              title: '设置',
              leading: _BackButton(onTap: _toggleSettings),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    if (_restoring || _app.loggingOut) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Image.asset('assets/logo.png', height: 64),
              const SizedBox(height: 12),
              Text(
                'hi山财',
                style: TextStyle(fontSize: 18, color: context.textPrimary),
              ),
            ],
          ),
        ),
      );
    }

    if (!_app.loggedIn) {
      return LoginPage(
        onLoggedIn: () {
          final int idx =
              kNavItems.indexWhere((NavItem n) => n.key == 'schedule');
          if (_pager.hasClients) _pager.jumpToPage(idx < 0 ? 0 : idx);
          setState(() {
            _epoch++;
            _active = 'schedule';
          });
          _rescheduleReminders();
        },
      );
    }

    if (_active == 'settings') {
      return _settingsScreen(context);
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double w = c.maxWidth;
        final bool wide = w >= kBpMedium;

        final Widget content = _contentWithTopBar(context, w);

        final Widget body = wide
            ? Row(
                children: <Widget>[
                  _SideNav(
                    active: _active,
                    onSelect: (String k) => _go(k),
                    onSettings: _toggleSettings,
                  ),
                  Expanded(child: content),
                ],
              )
            : Column(
                children: <Widget>[
                  Expanded(child: content),
                  _PaperDock(
                    active: _active,
                    onSelect: (String k) => _go(k),
                  ),
                ],
              );

        return Scaffold(
          backgroundColor: context.schedBgColor,
          body: Stack(
            children: <Widget>[
              body,
              if (_app.reauthPending)
                ReAuthDialog(
                  onDone: () {
                    setState(() {
                      _epoch++;
                      _app.clearReauthPending();
                    });
                  },
                  onGiveUp: ReAuthService.giveUp,
                ),
            ],
          ),
        );
      },
    );
  }

  /// 顶层内容：主页面 PageView + 可选的纸面顶栏。
  ///
  ///   - 课表页：不画顶栏（页面自带报头），PageView 物理设为不可滚
  ///     —— 横向滑动交给课表页自己的「左右滑切周次」。
  ///   - 其它主页面：左右滑切换主页面（PageView 默认物理）。
  ///   - 非导航页（空教室）：直接显示页面 + 顶栏标题（无 PageView）。
  Widget _contentWithTopBar(BuildContext context, double width) {
    final bool onSchedule = _active == 'schedule';
    final bool onNav = _isNavKey(_active);

    // 结构必须保持稳定：主页面永远是「Stack → Positioned.fill(PageView)」。
    // 早先课表页不套 Stack、其它页套 —— 切 tab 时 PageView 被卸载重挂，
    // 新建的 ScrollPosition 回到第 0 页，animateToPage 作用在旧位置上
    // 等于没动（表现为「点了成绩，顶栏变了、内容还是课表」）。
    if (!onNav) {
      // 非导航页（空教室）：不渲染 PageView，免得它抢走横向手势；
      // 回主导航时由 _go 在帧后 jumpToPage 对齐。
      return Stack(
        children: <Widget>[
          Positioned.fill(child: _wrapPage(context, _active)),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _PaperTopBar(title: _titleOf()),
          ),
        ],
      );
    }
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: PageView(
            controller: _pager,
            physics: onSchedule
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            onPageChanged: _onPageSwiped,
            children: <Widget>[
              for (final NavItem n in kNavItems) _wrapPage(context, n.key),
            ],
          ),
        ),
        if (!onSchedule)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _PaperTopBar(title: _titleOf()),
          ),
      ],
    );
  }

  Widget _wrapPage(BuildContext context, String key) {
    final Widget page = _pageFor(key);
    if (key == 'schedule') {
      return page;
    }
    // 培养 / 通选 / 我的 自己在滚动内容顶部补了 appBarInset（内容从顶栏下穿过）
    final bool selfInset =
        key == 'plan' || key == 'elective' || key == 'profile';
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: selfInset
            ? page
            : Padding(
                padding: EdgeInsets.only(top: appBarInset(context)),
                child: page,
              ),
      ),
    );
  }
}

/// 纸面顶栏：实心纸底 + 底部细线 + 大标题。非课表页使用。
class _PaperTopBar extends StatelessWidget {
  const _PaperTopBar({required this.title, this.leading});

  final String title;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final double top = MediaQuery.paddingOf(context).top;
    return Container(
      height: top + kAppBarHeight,
      padding: EdgeInsets.only(top: top),
      decoration: BoxDecoration(
        color: context.schedBgColor,
        border: Border(bottom: BorderSide(color: context.dividerColor)),
      ),
      child: Row(
        children: <Widget>[
          if (leading != null)
            Padding(padding: const EdgeInsets.only(left: 16), child: leading!)
          else
            const SizedBox(width: 20),
          const SizedBox(width: 12),
          Text(
            title,
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              height: 1.1,
              color: context.textPrimary,
            ),
          ),
          const Spacer(),
          const SizedBox(width: 16),
        ],
      ),
    );
  }
}

/// 顶栏返回按钮：描边小方块（纸墨版）。
class _BackButton extends StatelessWidget {
  const _BackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: context.dividerColor),
        ),
        child: Icon(Icons.chevron_left, size: 20, color: context.textSecondary),
      ),
    );
  }
}

/// 窄屏底部纸面 dock：5 个主 tab，选中项朱砂 + 顶部短标线。
class _PaperDock extends StatelessWidget {
  const _PaperDock({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final int activeIndex =
        kNavItems.indexWhere((NavItem n) => n.key == active);
    return Container(
      decoration: BoxDecoration(
        color: context.schedBgColor,
        border: Border(top: BorderSide(color: context.dividerColor)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: <Widget>[
              for (int i = 0; i < kNavItems.length; i++)
                Expanded(
                  child: _DockTab(
                    item: kNavItems[i],
                    selected: i == activeIndex,
                    onTap: () => onSelect(kNavItems[i].key),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockTab extends StatelessWidget {
  const _DockTab({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color color = selected ? context.brandColor : context.textTertiary;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        alignment: Alignment.topCenter,
        children: <Widget>[
          if (selected)
            Container(
              width: 20,
              height: 2.5,
              decoration: BoxDecoration(
                color: context.brandColor,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(2),
                ),
              ),
            ),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(item.icon, size: 22, color: color),
              const SizedBox(height: 3),
              Text(
                item.label,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: color,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 宽屏左侧导航轨（88px）：印章 + 字标 + 图标标签列 + 底部设置。
class _SideNav extends StatelessWidget {
  const _SideNav({
    required this.active,
    required this.onSelect,
    required this.onSettings,
  });

  final String active;
  final ValueChanged<String> onSelect;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 88,
      decoration: BoxDecoration(
        color: context.schedBgColor,
        border: Border(right: BorderSide(color: context.dividerColor)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          children: <Widget>[
            const SizedBox(height: 16),
            // 朱砂印章 + 字标
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: context.brandColor,
                borderRadius: BorderRadius.circular(6),
              ),
              alignment: Alignment.center,
              child: const Text(
                '财',
                style: TextStyle(
                  fontFamily: 'serif',
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFFFF3E6),
                  height: 1.1,
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              'hi山财',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(height: 26),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: <Widget>[
                  for (final NavItem n in kNavItems)
                    _RailTab(
                      icon: n.icon,
                      label: n.label,
                      selected: n.key == active,
                      onTap: () => onSelect(n.key),
                    ),
                  const SizedBox(height: 8),
                  Divider(
                    height: 1,
                    indent: 20,
                    endIndent: 20,
                    color: context.dividerColor,
                  ),
                  const SizedBox(height: 8),
                  _RailTab(
                    icon: Icons.tune,
                    label: '设置',
                    selected: false,
                    onTap: onSettings,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailTab extends StatelessWidget {
  const _RailTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color color = selected ? context.brandColor : context.textTertiary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Container(
              height: 58,
              decoration: selected
                  ? BoxDecoration(
                      color: context.surfaceColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: context.dividerColor),
                    )
                  : null,
              alignment: Alignment.center,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, size: 21, color: color),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Positioned(
                left: -12,
                top: 14,
                bottom: 14,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: context.brandColor,
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(2),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 断点常量（与鸿蒙版同一组数值）
const double kBpMedium = 600;
const double kBpLarge = 840;
