/// 应用入口
library;

import 'package:flutter/material.dart';

import 'data/app_state.dart';
import 'data/pref_store.dart';
import 'data/reminder_service.dart';
import 'pages/shell.dart';
import 'theme/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PrefStore.init();
  await AppState.instance.init();
  try {
    await ReminderService.init();
  } catch (_) {
    // 通知服务异常时仍可进入应用，之后同步提醒时会重试。
  }
  runApp(const SdufeApp());
}

class SdufeApp extends StatefulWidget {
  const SdufeApp({super.key});

  @override
  State<SdufeApp> createState() => _SdufeAppState();
}

class _SdufeAppState extends State<SdufeApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 前后台切换时维护会话与卡片快照。
  ///
  /// 为什么需要：服务器可能在交互过程中轮换过 JSESSIONID，及时写回本地
  /// 才能保住登录态；卡片快照同理（桌面卡片由系统进程读取）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final AppState app = AppState.instance;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      app.persistSession();
      app.pushCardSnapshot();
    } else if (state == AppLifecycleState.resumed) {
      // 回到前台也同步一次卡片。
      //
      // 为什么两处都要：退到后台那次推送**可能来不及完成** ——
      // 进程随时会被系统冻结或回收，异步的「写盘 + 通知卡片」就断在半路，
      // 桌面于是停在旧内容。回到前台时应用确定还活着，补一次几乎必然成功。
      // 这是纯本地计算（不联网），开销可以忽略。
      app.syncScheduleOutputs();
    }
  }

  @override
  Widget build(BuildContext context) {
    // 纸墨（Paper & Ink）主题：浅色 = 纸墨，深色 = 夜间墨色，跟随系统深浅色。
    // 玻璃库已不再使用 —— 界面全部是实心纸面 / 细线 / 等宽数字。
    return MaterialApp(
      title: 'hi山财',
      debugShowCheckedModeBanner: false,
      // 去掉滚动到边界时的拉伸/发光视觉效果（理由见 git 历史里的原注释）。
      scrollBehavior: const _NoOverscrollBehavior(),
      // 包一层透明 Material：保证树里有 Material 祖先。
      builder: (BuildContext context, Widget? child) => Material(
        type: MaterialType.transparency,
        child: child!,
      ),
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const AppShell(),
    );
  }
}

/// 不绘制 overscroll 指示器的滚动行为。
///
/// 只覆盖 `buildOverscrollIndicator`：滚动物理、手势、回弹全部沿用平台默认，
/// 因此只去掉「到边界时那层拉伸/发光」的视觉效果，不改操作手感。
class _NoOverscrollBehavior extends MaterialScrollBehavior {
  const _NoOverscrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    // 直接返回子树 = 不叠任何指示器
    return child;
  }
}
