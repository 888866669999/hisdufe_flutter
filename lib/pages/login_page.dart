/// 登录页（纸墨课表 · Paper & Ink）
///
/// ===== 设计 =====
/// 把登录做成手账的「扉页」：朱砂印章 + 字标、大标题「欢迎回来」、细线纸面卡片；
/// **学号、密码、验证码在同一屏一次填完**，点一次「登 录」提交
/// （早先是「账号 → 密码与验证码」两步，按用户要求合并为一屏）。
/// 主按钮是墨色实心块（夜间自动反转为骨白块），错误文案用朱砂。
///
/// ===== 验证码自动识别 =====
/// 进页面就取图并自动识别、**填入**输入框（不是静默提交）：
/// 识别率约九成，剩下一成必须让用户能看见并改正。
/// 识别与图片是**同一张**：图变了、文本也必须跟着变。
/// 登录失败后换一张新图并重新识别。
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../common/result.dart';
import '../data/app_state.dart';
import '../data/captcha_solver.dart';
import '../data/credential_store.dart';
import '../data/pref_store.dart';
import '../network/qz_api.dart';
import '../theme/theme.dart';
import '../widgets/credentials_box.dart';

const List<String> _kMonoFallback = <String>[
  'RobotoMono',
  'Roboto Mono',
  'Courier New',
  'Consolas',
];

