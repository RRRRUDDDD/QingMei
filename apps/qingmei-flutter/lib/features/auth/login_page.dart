import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/qingmei_brand_icon.dart';
import '../../widgets/state_views.dart';
import '../../widgets/window_titlebar.dart';
import 'aliyun_captcha_dialog.dart';

typedef CaptchaDialogLauncher = Future<String?> Function(
  BuildContext context, {
  required String region,
  required String sceneId,
  required String prefix,
  String? scriptUrl,
  String? hintMessage,
});

/// Strips spaces, hyphens, and optional `+86` / `86` prefix from pasted phone numbers.
String normalizeZhumaMobile(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'[\s\-+]'), '');
  if (cleaned.length == 13 && cleaned.startsWith('86')) {
    return cleaned.substring(2);
  }
  return cleaned;
}

/// Validates that a post-login redirect target is an in-app route (never an external URL).
String sanitizeLoginRedirect(String? raw) {
  final value = raw?.trim() ?? '';
  if (value.isEmpty ||
      !value.startsWith('/') ||
      value.startsWith('//') ||
      value.startsWith('/login')) {
    return '/';
  }
  return value;
}

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({
    super.key,
    this.redirectTo,
    this.captchaDialogLauncher = showAliyunCaptchaDialog,
  });

  final String? redirectTo;
  final CaptchaDialogLauncher captchaDialogLauncher;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _qrPollInterval = Duration(milliseconds: 1500);

  late final TabController _tabController;

  // QR Login state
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

  // SMS Login state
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
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(_onTabChanged);
    _mobileCtrl.addListener(_onMobileTextChanged);
    Future.microtask(_fetchQrCode);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopQrTimers();
    _smsCooldownTimer?.cancel();
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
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
      if (_tabController.index == 0) {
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

  void _onTabChanged() {
    if (_tabController.indexIsChanging) return;
    if (_tabController.index == 0) {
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
      // Pause QR polling while user is on the SMS tab to avoid unnecessary network traffic.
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
          _qrTerminalMessage = '二维码已过期，请点击刷新重新获取';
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
      if (_tabController.index == 0 && _isAppForeground) {
        _startQrTimers(payload.qrKey);
      }
    } catch (e) {
      if (!mounted || gen != _qrGeneration) return;
      setState(() {
        _qrLoading = false;
        _qrStatus = QrLoginPollStatus.expired;
        _qrTerminalMessage = e is ApiErrorDto ? e.message : '获取登录二维码失败：$e';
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
    if (!_isAppForeground || _tabController.index != 0) return;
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
        await _completeLogin(result.session, successMessage: '扫码登录成功，欢迎回来');
      } else if (result.status == QrLoginPollStatus.expired) {
        _stopQrTimers();
        setState(() {
          _qrStatus = QrLoginPollStatus.expired;
          _qrRemainingSecs = 0;
          _qrTerminalMessage = result.message ?? '二维码已过期，请点击刷新';
        });
      } else if (result.status == QrLoginPollStatus.cancelled) {
        _stopQrTimers();
        setState(() {
          _qrStatus = QrLoginPollStatus.cancelled;
          _qrTerminalMessage = result.message ?? '您已在手机端取消登录，请刷新重试';
        });
      } else {
        // Keep countdown visible on `waiting` (do NOT overwrite with raw `30028` message).
        setState(() {
          _qrStatus = result.status;
          _qrTerminalMessage = null;
        });
      }
    } catch (_) {
      if (!mounted || gen != _qrGeneration) return;
      setState(() {
        _consecutivePollErrors += 1;
      });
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
    showQingMeiSnackBar(context, successMessage);
    context.go(_safeRedirect);
  }

  Future<void> _copyQrLink() async {
    final content = _qrPayload?.qrContent ?? '';
    if (content.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    showQingMeiSnackBar(context, '已复制扫码登录链接');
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
        _smsBannerError = '请输入有效的 11 位中国大陆手机号';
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
          _smsBannerInfo = res.message ?? '短信验证码已发送，请注意查收';
          _smsCooldownSecs = 60;
        });
        _startSmsCooldown();
        _smsCodeFocus.requestFocus();
        showQingMeiSnackBar(context, res.message ?? '短信验证码已发送，请注意查收');
      } else {
        final msg = res.message ?? '发送验证码失败，请稍后重试';
        setState(() => _smsBannerError = msg);
        showQingMeiSnackBar(context, msg, isError: true);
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

      final msg = e is ApiErrorDto ? e.message : '发送验证码失败：$e';
      setState(() => _smsBannerError = msg);
      showQingMeiSnackBar(context, msg, isError: true);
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
        _smsBannerInfo = '已取消安全校验，可点击「完成安全校验」继续，或改用免校验的 App 扫码登录。';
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
      setState(() => _smsBannerError = '请输入有效的 11 位中国大陆手机号');
      _mobileFocus.requestFocus();
      return;
    }
    if (!RegExp(r'^\d{4,6}$').hasMatch(code)) {
      setState(() => _smsBannerError = '请输入 4~6 位数字短信验证码');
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
        await _completeLogin(res.session, successMessage: '登录成功，已同步账号数据');
      } else {
        final msg = res.message ?? '验证码错误或已失效';
        setState(() => _smsBannerError = msg);
        showQingMeiSnackBar(context, msg, isError: true);
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e is ApiErrorDto ? e.message : '登录失败：$e';
      setState(() => _smsBannerError = msg);
      showQingMeiSnackBar(context, msg, isError: true);
    } finally {
      if (mounted) setState(() => _submittingSms = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final session = ref.watch(sessionProvider);
    final width = MediaQuery.sizeOf(context).width;
    final isDualCabin = QingMeiBreakpoints.supportsMasterDetail(width);
    final isPhone = QingMeiBreakpoints.isPhone(width);

    return Scaffold(
      backgroundColor: ext.canvas,
      body: Column(
        children: [
          WindowsTitleBar(
            leading: TextButton.icon(
              onPressed: () => context.go(_safeRedirect),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: Text(_safeRedirect == '/' ? '返回首页' : '返回上页'),
            ),
            center: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const QingMeiBrandIcon(size: 20, framed: false),
                const SizedBox(width: 6),
                Text(
                  '青梅法考 · 竹马账号登录',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          if (!isWindowsDesktopRuntime)
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => context.go(_safeRedirect),
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: Text(_safeRedirect == '/' ? '返回首页' : '返回上页'),
                    ),
                    const Spacer(),
                  ],
                ),
              ),
            ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isPhone ? 16 : 28,
                  vertical: isPhone ? 12 : 24,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: isDualCabin ? 920 : 480,
                  ),
                  child: isDualCabin
                      ? Container(
                          decoration: BoxDecoration(
                            color: ext.surfacePaper,
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(color: ext.borderSubtle),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: _BrandShowcaseCabin(),
                                ),
                                VerticalDivider(width: 1, color: ext.borderSubtle),
                                Expanded(
                                  flex: 6,
                                  child: Padding(
                                    padding: const EdgeInsets.all(32),
                                    child: _buildAuthForm(session),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : Container(
                          padding: EdgeInsets.all(isPhone ? 20 : 28),
                          decoration: BoxDecoration(
                            color: ext.surfacePaper,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: ext.borderSubtle),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const QingMeiBrandIcon(
                                    size: 44,
                                    borderRadius: 13,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '青梅 QingMei',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge
                                              ?.copyWith(fontWeight: FontWeight.w800),
                                        ),
                                        Text(
                                          '竹马纯净备考端 · 法考 / 法硕同步登录',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(color: cs.onSurfaceVariant),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              _buildAuthForm(session),
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAuthForm(AuthSessionInfo session) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (session.isAuthenticated) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
            ),
            child: Row(
              children: [
                Icon(Icons.verified_user_rounded, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '当前已登录：${session.nickname ?? session.maskedPhone ?? '竹马用户'}（可直接切换账号）',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                TextButton(
                  onPressed: () => context.go(_safeRedirect),
                  child: const Text('进入工作台'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        Container(
          decoration: BoxDecoration(
            color: ext.surfaceContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.all(4),
          child: TabBar(
            controller: _tabController,
            indicatorSize: TabBarIndicatorSize.tab,
            dividerColor: Colors.transparent,
            indicator: BoxDecoration(
              color: ext.surfacePaper,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ext.borderSubtle),
            ),
            labelColor: cs.primary,
            unselectedLabelColor: cs.onSurfaceVariant,
            labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            tabs: const [
              Tab(text: 'App 扫码登录（推荐）'),
              Tab(text: '手机验证码登录'),
            ],
          ),
        ),
        const SizedBox(height: 22),
        AnimatedBuilder(
          animation: _tabController,
          builder: (context, _) {
            return _tabController.index == 0
                ? _buildQrTab(cs, ext)
                : _buildSmsTab(cs, ext);
          },
        ),
      ],
    );
  }

  Widget _buildQrTab(ColorScheme cs, QingMeiColors ext) {
    final isExpired = _qrStatus == QrLoginPollStatus.expired ||
        _qrStatus == QrLoginPollStatus.cancelled;
    final isScanned = _qrStatus == QrLoginPollStatus.scanned;
    final isNetworkDegraded = !isExpired && !isScanned && _consecutivePollErrors >= 2;
    final progress = _qrTotalSecs > 0
        ? (_qrRemainingSecs / _qrTotalSecs).clamp(0.0, 1.0)
        : 0.0;

    final statusColor = isExpired
        ? cs.error
        : isScanned
            ? ext.success
            : isNetworkDegraded
                ? ext.warning
                : cs.primary;

    final statusText = _qrTerminalMessage ??
        (isScanned
            ? '手机端已扫码，请在众合 / 竹马 App 点击确认登录'
            : isNetworkDegraded
                ? '网络波动，正在自动重连…（剩余 $_qrRemainingSecs 秒）'
                : '免短信风控校验 · 二维码有效期还剩 $_qrRemainingSecs 秒');

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: isExpired ? _fetchQrCode : null,
          child: Container(
            width: 220,
            height: 220,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isScanned ? ext.success : ext.borderSubtle,
                width: isScanned ? 2.0 : 1.5,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (_qrLoading)
                  const CircularProgressIndicator(strokeWidth: 2.5)
                else if (_qrPayload != null && _qrPayload!.qrContent.isNotEmpty)
                  QrImageView(
                    data: _qrPayload!.qrContent,
                    version: QrVersions.auto,
                    size: 188,
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Color(0xFF0B2E2A),
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Color(0xFF102421),
                    ),
                  )
                else
                  Icon(Icons.qr_code_2_rounded, size: 72, color: cs.onSurfaceVariant),
                if (!_qrLoading && (isExpired || isScanned))
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.93),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isScanned
                              ? Icons.verified_rounded
                              : Icons.refresh_rounded,
                          size: 36,
                          color: isScanned ? ext.success : cs.primary,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          isScanned
                              ? '已扫码\n请在手机上确认'
                              : (_qrStatus == QrLoginPollStatus.cancelled
                                  ? '已取消登录'
                                  : '二维码已失效'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF192221),
                          ),
                        ),
                        if (isExpired) ...[
                          const SizedBox(height: 8),
                          FilledButton.tonal(
                            onPressed: _fetchQrCode,
                            child: const Text('刷新二维码'),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: 220,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _qrLoading ? null : (isExpired ? 0.0 : progress),
              minHeight: 4,
              backgroundColor: ext.surfaceContainerHigh,
              color: statusColor,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '请使用众合教育 / 竹马 App 扫一扫登录',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                statusText,
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: isExpired ? cs.error : cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _qrLoading ? null : _fetchQrCode,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('刷新二维码'),
            ),
            OutlinedButton.icon(
              onPressed: (_qrLoading || _qrPayload == null) ? null : _copyQrLink,
              icon: const Icon(Icons.link_rounded, size: 17),
              label: const Text('复制链接'),
            ),
            TextButton.icon(
              onPressed: () => _tabController.animateTo(1),
              icon: const Icon(Icons.sms_outlined, size: 17),
              label: const Text('手机验证码'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSmsTab(ColorScheme cs, QingMeiColors ext) {
    final normalizedMobile = normalizeZhumaMobile(_mobileCtrl.text);
    final isMobileValid = RegExp(r'^1\d{10}$').hasMatch(normalizedMobile);

    return AutofillGroup(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _mobileCtrl,
            focusNode: _mobileFocus,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.telephoneNumber],
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[\d\s\-+]')),
              LengthLimitingTextInputFormatter(17),
            ],
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (_smsCooldownSecs == 0 && !_sendingSms && isMobileValid) {
                _sendSmsCode();
              } else {
                _smsCodeFocus.requestFocus();
              }
            },
            decoration: InputDecoration(
              labelText: '手机号',
              hintText: '请输入 11 位中国大陆手机号',
              prefixIcon: const Icon(Icons.phone_android_rounded),
              suffixIcon: _mobileCtrl.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空手机号',
                      onPressed: () {
                        _mobileCtrl.clear();
                        setState(() => _smsBannerError = null);
                      },
                      icon: const Icon(Icons.clear_rounded, size: 18),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _smsCodeCtrl,
                  focusNode: _smsCodeFocus,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  onSubmitted: (_) => _submitSmsLogin(),
                  decoration: const InputDecoration(
                    labelText: '短信验证码',
                    hintText: '4~6 位数字验证码',
                    prefixIcon: Icon(Icons.pin_outlined),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 50,
                child: OutlinedButton(
                  onPressed: (_sendingSms || _smsCooldownSecs > 0)
                      ? null
                      : () => _sendSmsCode(),
                  child: _sendingSms
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          _smsCooldownSecs > 0
                              ? '${_smsCooldownSecs}s 重发'
                              : '获取验证码',
                        ),
                ),
              ),
            ],
          ),
          if (_pendingRiskChallenge != null &&
              _pendingRiskChallenge!.riskControlRequired) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ext.warningContainer.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: ext.warning.withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(Icons.verified_user_outlined, size: 18, color: ext.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '需要完成阿里云 Captcha 2.0 官方人机校验后发送短信。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: _sendingSms
                        ? null
                        : () => _launchCaptchaAndResend(
                              region: _pendingRiskChallenge!.captchaRegion ?? 'cn',
                              sceneId: _pendingRiskChallenge!.captchaSceneId ?? '134iaoa7',
                              prefix: _pendingRiskChallenge!.captchaPrefix ?? 'tc2dox',
                              scriptUrl: _pendingRiskChallenge!.captchaUrl,
                              hintMessage: _pendingRiskChallenge!.message,
                            ),
                    child: const Text('安全校验'),
                  ),
                ],
              ),
            ),
          ],
          if (_smsBannerError != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.errorContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline_rounded, size: 17, color: cs.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _smsBannerError!,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: cs.onErrorContainer),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (_smsBannerInfo != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 17, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _smsBannerInfo!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _submittingSms ? null : _submitSmsLogin,
            icon: _submittingSms
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.login_rounded, size: 19),
            label: Text(_submittingSms ? '正在登录...' : '立即登录'),
          ),
          const SizedBox(height: 12),
          Text(
            '点击「获取验证码」将弹出官方阿里云安全校验，完成后自动发送短信；也可直接切换 App 扫码免校验登录。',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _BrandShowcaseCabin extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    final highlights = const [
      (
        icon: Icons.bolt_rounded,
        title: '离线 FTS5 极速法条检索',
        desc: '刷题与主观题机考中毫秒级查询法条原文',
      ),
      (
        icon: Icons.cloud_done_rounded,
        title: '离线答题草稿自动同步',
        desc: '弱网环境不丢进度，连网后静默回传云端',
      ),
      (
        icon: Icons.devices_rounded,
        title: '全端自适应机考体验',
        desc: '5 套官方机考配色 + 案例高亮 + AI 主观批改',
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            cs.primaryContainer.withValues(alpha: 0.72),
            ext.surfaceContainerLow,
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const QingMeiBrandIcon(size: 54, borderRadius: 16),
          const SizedBox(height: 20),
          Text(
            '青梅法考 · QingMei',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
          ),
          const SizedBox(height: 8),
          Text(
            '原生 Flutter × Rust 内核打造的沉浸式法考 / 法硕备考工作台',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                  height: 1.5,
                ),
          ),
          const SizedBox(height: 28),
          for (int i = 0; i < highlights.length; i++) ...[
            if (i > 0) const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: ext.surfacePaper,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: ext.borderSubtle),
                  ),
                  child: Icon(highlights[i].icon, size: 18, color: cs.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        highlights[i].title,
                        style: Theme.of(context)
                            .textTheme
                            .labelLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        highlights[i].desc,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
          const Spacer(),
          const SizedBox(height: 20),
          Text(
            '凭证仅经本机 DPAPI / AES-256-GCM 加密存储，用于与竹马官方平台同步学习进度。',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
