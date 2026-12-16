<div align="center">

<img src="assets/logo.png" width="120" alt="hi山财" />

# hi山财 · 山东财经大学教务客户端

**把课表做成一本随身周计划手账 —— 纸墨课表 (Paper & Ink)**

Flutter · Android（手机 / 平板 / 折叠屏）· 强智教务系统

[![Flutter](https://img.shields.io/badge/Flutter-3.44-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.12-0175C2?logo=dart&logoColor=white)](https://dart.dev)
[![Platform](https://img.shields.io/badge/Android-7.0%2B%20(API%2024)-3DDC84?logo=android&logoColor=white)](#)
[![Version](https://img.shields.io/badge/version-1.2-C0432C)](#)
[![Tests](https://img.shields.io/badge/tests-337%20passed-2F6B61)](#)
[![License](https://img.shields.io/badge/License-MIT-211D17.svg)](LICENSE)

**[项目主页](https://888866669999.github.io/hisdufe_flutter/site/)** · [界面预览](#-界面预览) · [功能一览](#-功能一览) · [v1.2 更新](#-v12-纸墨课表) · [更新日志](CHANGELOG.md) · [构建运行](#-构建与运行) · [Star 趋势](#-star-趋势)

</div>

> 仅供个人账号的正当学习用途。只读访问教务系统，低频请求。
> 应用默认不保存密码；勾选「记住账号密码」后存入系统密钥库（Android Keystore），取消勾选或退出登录即清除。
> 本项目由 AI 协作开发（vibecode），并已完成一轮系统审查（[docs/审查报告.md](docs/审查报告.md)）与真机回归；未来大概率不会做功能性更新。

---

## 🎨 界面预览

> 下图为**演示用例**：虚构的示例学生、课程、教师与成绩，按实机版式绘制（设计看板见 [docs/design/redesign-paper-ink.html](docs/design/redesign-paper-ink.html)）。

<table>
  <tr>
    <td align="center" width="25%"><img src="docs/design/shots/01-timetable.png" width="210" /><br/><sub><b>课表 · 纸墨</b>（第 17 周，今天整列浅朱砂）</sub></td>
    <td align="center" width="25%"><img src="docs/design/shots/07-night-timetable.png" width="210" /><br/><sub><b>课表 · 夜间墨色</b>（跟随系统深色）</sub></td>
    <td align="center" width="25%"><img src="docs/design/shots/02-week-picker.png" width="210" /><br/><sub><b>周次选择</b>（跟随本周 / 全部 / 1–30 周方格）</sub></td>
    <td align="center" width="25%"><img src="docs/design/shots/03-scores.png" width="210" /><br/><sub><b>成绩单</b>（示例数据）</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/design/shots/04-calendar.png" width="210" /><br/><sub><b>校历与作息</b>（每格带第 N 周小注）</sub></td>
    <td align="center"><img src="docs/design/shots/06-classrooms.png" width="210" /><br/><sub><b>空教室</b>（松绿=空闲 / 划线=有课）</sub></td>
    <td align="center"><img src="docs/design/shots/05-profile.png" width="210" /><br/><sub><b>我的</b>（虚构示例学生）</sub></td>
    <td align="center"><img src="docs/design/shots/08-night-week-picker.png" width="210" /><br/><sub><b>夜间 · 周次选择</b></sub></td>
  </tr>
</table>

**平板横屏（1280 × 800）**：底部 dock 收进左侧 88px 墨线导航轨，课表页三栏 = 导航轨 / 宽课格（课名·教师·教室·单双周）/「今日」时间线侧栏。

<div align="center">
  <img src="docs/design/shots/13-tablet-timetable.png" width="88%" alt="平板横屏 · 课表" />
  <br/>
  <sub>平板横屏 · 课表（左：导航轨；中：宽课格；右：今日时间线 + 学期进度）</sub>
  <br/><br/>
  <img src="docs/design/shots/14-tablet-scores.png" width="88%" alt="平板横屏 · 成绩单" />
  <br/>
  <sub>平板横屏 · 成绩单（汇总收据横贯整行，课程账目两列并排）</sub>
</div>

---

## ✨ 功能一览

| 模块 | 状态 | 说明 |
|---|---|---|
| 登录 | 完成 | **学号 · 密码 · 验证码同屏**一次提交；验证码本机 ONNX 推理识别（实测 ≈92%）并自动填入；可记住账号密码（系统密钥库） |
| 课表 | 完成 | 整周固定一屏（7 天 × 5 节）；纸签分色（8 种颜料，同一门课同色）；**左右滑切换周次**；点大周次开周次方格；周次 / 单双周过滤；本地缓存 + **增删改**；「恢复为服务器数据」 |
| 成绩 | 完成 | 学期筛选 + 搜索 + 客户端汇总（总学分 / 加权绩点） |
| 培养方案 | 完成 | 课程概览（门数 / 总学分 / 总学时）+ 按体系分组 + **PDF 附件下载** |
| 通选课修读 | 完成 | 大类 → 具体课程；类别进度；可自录要求学分 |
| 空教室查询 | 完成 | 校区 / 教学楼 / 节次 / 周次 / 星期筛选；周次与星期为**客户端筛选**（离线可切） |
| 个人信息 | 完成 | 学籍卡片分组展示；敏感字段过滤 |
| 校历与作息 | 完成 | 校历由教务系统「教学周历」实时生成（随学年自动更新）；作息表取自学校官网 |
| 桌面卡片 | 完成 | Android App Widget：主应用写整周快照，卡片自行推算「今天」+ 跨天自愈闹钟 |
| 上课提醒 | 完成 | 本地通知，系统 AlarmManager 托管，应用关闭仍触发 |
| 外观 | 完成 | **纸墨（浅色）/ 夜间墨色（深色）**，跟随系统深浅色；**平板横屏**三栏布局 |
| 手势 | 完成 | **课表页左右滑切换周次**；其它页面左右滑切换主页面；tab 点击带动画切换 |

---

## 🆕 v1.2 纸墨课表

一次完整的前端重设计 + 一轮系统审查后的修复批次。

**视觉重设计：纸墨课表（Paper & Ink）**
- 设计语言从「液态玻璃」换成**手账 / 账簿**：暖纸底 `#F4EFE4`、纸面 `#FBF8F1`、墨 `#211D17`、朱砂 `#C0432C` 只留给「此刻 / 主操作」；时间、教室号、学分、绩点全部等宽数字对齐。
- 夜间墨色：暖炭底 `#14120E`、骨白字 `#EFE7D6`、提亮朱砂 `#E0674B` 做描边/文字、实心块用深一档 `#C2462E` 托住浅字；8 种课程颜料同步降明度提彩度。
- 移除 `liquid_glass_widgets` 的运行时依赖与初始化；`GlassKit` 统一改为纸墨表面；主题 token 集中在 `lib/theme/theme.dart`。
- 壳：底部纸面 dock；宽屏（≥600dp）左侧 88px 墨线导航轨；纸面顶栏。

**交互**
- **课表页左右滑切换周次**（左滑下一周 / 右滑上一周；「全部」时以当前周为基准；1–30 边界停住并持久化）。
- **其它页面左右滑切换主页面**（PageView；课表页禁用翻页，把横向手势让给切周次）。
- 周次选择：滚轮 → 「跟随本周 / 全部周次」卡片 + 1–30 周方格（本周朱砂实心并标「本周」）。
- 登录页重做：**账号、密码、验证码不再分两屏**，一屏填完一次提交；验证码进页面即取图并自动识别填入。
- 平板横屏课表页：宽课格（课名完整、教师·教室、单双周）+ 右侧「今日」时间线（已上完 / 下一节 / 待上）+ 学期进度。
- 培养方案页按用户要求移除「培养目标」文字块。

**修复（来自系统审查，均带回归测试或真机验证）**
- 🐛 **教务处调课 → 调回后整门课消失**：周次变成多段写法（`1-5,7-18(周)`）时旧解析只读第一段。现支持多段 / 离散周、相邻区间合并，并同步到提醒、桌面卡片与编辑器。
- 🐛 **跨学期不自动跟进**：开学日期与提醒学期不再「只写一次就不更新」；假期后台向教务确认当前学期；有旧课表缓存时也会切到新学期，不再永远读旧缓存。
- 🐛 **校历弹窗**：查看历史学期不再误报「开学日期不一致」并污染全局开学日 / 提醒学期；切换学期失败不再拿旧学期月历冒充。
- 🐛 **凭据与重登**：「记住账号密码」复选框随预填密码回填（不再静默清空密钥库）；重登弹窗改密后回写新密码、只自动识别 1 次；无人值守续期只提交 1 次登录；失败文案不再把含 `ticket=` 的 URL 亮在弹窗上；重登弹窗适配键盘遮挡。
- 🐛 **网络**：超时覆盖正文读取；`UrlGuard` 拦截十六进制 / 全写形式的 IPv4 映射 IPv6；下载被安全拦截时不再误报网络故障。
- 🐛 **解析与缓存**：培养方案正文与选课组列；个人信息缺表不再静默覆盖旧缓存；空教室初始化失败重试可用、切周次不再误联网、切校区竞态；头像随退出 / 换号清理；周次「全部」改用独立哨兵值。
- 🐛 **其他**：顶部渐变模糊 `setFloat` 下标错位（渐变失效）；`AndroidManifest` / Gradle 相关文档更新；构建环境增加 `kotlin.incremental=false` 规避 Windows 跨盘增量编译报错。

📄 完整审查结论见 **[docs/审查报告.md](docs/审查报告.md)** · 设计看板见 **[docs/design/redesign-paper-ink.html](docs/design/redesign-paper-ink.html)** · 实现细节与排查记录见 **[docs/技术笔记.md](docs/技术笔记.md)**。

---

## 📦 下载安装

前往 [Releases](https://github.com/888866669999/hisdufe_flutter/releases) 下载最新版本：

| 版本 | 说明 |
|---|---|
| `1.2`（最新） | 纸墨课表重设计 + 左右滑切周次 / 切页 + 一屏登录 + 审查修复批次 |
| `1.0.1` | 校历实时生成 + 三层缓存 + 自绘月历 |
| `1.0.0` | 首个公开版本 |

> 手机较新（2017 年后）装 `armv8`；装不上再试 `armv7` 或 `all`。完整变更见 [CHANGELOG.md](CHANGELOG.md)。

---

## 🛠 工程结构

```
lib/
├── main.dart                     入口；生命周期钩子
├── common/                       constants / result(AppError) / week_calc / url_guard
├── crypto/qz_encoder.dart        登录加密
├── network/                      cookie_jar / http_client / qz_api
├── parser/                       html_lite + 7 个页面解析器
│                                 (timetable / score / profile / plan / elective /
│                                  classroom / week_calendar)
├── model/                        models / classroom_models / reminder_plan / card_layout / captcha_charset
├── data/                         pref_store / credential_store / session_cookie_store
│                                 timetable_store / app_state / week_service
│                                 section_time_store / reminder_service
│                                 card_snapshot_store / captcha_model / captcha_solver
│                                 re_auth_service / avatar_store / pdf_store / pdf_saver
│                                 elective_requirement_store / page_cache(三层缓存)
│                                 academic_calendar / campus_calendar_service
│                                 semester_calendar_service
├── theme/                        theme.dart（纸墨 / 夜间墨色 token）
│                                 glass_kit.dart（纸墨表面） / material_style.dart
├── widgets/                      state_views / app_refresh / course_editor / reauth_dialog
│                                 credentials_box / glass_picker / glass_picker_field
│                                 calendar_sheet / semester_month_grid / section_time_dialog
│                                 requirement_editor_dialog / avatar_crop_dialog / top_fade_blur
│                                 score_filter_bar / score_record_card / score_summary_card
└── pages/                        shell + login / schedule / score / plan / elective /
                                  classroom / profile / settings + top_bar_slot
shaders/top_fade_blur.frag        顶部渐变模糊着色器
test/                             337 个用例（解析器 / 缓存 / 布局 / 提醒 / 页面 …）
test/fixtures/                    人工脱敏过的真实页面语料
CHANGELOG.md                     更新日志（1.2.0 / 1.0.1 / 1.0.0）
docs/技术笔记.md                  实现细节、排查记录、已知限制
docs/审查报告.md                  系统审查报告（9 路审查 + 独立复核）
docs/design/                      纸墨课表设计看板（HTML）+ 15 张渲染稿（shots/）
android/app/src/main/
├── AndroidManifest.xml
├── kotlin/.../MainActivity.kt
├── kotlin/.../TodayCourseWidgetProvider.kt     桌面卡片
└── res/layout/today_course_widget.xml
android/app/src/debug/jniLibs/x86_64/           模拟器专用的 ONNX 运行库
```

---

## 🚀 构建与运行

### 环境

- Flutter 3.44.2（Dart 3.12）
- Android SDK：compileSdk **36**、minSdk 24、targetSdk 36
- **JDK 17**（必需；JDK 21/25 会导致 Gradle 构建失败）

### 构建

```bash
flutter pub get
flutter build apk --debug      # 或 --release
```

产物：`build/app/outputs/flutter-apk/app-debug.apk`（含 arm64-v8a / armeabi-v7a / x86_64 三个 ABI）

> 若构建卡在依赖或环境，见 [docs/技术笔记.md](docs/技术笔记.md)「五、构建与运行」：
> `FLUTTER_STORAGE_BASE_URL=https://storage.googleapis.com`（镜像站缺 `flutter_embedding_*` 构件）、JDK 17、
> 以及 Windows 上 pub 缓存与项目跨盘时的 `kotlin.incremental=false`。

### 运行

```bash
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n com.sdufe.hisdufe_jw/.MainActivity
```

### 测试

```bash
flutter test
```

### 版本号

`pubspec.yaml` 的 `version` 为 `1.2.0+1002000`；`--split-per-abi` 时各 ABI 的 versionCode 会在此基础上偏移（armv7 +1000、armv8 +2000）。

---

## ⭐ Star 趋势

如果这个项目对你有帮助，欢迎点一个 Star ⭐

<div align="center">

[![Star History Chart](https://api.star-history.com/svg?repos=888866669999/hisdufe_flutter&type=Date)](https://star-history.com/#888866669999/hisdufe_flutter&Date)

</div>

---

## 🔒 隐私

- 只访问**你自己**的账号，只做只读查询，请求频率与手动刷网页相当。
- 除教务系统与学校官网外，**不向任何第三方发送数据**；验证码识别在本机完成（不调用云服务）。
- 密码默认不保存。勾选「记住账号密码」后存入系统密钥库（Android Keystore），取消勾选或退出登录即清除。
- 本地缓存（课表 / 成绩 / 培养方案等）只存在设备上，按账号分片；退出或换号时清理会话相关输出。

## 📚 非代码来源与致谢

- **作息表与校历**：取自[山东财经大学官网](https://www.sdufe.edu.cn/xyfw/zxxl.htm)公开页面与教务系统「教学周历」。
- **应用图标与校徽**：本人手绘。
- **验证码识别**：模型来自 [ddddocr](https://github.com/sml2h3/ddddocr)（MIT），随包内置 `assets/captcha.onnx`，二次分发请保留其许可声明。
- **开源依赖**：Flutter / Dart (BSD-3)、http (BSD-3)、shared_preferences (BSD-3)、flutter_secure_storage (BSD-3)、path_provider (BSD-3)、image_picker (Apache-2.0)、home_widget (BSD-3)、flutter_local_notifications (BSD-3)、timezone (BSD-2)、onnxruntime (MIT)、image (MIT)、flutter_lints (BSD-3)。

## 📄 License

以 MIT 许可开源，见 [LICENSE](LICENSE)。

**免责声明**：本项目为个人学习用途的第三方客户端，与山东财经大学无隶属关系，仅供查询本人教务数据。请遵守学校相关规定，不要用于批量抓取或任何非本人用途。