TextStyle _mono({
  double size = 11,
  FontWeight weight = FontWeight.w700,
  Color? color,
  double? letterSpacing,
}) {
  return TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: _kMonoFallback,
    fontSize: size,
    fontWeight: weight,
    color: color,
    letterSpacing: letterSpacing,
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({required this.onLoggedIn, super.key});

  final VoidCallback onLoggedIn;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final AppState _app = AppState.instance;
  late final QzApi _session = _app.api;
  bool get _isCurrent => mounted && _app.isCurrentSession(_session);

  final TextEditingController _account = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _captcha = TextEditingController();

  bool _busy = false;
  bool _remember = false;
  String _error = '';

  Uint8List? _captchaBytes;

  /// 正在识别验证码
  bool _solving = false;

  /// 验证码提示（正在识别 / 已自动识别 / 未能识别）
  String _captchaHint = '';

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _account.dispose();
    _password.dispose();
    _captcha.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await _prefill();
    if (!_isCurrent) return;
    // 单屏登录：进页面就取验证码并自动识别填入
    await _refreshCaptcha();
  }

  Future<void> _prefill() async {
    // 账号总是回填（它不算敏感信息，且能少了每次输 12 位学号）
    final String saved = PrefStore.loadAccount();
    if (saved.isNotEmpty && _account.text.isEmpty) {
      _account.text = saved;
    }

    final Credential? cred = await CredentialStore.load();
    if (!_isCurrent) return;
    if (cred != null &&
        cred.account == _account.text.trim() &&
        _password.text.isEmpty) {
      _password.text = cred.password;
      // 密码来自密钥库 ⇒ 之前勾过「记住账号密码」，勾选框要跟着回填。
      if (!_remember) {
        setState(() => _remember = true);
      }
    }
  }

  /// 取一张新验证码，并自动识别填入。
  Future<void> _refreshCaptcha() async {
    if (_solving || _busy || !_isCurrent) {
      return;
    }
    setState(() {
      _solving = true;
      _captchaHint = '正在识别验证码…';
    });

    final CaptchaSolve? r = await CaptchaSolver.solve(
      _session.fetchCaptcha,
    );
    if (!_isCurrent) return;
    if (r == null) {
      setState(() {
        _solving = false;
        _captchaBytes = null;
        _captchaHint = '';
        _error = '验证码获取失败，请点击图片重试';
      });
      return;
    }
    setState(() {
      _solving = false;
      _captchaBytes = r.bytes;
      _error = '';
      if (r.ocrOk) {
        _captcha.text = r.text;
        _captchaHint = '已自动识别，如有误请直接修改';
      } else {
        // 识别失败不清空已有输入（可能用户已手输），只提示
        _captchaHint = '未能自动识别，请手动输入';
      }
    });
  }

  Future<void> _submit() async {
    if (_busy || _solving || !_isCurrent) return;
    final String account = _account.text.trim();
    final String password = _password.text;
    final String captcha = _captcha.text.trim();
    final bool remember = _remember;
    if (account.isEmpty) {
      setState(() => _error = '请输入学号');
      return;
    }
    if (password.isEmpty) {
      setState(() => _error = '请输入密码');
      return;
    }
    if (captcha.isEmpty) {
      setState(() => _error = '请输入验证码');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final LoginResult res = await _session.login(account, password, captcha);
      if (!_isCurrent) return;
      if (res.success) {
        final bool committed = await _app.onLoggedIn(
          account,
          session: _session,
          password: password,
          rememberPassword: remember,
        );
        if (_isCurrent && committed) widget.onLoggedIn();
        return;
      }
      setState(() {
        _busy = false;
        _error = res.message.isNotEmpty ? res.message : '登录失败，请重试';
      });
      // 验证码是一次性的，失败后必须换一张；新图会重新自动识别
      _captcha.text = '';
      await _refreshCaptcha();
    } catch (e) {
      if (!_isCurrent) {
        return;
      }
      setState(() {
        _busy = false;
        _error = _describeLoginError(e);
      });
    }
  }

  String _describeLoginError(Object e) {
    if (e is AppError) {
      return e.toUserText();
    }
    return '登录失败，请重试';
  }

  // ==================== 界面（纸墨版 · 单屏） ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.schedBgColor,
      // 键盘弹出时压缩布局，保证按钮可见
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _brandRow(),
                  const SizedBox(height: 24),
                  _headline(),
                  const SizedBox(height: 18),
                  _paperCard(child: _form()),
                  const SizedBox(height: 20),
                  _footNote(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 朱砂印章 + 字标 + 右侧「教务系统 · 只读」。
  Widget _brandRow() {
    return Row(
      children: <Widget>[
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: context.brandColor,
            borderRadius: BorderRadius.circular(6),
          ),
          alignment: Alignment.center,
          child: const Text(
            '财',
            style: TextStyle(
              fontFamily: 'serif',
              fontSize: 16,
              fontWeight: FontWeight.w900,
              height: 1.1,
              color: Color(0xFFFDF6EC),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          'hi山财',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: context.textPrimary,
          ),
        ),
        const Spacer(),
        Text(
          '教务系统 · 只读',
          style: _mono(size: 9, color: context.textTertiary, letterSpacing: 1.2),
        ),
      ],
    );
  }

  /// 大标题「欢迎回来」+ 朱砂「山财」印章。
  Widget _headline() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '山东财经大学 · 教务系统',
                style: _mono(
                  size: 9.5,
                  weight: FontWeight.w600,
                  color: context.textTertiary,
                  letterSpacing: 1.4,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '欢迎回来',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  height: 1.08,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        _stamp('山财'),
      ],
    );
  }

  /// 朱砂印章（两字竖排、微旋），与课表报头的「本周」印章同一形制。
  Widget _stamp(String text) {
    final String a = text.substring(0, 1);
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
            border: Border.all(color: const Color(0x66FFF4E9), width: 1.2),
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

  /// 纸面卡片：纸面底 + 细线边 + 16px 圆角。
  Widget _paperCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.dividerColor),
      ),
      child: child,
    );
  }

  /// 单屏表单：学号 + 密码与验证码同框 + 记住账号密码 + 登录。
  Widget _form() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // ---- 学号 ----
        Row(
          children: <Widget>[
            Text(
              '学号',
              style: _mono(
                size: 9.5,
                color: context.textTertiary,
                letterSpacing: 1.6,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              'STUDENT ID',
              style: _mono(
                size: 9,
                weight: FontWeight.w600,
                color: context.textTertiary.withValues(alpha: 0.7),
                letterSpacing: 1.4,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: context.surfaceVariant,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: context.dividerColor),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.badge_outlined,
                size: 18,
                color: context.textSecondary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _account,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontFamilyFallback: _kMonoFallback,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                  color: context.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: '请输入学号',
                  hintStyle: TextStyle(
                    fontFamily: null,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0,
                    color: context.textTertiary,
                  ),
                  filled: false,
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                ),
              ),
            ),
          ],
        ),
        Container(height: 1, color: context.dividerColor),
        const SizedBox(height: 14),

        // ---- 密码与验证码同框（与重新验证弹窗共用同一组件） ----
        CredentialsBox(
          password: _password,
          captcha: _captcha,
          captchaBytes: _captchaBytes,
          solving: _solving,
          onRefreshCaptcha: () {
            _captcha.text = '';
            _refreshCaptcha();
          },
          onSubmit: _submit,
        ),
        if (_captchaHint.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              if (_solving)
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.textTertiary,
                  ),
                ),
              if (_solving) const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _captchaHint,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.textTertiary,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        _rememberRow(),
        if (_error.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          _errorText(),
        ],
        const SizedBox(height: 16),
        _primaryButton('登 录'),
      ],
    );
  }

  Widget _errorText() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 3,
          height: 13,
          margin: const EdgeInsets.only(top: 2, right: 6),
          color: context.dangerColor,
        ),
        Expanded(
          child: Text(
            _error,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: context.dangerColor,
            ),
          ),
        ),
      ],
    );
  }

  /// 纸墨复选框：勾选 = 朱砂实心小方块 + 白勾。
  Widget _rememberRow() {
    return GestureDetector(
      onTap: () => setState(() => _remember = !_remember),
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: <Widget>[
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: _remember ? context.brandColor : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: _remember ? context.brandColor : context.textTertiary,
                width: 1.5,
              ),
            ),
            alignment: Alignment.center,
            child: _remember
                ? const Icon(Icons.check, size: 13, color: Color(0xFFFFF9F0))
                : null,
          ),
          const SizedBox(width: 8),
          Text(
            '记住账号密码',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: context.textSecondary,
            ),
          ),
          const Spacer(),
          Text(
            '存于系统密钥库',
            style: _mono(size: 9, color: context.textTertiary, letterSpacing: 0.3),
          ),
        ],
      ),
    );
  }

  /// 主按钮：墨色实心块（夜间自动反转为骨白底 + 墨字）。
  Widget _primaryButton(String label) {
    final bool disabled = _busy;
    final Color fg = context.schedBgColor;
    return GestureDetector(
      onTap: disabled ? null : _submit,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: disabled ? 0.55 : 1,
        child: Container(
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: context.textPrimary,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                disabled ? '请稍候…' : label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2,
                  color: fg,
                ),
              ),
              if (!disabled) ...<Widget>[
                const SizedBox(width: 6),
                Icon(Icons.arrow_forward_rounded, size: 16, color: fg),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _footNote() {
    return Column(
      children: <Widget>[
        Container(height: 1, color: context.dividerColor),
        const SizedBox(height: 12),
        Text(
          '仅用于本人账号的正当学习用途 · 只读访问 · 低频请求',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 10.5,
            letterSpacing: 0.3,
            color: context.textTertiary,
          ),
        ),
      ],
    );
  }
}
