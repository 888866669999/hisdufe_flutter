/// 内容区的表面：**纸墨（Paper & Ink）**，集中定义。
///
/// ===== 历史与现状 =====
/// 早先这里是「Material 3 实心面 / 液态玻璃」两套材质的分派点。
/// 前端重设计后统一为「纸墨课表」一套语言：暖纸底、纸面卡片、细线分栏、
/// 朱砂只做强调；入夜换成「夜间墨色」（token 在 theme.dart 的 AppColors）。
/// 保留类名 `GlassKit` 与方法签名，调用方（15 个页面/组件）无需改名。
///
/// ===== 约定 =====
///   - 卡片 = 纸面底（surface）+ 1px 细线（divider）+ 小圆角（10–12）；
///   - 不再有任何模糊 / 折射 / 半透明叠加（省 GPU，文字对比度也更高）；
///   - 深浅色由 `context.*Color` 扩展自动取值，不必分两套常量。
library;

import 'package:flutter/material.dart';

import 'theme.dart';

class GlassKit {
  /// 弹窗/卡片的圆角（与 `Gaps.radius` 一致，避免同页方圆混用）
  static const double radius = 14;
  static const double radiusSm = 10;

  /// 导航栏等贴边元素的圆角
  static const double radiusBar = 16;

  /// 顶栏控件的统一高度与字号（保留常量：其它控件仍在引用）
  static const double topBarControlH = 32;
  static const double topBarControlFs = 12.5;

  /// 纸面卡片：纸面底 + 细线边 + 小圆角。
  static Widget surface(
    BuildContext context, {
    required Widget child,
    double radius = radius,
    bool interactive = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: context.dividerColor),
      ),
      child: child,
    );
  }

  /// 列表项 / 分组卡片：与 [surface] 同语言，可带内边距。
  static Widget listCard(
    BuildContext context, {
    required Widget child,
    double radius = radius,
    EdgeInsetsGeometry? padding,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: context.dividerColor),
      ),
      padding: padding,
      child: child,
    );
  }

  /// 统计条 / 独立面板：与 [listCard] 同一套纸面。
  static Widget panel(
    BuildContext context, {
    required Widget child,
    double radius = radius,
    EdgeInsetsGeometry? padding,
  }) {
    return listCard(context, radius: radius, padding: padding, child: child);
  }

  /// 筛选栏 / 工具条：整条纸面横栏。
  static Widget toolbar(
    BuildContext context, {
    required Widget child,
    EdgeInsetsGeometry? padding,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: context.dividerColor),
      ),
      padding: padding,
      child: child,
    );
  }

  /// 输入框 / 选择器底衬：细线描边的纸面（替换早先的药丸玻璃/药丸实心）。
  static Widget fieldBackdrop(BuildContext context, {required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(radiusSm),
        border: Border.all(color: context.dividerColor),
      ),
      child: child,
    );
  }

  /// 扁平输入底衬（节次作息的两个时刻框等矮字段）。
  static Widget flatPill(
    BuildContext context, {
    required Widget child,
    double? height,
    EdgeInsetsGeometry? padding,
  }) {
    return Container(
      height: height,
      padding: padding ?? const EdgeInsets.all(1),
      decoration: BoxDecoration(
        color: context.surfaceVariant,
        borderRadius: BorderRadius.circular(radiusSm),
        border: Border.all(color: context.dividerColor),
      ),
      child: child,
    );
  }

  /// 分段控件底衬（弹窗里的「每周 / 单周 / 双周」这类选择）。
  /// 选中态是实心朱砂（与主题 primary 一致），未选中是细线纸面。
  static Widget pill(
    BuildContext context, {
    required Widget child,
    bool selected = false,
  }) {
    if (selected) {
      return Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(radiusSm),
        ),
        child: child,
      );
    }
    return fieldBackdrop(context, child: child);
  }
}
