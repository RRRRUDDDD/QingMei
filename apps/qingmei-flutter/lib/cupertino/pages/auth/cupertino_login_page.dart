import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../features/auth/login_page.dart'
    show CaptchaDialogLauncher, normalizeZhumaMobile, sanitizeLoginRedirect;
import '../../../widgets/window_titlebar.dart' show isWindowsDesktopRuntime;
import '../../widgets/cupertino_captcha_dialog.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';
import '../../widgets/cupertino_window_titlebar.dart';

/// Pure Apple HIG Login page supporting QR code polling and SMS + Aliyun Captcha 2.0.
class CupertinoLoginPage extends ConsumerStatefulWidget {
  const CupertinoLoginPage({
    super.key,
    this.redirectTo,
    this.captchaDialogLauncher = showCupertinoAliyunCaptchaDialog,
    this.forceShowWindowsTitleBarForTest = false,
  });

  final String? redirectTo;
  final CaptchaDialogLauncher captchaDialogLauncher;
  final bool forceShowWindowsTitleBarForTest;

  @override
  ConsumerState<CupertinoLoginPage> createState() => _CupertinoLoginPageState();
}

class _CupertinoLoginPageState extends ConsumerState<CupertinoLoginPage>
    with WidgetsBindingObserver {
  static const _qrPollInterval = Duration(milliseconds: 1500);

  int _tabIndex = 0; // 0: QR, 1: SMS

  // QR state
  QrCodePayload? _qrPayload;
  QrLoginPollStatus _qrStatus = QrLoginPollStatus.waiting;
  String? _qrTerminalMessage;
  bool _qrLoading = true;
  int _qrTotalSecs = 120;
  int _qrRemainingSecs = 120;
  DateTime? _qrExpiresAt;
  Timer? _qrCountdownTimer;
  Timer? _qrPollTimer;
  bool _isPollingRequest = false;
  int _consecutivePollErrors = 0;
  int _qrGeneration = 0;
  bool _isAppForeground = true;

  // SMS state
  final _mobileCtrl = TextEditingController();
  final _smsCodeCtrl = TextEditingController();
  final _mobileFocus = FocusNode();
  final _smsCodeFocus = FocusNode();
  bool _sendingSms = false;
  bool _submittingSms = false;
  int _smsCooldownSecs = 0;
  Timer? _smsCooldownTimer;
  SmsLoginResult? _pendingRiskChallenge;
  String? _smsBannerError;
  String? _smsBannerInfo;

  String get _safeRedirect => sanitizeLoginRedirect(widget.redirectTo);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _mobileCtrl.addListener(_onMobileTextChanged);
    Future.microtask(_fetchQrCode);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopQrTimers();
    _smsCooldownTimer?.cancel();
    _mobileCtrl.removeListener(_onMobileTextChanged);
    _mobileCtrl.dispose();
    _smsCodeCtrl.dispose();
    _mobileFocus.dispose();
    _smsCodeFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppForeground = true;
      if (_tabIndex == 0) {
        _syncQrRemainingFromClock();
        if (_qrPayload != null &&
            _qrStatus != QrLoginPollStatus.expired &&
            _qrStatus != QrLoginPollStatus.cancelled &&
            _qrStatus != QrLoginPollStatus.confirmed) {
          _startQrTimers(_qrPayload!.qrKey, pollImmediately: true);
        }
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      _isAppForeground = false;
      _stopQrTimers();
    }
  }

  void _onMobileTextChanged() {
    if (_smsBannerError != null && mounted) {
      setState(() => _smsBannerError = null);
    }
  }

  void _cycleThemeMode() {
    final current = ref.read(preferencesProvider).uiThemeMode;
    final next = switch (current) {
      UiThemeMode.system => UiThemeMode.light,
      UiThemeMode.light => UiThemeMode.dark,
      UiThemeMode.dark => UiThemeMode.system,
    };
    HapticFeedback.selectionClick();
    ref.read(preferencesProvider.notifier).setUiThemeMode(next);
  }

  IconData _themeIcon(UiThemeMode mode) => switch (mode) {
        UiThemeMode.system => CupertinoIcons.circle_lefthalf_fill,
        UiThemeMode.light => CupertinoIcons.sun_max_fill,
        UiThemeMode.dark => CupertinoIcons.moon_fill,
      };

  void _switchTab(int next) {
    if (next == _tabIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _tabIndex = next);
    if (next == 0) {
      _syncQrRemainingFromClock();
      final needsRefresh = _qrPayload == null ||
          _qrStatus == QrLoginPollStatus.expired ||
          _qrStatus == QrLoginPollStatus.cancelled ||
          _qrRemainingSecs <= 0;
      if (needsRefresh) {
        _fetchQrCode();
      } else if (_qrStatus != QrLoginPollStatus.confirmed && _isAppForeground) {
        _startQrTimers(_qrPayload!.qrKey, pollImmediately: true);
      }
    } else {
      _stopQrTimers();
    }
  }

  void _stopQrTimers() {
    _qrCountdownTimer?.cancel();
    _qrCountdownTimer = null;
    _qrPollTimer?.cancel();
    _qrPollTimer = null;
  }

  void _syncQrRemainingFromClock() {
    final expiresAt = _qrExpiresAt;
    if (expiresAt == null || !mounted) return;
    final remaining = expiresAt.difference(DateTime.now()).inSeconds;
    if (remaining <= 0) {
      _stopQrTimers();
      setState(() {
        _qrRemainingSecs = 0;
        if (_qrStatus != QrLoginPollStatus.confirmed) {
          _qrStatus = QrLoginPollStatus.expired;
          _qrTerminalMessage = '二维码已过期，点击刷新';
        }
      });
    } else if (remaining != _qrRemainingSecs) {
      setState(() => _qrRemainingSecs = remaining);
    }
  }

  Future<void> _fetchQrCode() async {
    _stopQrTimers();
    final gen = ++_qrGeneration;
    if (mounted) {
      setState(() {
        _qrLoading = true;
        _qrTerminalMessage = null;
        _qrStatus = QrLoginPollStatus.waiting;
        _consecutivePollErrors = 0;
      });
    }

    try {
      final payload = await ref.read(qingMeiApiProvider).authFetchQr();
      if (!mounted || gen != _qrGeneration) return;
      final expires = payload.expiresInSecs > 0 ? payload.expiresInSecs : 120;
      setState(() {
        _qrPayload = payload;
        _qrTotalSecs = expires;
        _qrRemainingSecs = expires;
        _qrExpiresAt = DateTime.now().add(Duration(seconds: expires));
        _qrLoading = false;
        _qrStatus = QrLoginPollStatus.waiting;
        _qrTerminalMessage = null;
        _consecutivePollErrors = 0;
      });
      if (_tabIndex == 0 && _isAppForeground) {
        _startQrTimers(payload.qrKey);
      }
    } catch (e) {
      if (!mounted || gen != _qrGeneration) return;
      setState(() {
        _qrLoading = false;
        _qrStatus = QrLoginPollStatus.expired;
        _qrTerminalMessage = e is ApiErrorDto ? e.message : '获取二维码失败：$e';
      });
    }
  }

  void _startQrTimers(String qrKey, {bool pollImmediately = false}) {
    _stopQrTimers();
    final gen = _qrGeneration;

    _qrCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || gen != _qrGeneration) {
        timer.cancel();
        return;
      }
      _syncQrRemainingFromClock();
    });

    _qrPollTimer = Timer.periodic(_qrPollInterval, (_) {
      _pollQrStatus(qrKey, gen);
    });

    if (pollImmediately) {
      Future.microtask(() => _pollQrStatus(qrKey, gen));
    }
  }

  Future<void> _pollQrStatus(String qrKey, int gen) async {
    if (_isPollingRequest || !mounted || gen != _qrGeneration) return;
    if (!_isAppForeground || _tabIndex != 0) return;
    if (_qrStatus == QrLoginPollStatus.expired ||
        _qrStatus == QrLoginPollStatus.cancelled ||
        _qrStatus == QrLoginPollStatus.confirmed) {
      return;
    }

    _isPollingRequest = true;
    try {
      final result = await ref.read(qingMeiApiProvider).authPollQr(qrKey);
      if (!mounted || gen != _qrGeneration) return;

      _consecutivePollErrors = 0;

      if (result.status == QrLoginPollStatus.confirmed) {
        _stopQrTimers();
        setState(() {
          _qrStatus = QrLoginPollStatus.confirmed;
          _qrTerminalMessage = null;
        });
        await _completeLogin(result.session, successMessage: '登录成功');
      } else if (result.status == QrLoginPollStatus.expired) {
        _stopQrTimers();
        setState(() {
          _qrStatus = QrLoginPollStatus.expired;
          _qrRemainingSecs = 0;
          _qrTerminalMessage = result.message ?? '二维码已过期，点击刷新';
        });
      } else if (result.status == QrLoginPollStatus.cancelled) {
        _stopQrTimers();
        setState(() {
          _qrStatus = QrLoginPollStatus.cancelled;
          _qrTerminalMessage = result.message ?? '已取消登录，请刷新重试';
        });
      } else {
        setState(() {
          _qrStatus = result.status;
          _qrTerminalMessage = null;
        });
      }
    } catch (_) {
      if (!mounted || gen != _qrGeneration) return;
      setState(() => _consecutivePollErrors += 1);
    } finally {
      _isPollingRequest = false;
    }
  }

  Future<void> _completeLogin(
    AuthSessionInfo? session, {
    required String successMessage,
  }) async {
    await ref.read(sessionProvider.notifier).completeLogin(session);
    if (!mounted) return;
    TextInput.finishAutofillContext(shouldSave: true);
    showCupertinoToast(context, successMessage);
    context.go(_safeRedirect);
  }

  Future<void> _copyQrLink() async {
    final content = _qrPayload?.qrContent ?? '';
    if (content.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    showCupertinoToast(context, '已复制扫码链接');
  }

  Future<void> _sendSmsCode({String? captchaVerifyParam}) async {
    final mobile = normalizeZhumaMobile(_mobileCtrl.text);
    if (mobile != _mobileCtrl.text) {
      _mobileCtrl.value = TextEditingValue(
        text: mobile,
        selection: TextSelection.collapsed(offset: mobile.length),
      );
    }

    if (!RegExp(r'^1\d{10}$').hasMatch(mobile)) {
      setState(() {
        _smsBannerError = '请输入 11 位手机号';
        _smsBannerInfo = null;
      });
      _mobileFocus.requestFocus();
      return;
    }

    setState(() {
      _sendingSms = true;
      _smsBannerError = null;
      _smsBannerInfo = null;
    });

    try {
      final res = await ref.read(qingMeiApiProvider).authSendSms(
            mobile,
            captchaVerifyParam: captchaVerifyParam,
          );
      if (!mounted) return;

      if (res.riskControlRequired) {
        setState(() {
          _pendingRiskChallenge = res;
          _sendingSms = false;
        });
        await _launchCaptchaAndResend(
          region: res.captchaRegion ?? 'cn',
          sceneId: res.captchaSceneId ?? '134iaoa7',
          prefix: res.captchaPrefix ?? 'tc2dox',
          scriptUrl: res.captchaUrl,
          hintMessage: res.message,
        );
        return;
      }

      if (res.success) {
        setState(() {
          _pendingRiskChallenge = null;
          _smsBannerError = null;
          _smsBannerInfo = res.message ?? '验证码已发送';
          _smsCooldownSecs = 60;
        });
        _startSmsCooldown();
        _smsCodeFocus.requestFocus();
        showCupertinoToast(context, res.message ?? '验证码已发送');
      } else {
        final msg = res.message ?? '发送失败，请稍后重试';
        setState(() => _smsBannerError = msg);
        showCupertinoToast(context, msg, isError: true);
      }
    } catch (e) {
      if (!mounted) return;
      if (e is ApiErrorDto && e.riskControlRequired) {
        final challenge = SmsLoginResult(
          success: false,
          riskControlRequired: true,
          captchaRegion: e.captchaRegion ?? 'cn',
          captchaSceneId: e.captchaSceneId ?? '134iaoa7',
          captchaPrefix: e.captchaPrefix ?? 'tc2dox',
          captchaUrl: e.captchaUrl,
          message: e.message,
        );
        setState(() {
          _pendingRiskChallenge = challenge;
          _sendingSms = false;
        });
        await _launchCaptchaAndResend(
          region: challenge.captchaRegion ?? 'cn',
          sceneId: challenge.captchaSceneId ?? '134iaoa7',
          prefix: challenge.captchaPrefix ?? 'tc2dox',
          scriptUrl: challenge.captchaUrl,
          hintMessage: challenge.message,
        );
        return;
      }

      final msg = e is ApiErrorDto ? e.message : '发送失败：$e';
      setState(() => _smsBannerError = msg);
      showCupertinoToast(context, msg, isError: true);
    } finally {
      if (mounted && _sendingSms) {
        setState(() => _sendingSms = false);
      }
    }
  }

  Future<void> _launchCaptchaAndResend({
    required String region,
    required String sceneId,
    required String prefix,
    String? scriptUrl,
    String? hintMessage,
  }) async {
    final verifiedParam = await widget.captchaDialogLauncher(
      context,
      region: region,
      sceneId: sceneId,
      prefix: prefix,
      scriptUrl: scriptUrl,
      hintMessage: hintMessage,
    );
    if (!mounted) return;

    if (verifiedParam != null && verifiedParam.trim().isNotEmpty) {
      await _sendSmsCode(captchaVerifyParam: verifiedParam.trim());
    } else {
      setState(() {
        _smsBannerInfo = '已取消验证，可点击「去验证」继续，或改用扫码登录';
      });
    }
  }

  void _startSmsCooldown() {
    _smsCooldownTimer?.cancel();
    _smsCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_smsCooldownSecs <= 1) {
        timer.cancel();
        setState(() => _smsCooldownSecs = 0);
      } else {
        setState(() => _smsCooldownSecs -= 1);
      }
    });
  }

  Future<void> _submitSmsLogin() async {
    final mobile = normalizeZhumaMobile(_mobileCtrl.text);
    final code = _smsCodeCtrl.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(mobile)) {
      setState(() => _smsBannerError = '请输入 11 位手机号');
      _mobileFocus.requestFocus();
      return;
    }
    if (!RegExp(r'^\d{4,6}$').hasMatch(code)) {
      setState(() => _smsBannerError = '请输入短信验证码');
      _smsCodeFocus.requestFocus();
      return;
    }

    setState(() {
      _submittingSms = true;
      _smsBannerError = null;
    });

    try {
      final res = await ref.read(qingMeiApiProvider).authLoginSms(mobile, code);
      if (!mounted) return;
      if (res.success) {
        await _completeLogin(res.session, successMessage: '登录成功');
      } else {
        final msg = res.message ?? '登录失败，请检查验证码';
        setState(() {
          _submittingSms = false;
          _smsBannerError = msg;
        });
        showCupertinoToast(context, msg, isError: true);
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e is ApiErrorDto ? e.message : '登录失败：$e';
      setState(() {
        _submittingSms = false;
        _smsBannerError = msg;
      });
      showCupertinoToast(context, msg, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final session = ref.watch(sessionProvider);
    final uiThemeMode = ref.watch(
      preferencesProvider.select((pref) => pref.uiThemeMode),
    );
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final showWinTitleBar =
        widget.forceShowWindowsTitleBarForTest || isWindowsDesktopRuntime;
    final backLabel = _safeRedirect == '/' ? '返回首页' : '返回';

    final overlay = SystemUiOverlayStyle(
      statusBarColor: CupertinoColors.transparent,
      systemNavigationBarColor: CupertinoColors.transparent,
      statusBarIconBrightness: p.isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarIconBrightness:
          p.isDark ? Brightness.light : Brightness.dark,
    );

    final body = Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: isPhone ? 16 : 28,
          vertical: isPhone ? 20 : 32,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (session.isAuthenticated) ...[
                _buildSignedInBanner(session, p),
                const SizedBox(height: 14),
              ],
              CupertinoGroupedCard(
                radius: QingMeiCupertinoMetrics.sheetRadius,
                padding: EdgeInsets.all(isPhone ? 20 : 26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const CupertinoBrandMark(size: 46),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '登录青梅',
                                style: TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.4,
                                  color: p.label,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '使用竹马账号同步题库、课程与草稿',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: p.secondaryLabel,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    CupertinoSlidingSegmentedControl<int>(
                      groupValue: _tabIndex,
                      children: const {
                        0: Padding(
                          padding: EdgeInsets.symmetric(vertical: 7),
                          child: Text(
                            '扫码登录',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        1: Padding(
                          padding: EdgeInsets.symmetric(vertical: 7),
                          child: Text(
                            '手机验证码登录',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      },
                      onValueChanged: (v) {
                        if (v != null) _switchTab(v);
                      },
                    ),
                    const SizedBox(height: 22),
                    _tabIndex == 0 ? _buildQrSection(p) : _buildSmsSection(p),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '登录状态仅保存在本机，未同步的离线刷题草稿会自动保留',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: p.tertiaryLabel,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (showWinTitleBar) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlay,
        child: CupertinoPageScaffold(
          backgroundColor: p.groupedBg,
          child: Column(
            children: [
              CupertinoWindowTitleBar(
                forceShowForTest: widget.forceShowWindowsTitleBarForTest,
                leading: CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(32, 32),
                  onPressed: () => context.go(_safeRedirect),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(CupertinoIcons.back, size: 18, color: p.accent),
                      const SizedBox(width: 2),
                      Text(
                        backLabel,
                        style: TextStyle(fontSize: 14, color: p.accent),
                      ),
                    ],
                  ),
                ),
                center: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CupertinoBrandMark(size: 20, showLabel: true),
                    const SizedBox(width: 6),
                    Text(
                      '· 登录',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: p.secondaryLabel,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
                trailing: [
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(30, 30),
                    onPressed: _cycleThemeMode,
                    child: Icon(
                      _themeIcon(uiThemeMode),
                      size: 17,
                      color: p.secondaryLabel,
                    ),
                  ),
                ],
              ),
              Expanded(child: body),
            ],
          ),
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: CupertinoPageScaffold(
        backgroundColor: p.groupedBg,
        navigationBar: CupertinoNavigationBar(
          backgroundColor: p.barBg,
          border: Border(
            bottom: BorderSide(
              color: p.separator,
              width: QingMeiCupertinoMetrics.hairline,
            ),
          ),
          leading: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(32, 32),
            onPressed: () => context.go(_safeRedirect),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(CupertinoIcons.back, size: 22, color: p.accent),
                Text(
                  backLabel,
                  style: TextStyle(fontSize: 15, color: p.accent),
                ),
              ],
            ),
          ),
          middle: const Text('登录'),
          trailing: CupertinoButton(
            padding: const EdgeInsets.only(left: 4),
            minimumSize: const Size(28, 28),
            onPressed: _cycleThemeMode,
            child: Icon(
              _themeIcon(uiThemeMode),
              size: 18,
              color: p.accent,
            ),
          ),
        ),
        child: SafeArea(child: body),
      ),
    );
  }

  Widget _buildSignedInBanner(
    AuthSessionInfo session,
    QingMeiCupertinoPalette p,
  ) {
    final displayName = session.nickname?.isNotEmpty == true
        ? session.nickname!
        : (session.maskedPhone?.isNotEmpty == true
            ? session.maskedPhone!
            : '当前账号');
    return CupertinoGroupedCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: p.successTint,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              CupertinoIcons.checkmark_shield_fill,
              size: 17,
              color: p.success,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '当前已登录：$displayName',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: p.label,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          const SizedBox(width: 8),
          CupertinoButton.tinted(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            minimumSize: Size.zero,
            onPressed: () => context.go(_safeRedirect),
            child: const Text(
              '继续使用',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQrSection(QingMeiCupertinoPalette p) {
    final isExpiredOrCancelled = _qrStatus == QrLoginPollStatus.expired ||
        _qrStatus == QrLoginPollStatus.cancelled;
    final isScanned = _qrStatus == QrLoginPollStatus.scanned;
    final isNetworkDegraded =
        !isExpiredOrCancelled && !isScanned && _consecutivePollErrors >= 2;
    final progress = _qrTotalSecs > 0
        ? (_qrRemainingSecs / _qrTotalSecs).clamp(0.0, 1.0)
        : 0.0;

    final statusColor = isExpiredOrCancelled
        ? p.destructive
        : isScanned
            ? p.success
            : isNetworkDegraded
                ? p.warning
                : p.accent;

    final statusText = _qrTerminalMessage ??
        (isScanned
            ? '已扫码，请在竹马 App 内确认登录'
            : isNetworkDegraded
                ? '网络重连中…（剩余 $_qrRemainingSecs 秒）'
                : '二维码有效期还剩 $_qrRemainingSecs 秒');

    return Column(
      children: [
        GestureDetector(
          onTap: isExpiredOrCancelled ? _fetchQrCode : null,
          child: Container(
            width: 214,
            height: 214,
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: CupertinoColors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isScanned ? p.success : p.separator,
                width: isScanned ? 1.5 : QingMeiCupertinoMetrics.hairline,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (_qrLoading)
                  const CupertinoActivityIndicator(radius: 13)
                else if (_qrPayload != null &&
                    _qrPayload!.qrContent.isNotEmpty)
                  QrImageView(
                    data: _qrPayload!.qrContent,
                    version: QrVersions.auto,
                    size: 186,
                    backgroundColor: CupertinoColors.white,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Color(0xFF111827),
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Color(0xFF1C1C1E),
                    ),
                  )
                else
                  Icon(
                    CupertinoIcons.qrcode,
                    size: 64,
                    color: p.tertiaryLabel,
                  ),
                if (!_qrLoading && (isExpiredOrCancelled || isScanned))
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        color: CupertinoColors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            isScanned
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.refresh_circled_solid,
                            color: isScanned ? p.success : p.accent,
                            size: 36,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            isScanned
                                ? '已扫码\n请在手机端确认'
                                : (_qrStatus == QrLoginPollStatus.cancelled
                                    ? '已取消登录'
                                    : '二维码已过期'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1C1C1E),
                              decoration: TextDecoration.none,
                            ),
                          ),
                          if (isExpiredOrCancelled) ...[
                            const SizedBox(height: 10),
                            CupertinoButton.tinted(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              onPressed: _fetchQrCode,
                              child: const Text(
                                '刷新二维码',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: 214,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: SizedBox(
              height: 3.5,
              child: Stack(
                children: [
                  Container(color: p.tertiaryFill),
                  FractionallySizedBox(
                    widthFactor:
                        _qrLoading || isExpiredOrCancelled ? 0.0 : progress,
                    child: Container(color: statusColor),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                statusText,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: isExpiredOrCancelled ? p.destructive : p.label,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '打开竹马法考 / 众合 App，使用「扫一扫」完成授权',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            color: p.secondaryLabel,
            decoration: TextDecoration.none,
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: CupertinoButton.tinted(
                padding: const EdgeInsets.symmetric(vertical: 10),
                minimumSize: Size.zero,
                borderRadius: BorderRadius.circular(
                  QingMeiCupertinoMetrics.controlRadius,
                ),
                onPressed: _qrLoading ? null : _fetchQrCode,
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(CupertinoIcons.refresh, size: 15),
                    SizedBox(width: 5),
                    Text(
                      '刷新',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: CupertinoButton.tinted(
                padding: const EdgeInsets.symmetric(vertical: 10),
                minimumSize: Size.zero,
                borderRadius: BorderRadius.circular(
                  QingMeiCupertinoMetrics.controlRadius,
                ),
                onPressed:
                    (_qrLoading || _qrPayload == null) ? null : _copyQrLink,
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(CupertinoIcons.doc_on_doc, size: 15),
                    SizedBox(width: 5),
                    Text(
                      '复制链接',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSmsSection(QingMeiCupertinoPalette p) {
    final canSend = !_sendingSms && _smsCooldownSecs == 0;
    final fieldDecoration = BoxDecoration(
      color: p.groupedBg,
      borderRadius: BorderRadius.circular(
        QingMeiCupertinoMetrics.controlRadius,
      ),
      border: Border.all(
        color: p.separator.withValues(alpha: p.isDark ? 0.55 : 0.45),
        width: QingMeiCupertinoMetrics.hairline,
      ),
    );

    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 44,
            child: CupertinoTextField(
              controller: _mobileCtrl,
              focusNode: _mobileFocus,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.telephoneNumber],
              clearButtonMode: OverlayVisibilityMode.editing,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\d\s\-+]')),
                LengthLimitingTextInputFormatter(17),
              ],
              prefix: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Icon(
                  CupertinoIcons.phone,
                  size: 17,
                  color: p.secondaryLabel,
                ),
              ),
              placeholder: '请输入 11 位手机号',
              placeholderStyle: TextStyle(
                fontSize: 14.5,
                color: p.tertiaryLabel,
              ),
              style: TextStyle(fontSize: 14.5, color: p.label),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: fieldDecoration,
              onSubmitted: (_) {
                final normalized = normalizeZhumaMobile(_mobileCtrl.text);
                if (canSend && RegExp(r'^1\d{10}$').hasMatch(normalized)) {
                  _sendSmsCode();
                } else {
                  _smsCodeFocus.requestFocus();
                }
              },
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: CupertinoTextField(
                    controller: _smsCodeCtrl,
                    focusNode: _smsCodeFocus,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    prefix: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Icon(
                        CupertinoIcons.lock,
                        size: 17,
                        color: p.secondaryLabel,
                      ),
                    ),
                    placeholder: '短信验证码',
                    placeholderStyle: TextStyle(
                      fontSize: 14.5,
                      color: p.tertiaryLabel,
                    ),
                    style: TextStyle(fontSize: 14.5, color: p.label),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    decoration: fieldDecoration,
                    onSubmitted: (_) => _submitSmsLogin(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 44,
                child: CupertinoButton.tinted(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(106, 44),
                  borderRadius: BorderRadius.circular(
                    QingMeiCupertinoMetrics.controlRadius,
                  ),
                  onPressed: canSend ? () => _sendSmsCode() : null,
                  child: _sendingSms
                      ? const CupertinoActivityIndicator(radius: 8)
                      : Text(
                          _smsCooldownSecs > 0
                              ? '${_smsCooldownSecs}s 重发'
                              : '获取验证码',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                ),
              ),
            ],
          ),
          if (_pendingRiskChallenge != null) ...[
            const SizedBox(height: 12),
            _buildCalloutBanner(
              p: p,
              icon: CupertinoIcons.shield_lefthalf_fill,
              tint: p.warningTint,
              iconColor: p.warning,
              text: '需要完成安全校验后发送验证码',
              trailing: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                onPressed: _sendingSms
                    ? null
                    : () {
                        final c = _pendingRiskChallenge!;
                        _launchCaptchaAndResend(
                          region: c.captchaRegion ?? 'cn',
                          sceneId: c.captchaSceneId ?? '134iaoa7',
                          prefix: c.captchaPrefix ?? 'tc2dox',
                          scriptUrl: c.captchaUrl,
                          hintMessage: c.message,
                        );
                      },
                child: const Text(
                  '去验证',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
          if (_smsBannerError != null) ...[
            const SizedBox(height: 12),
            _buildCalloutBanner(
              p: p,
              icon: CupertinoIcons.exclamationmark_circle_fill,
              tint: p.destructiveTint,
              iconColor: p.destructive,
              text: _smsBannerError!,
              textColor: p.destructive,
            ),
          ] else if (_smsBannerInfo != null) ...[
            const SizedBox(height: 12),
            _buildCalloutBanner(
              p: p,
              icon: CupertinoIcons.checkmark_circle_fill,
              tint: p.successTint,
              iconColor: p.success,
              text: _smsBannerInfo!,
            ),
          ],
          const SizedBox(height: 18),
          CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(vertical: 12),
            borderRadius: BorderRadius.circular(
              QingMeiCupertinoMetrics.controlRadius,
            ),
            onPressed: _submittingSms ? null : _submitSmsLogin,
            child: _submittingSms
                ? const CupertinoActivityIndicator(color: CupertinoColors.white)
                : const Text(
                    '登录',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildCalloutBanner({
    required QingMeiCupertinoPalette p,
    required IconData icon,
    required Color tint,
    required Color iconColor,
    required String text,
    Color? textColor,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(
          QingMeiCupertinoMetrics.controlRadius,
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: textColor ?? p.label,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
