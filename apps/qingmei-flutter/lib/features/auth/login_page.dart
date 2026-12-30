import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../widgets/qingmei_brand_icon.dart';
import '../../widgets/state_views.dart';
import '../../widgets/window_titlebar.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // QR Login state
  QrCodePayload? _qrPayload;
  QrLoginPollStatus _qrStatus = QrLoginPollStatus.waiting;
  String? _qrMessage;
  bool _qrLoading = true;
  int _qrRemainingSecs = 120;
  Timer? _qrCountdownTimer;
  Timer? _qrPollTimer;
  bool _isPollingRequest = false;

  // SMS Login state
  final _mobileCtrl = TextEditingController();
  final _smsCodeCtrl = TextEditingController();
  final _captchaParamCtrl = TextEditingController();
  bool _sendingSms = false;
  bool _submittingSms = false;
  int _smsCooldownSecs = 0;
  Timer? _smsCooldownTimer;
  SmsLoginResult? _riskChallenge;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    Future.microtask(_fetchQrCode);
  }

  @override
  void dispose() {
    _stopQrTimers();
    _smsCooldownTimer?.cancel();
    _tabController.dispose();
    _mobileCtrl.dispose();
    _smsCodeCtrl.dispose();
    _captchaParamCtrl.dispose();
    super.dispose();
  }

  void _stopQrTimers() {
    _qrCountdownTimer?.cancel();
    _qrCountdownTimer = null;
    _qrPollTimer?.cancel();
    _qrPollTimer = null;
  }

  Future<void> _fetchQrCode() async {
    _stopQrTimers();
    if (mounted) {
      setState(() {
        _qrLoading = true;
        _qrMessage = null;
        _qrStatus = QrLoginPollStatus.waiting;
      });
    }

    try {
      final payload = await ref.read(qingMeiApiProvider).authFetchQr();
      if (!mounted) return;
      final expires = payload.expiresInSecs > 0 ? payload.expiresInSecs : 120;
      setState(() {
        _qrPayload = payload;
        _qrRemainingSecs = expires;
        _qrLoading = false;
        _qrStatus = QrLoginPollStatus.waiting;
      });
      _startQrTimers(payload.qrKey);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _qrLoading = false;
        _qrStatus = QrLoginPollStatus.expired;
        _qrMessage = e is ApiErrorDto ? e.message : '获取登录二维码失败：$e';
      });
    }
  }

  void _startQrTimers(String qrKey) {
    _stopQrTimers();
    _qrCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_qrRemainingSecs <= 1) {
        _stopQrTimers();
        setState(() {
          _qrRemainingSecs = 0;
          _qrStatus = QrLoginPollStatus.expired;
          _qrMessage = '二维码已过期，请点击刷新';
        });
      } else {
        setState(() => _qrRemainingSecs -= 1);
      }
    });

    _qrPollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _pollQrStatus(qrKey);
    });
  }

  Future<void> _pollQrStatus(String qrKey) async {
    if (_isPollingRequest || !mounted) return;
    if (_qrStatus == QrLoginPollStatus.expired ||
        _qrStatus == QrLoginPollStatus.confirmed) {
      return;
    }

    _isPollingRequest = true;
    try {
      final result = await ref.read(qingMeiApiProvider).authPollQr(qrKey);
      if (!mounted) return;

      setState(() {
        _qrStatus = result.status;
        _qrMessage = result.message;
      });

      if (result.status == QrLoginPollStatus.confirmed) {
        _stopQrTimers();
        if (result.session != null) {
          ref.read(sessionProvider.notifier).setSession(result.session!);
        } else {
          await ref.read(sessionProvider.notifier).refresh();
        }
        if (!mounted) return;
        showQingMeiSnackBar(context, '扫码登录成功，欢迎回来');
        context.go('/');
      } else if (result.status == QrLoginPollStatus.expired ||
          result.status == QrLoginPollStatus.cancelled) {
        _stopQrTimers();
      }
    } catch (_) {
      // Transient polling errors are tolerated until timeout.
    } finally {
      _isPollingRequest = false;
    }
  }

  Future<void> _sendSmsCode() async {
    final mobile = _mobileCtrl.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(mobile)) {
      showQingMeiSnackBar(context, '请输入有效的 11 位中国大陆手机号', isError: true);
      return;
    }

    setState(() => _sendingSms = true);
    try {
      final captchaParam = _captchaParamCtrl.text.trim();
      final res = await ref.read(qingMeiApiProvider).authSendSms(
            mobile,
            captchaVerifyParam: captchaParam.isEmpty ? null : captchaParam,
          );
      if (!mounted) return;

      if (res.riskControlRequired) {
        setState(() => _riskChallenge = res);
        showQingMeiSnackBar(
          context,
          res.message ?? '触发阿里云滑块安全风控，请先完成官方人机验证或使用 App 扫码登录',
          isError: true,
        );
      } else if (res.success) {
        setState(() {
          _riskChallenge = null;
          _smsCooldownSecs = 60;
        });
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
        showQingMeiSnackBar(context, res.message ?? '短信验证码已发送，请注意查收');
      } else {
        showQingMeiSnackBar(context, res.message ?? '发送验证码失败', isError: true);
      }
    } catch (e) {
      if (!mounted) return;
      if (e is ApiErrorDto && e.riskControlRequired) {
        setState(() {
          _riskChallenge = SmsLoginResult(
            success: false,
            riskControlRequired: true,
            captchaRegion: e.captchaRegion,
            captchaSceneId: e.captchaSceneId,
            captchaPrefix: e.captchaPrefix,
            captchaUrl: e.captchaUrl,
            message: e.message,
          );
        });
      }
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '发送验证码失败：$e',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _sendingSms = false);
    }
  }

  Future<void> _submitSmsLogin() async {
    final mobile = _mobileCtrl.text.trim();
    final code = _smsCodeCtrl.text.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(mobile)) {
      showQingMeiSnackBar(context, '请输入 11 位手机号', isError: true);
      return;
    }
    if (code.length < 4 || code.length > 6) {
      showQingMeiSnackBar(context, '请输入 4 或 6 位短信验证码', isError: true);
      return;
    }

    setState(() => _submittingSms = true);
    try {
      final res = await ref.read(qingMeiApiProvider).authLoginSms(mobile, code);
      if (!mounted) return;
      if (res.success) {
        if (res.session != null) {
          ref.read(sessionProvider.notifier).setSession(res.session!);
        } else {
          await ref.read(sessionProvider.notifier).refresh();
        }
        if (!mounted) return;
        showQingMeiSnackBar(context, '登录成功，已同步账号数据');
        context.go('/');
      } else {
        showQingMeiSnackBar(context, res.message ?? '验证码错误或已失效', isError: true);
      }
    } catch (e) {
      if (!mounted) return;
      showQingMeiSnackBar(
        context,
        e is ApiErrorDto ? e.message : '登录失败：$e',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _submittingSms = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isDualCabin = QingMeiBreakpoints.supportsMasterDetail(width);
    final isPhone = QingMeiBreakpoints.isPhone(width);

    return Scaffold(
      backgroundColor: ext.canvas,
      body: Column(
        children: [
          WindowsTitleBar(
            leading: TextButton.icon(
              onPressed: () => context.go('/'),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: const Text('返回首页'),
            ),
            center: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const QingMeiBrandIcon(size: 20, framed: false),
                const SizedBox(width: 6),
                Text(
                  '青梅法考 · 账号登录',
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
                      onPressed: () => context.go('/'),
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: const Text('返回首页'),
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
                                    child: _buildAuthForm(),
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
                                          '法考 · 法硕 原生跨端学习工作台',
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
                              _buildAuthForm(),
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

  Widget _buildAuthForm() {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        const SizedBox(height: 24),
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 216,
          height: 216,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: ext.borderSubtle, width: 1.5),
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
                  size: 186,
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
                    color: Colors.white.withValues(alpha: 0.92),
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
                        isScanned ? '已扫描\n请在手机上确认' : '二维码已失效',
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
        const SizedBox(height: 16),
        Text(
          '请使用众合教育 / 竹马 App 扫一扫登录',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          _qrMessage ??
              (isScanned
                  ? '手机端已扫码，等待确认登录...'
                  : '免短信风控校验 · 二维码有效期还剩 $_qrRemainingSecs 秒'),
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _qrLoading ? null : _fetchQrCode,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('刷新二维码'),
            ),
            TextButton.icon(
              onPressed: () => _tabController.animateTo(1),
              icon: const Icon(Icons.sms_outlined, size: 18),
              label: const Text('改用手机验证码'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSmsTab(ColorScheme cs, QingMeiColors ext) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _mobileCtrl,
          keyboardType: TextInputType.phone,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(11),
          ],
          decoration: const InputDecoration(
            labelText: '手机号',
            hintText: '请输入 11 位中国大陆手机号',
            prefixIcon: Icon(Icons.phone_android_rounded),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _smsCodeCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                decoration: const InputDecoration(
                  labelText: '短信验证码',
                  hintText: '4 或 6 位验证码',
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
                    : _sendSmsCode,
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
        if (_riskChallenge != null && _riskChallenge!.riskControlRequired) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ext.warningContainer.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ext.warning.withValues(alpha: 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.shield_outlined, size: 18, color: ext.warning),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '阿里云 Captcha 2.0 安全校验',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: ext.warning,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _riskChallenge!.message ??
                      '当前短信发送触发官方人机风控，请通过官方验证页面获取 captchaVerifyParam 后粘贴至下方，或切换至推荐的 App 扫码登录。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (_riskChallenge!.captchaSceneId != null ||
                    _riskChallenge!.captchaPrefix != null ||
                    _riskChallenge!.captchaRegion != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (_riskChallenge!.captchaRegion != null)
                        'Region: ${_riskChallenge!.captchaRegion}',
                      if (_riskChallenge!.captchaSceneId != null)
                        'SceneId: ${_riskChallenge!.captchaSceneId}',
                      if (_riskChallenge!.captchaPrefix != null)
                        'Prefix: ${_riskChallenge!.captchaPrefix}',
                    ].join('  |  '),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ],
                if (_riskChallenge!.captchaUrl != null &&
                    _riskChallenge!.captchaUrl!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        final uri = Uri.tryParse(_riskChallenge!.captchaUrl!);
                        if (uri != null) {
                          await launchUrl(uri, mode: LaunchMode.externalApplication);
                        }
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('打开官方验证页'),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                TextField(
                  controller: _captchaParamCtrl,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'captchaVerifyParam（官方校验参数）',
                    hintText: '完成官方人机校验后粘贴参数并重新点击获取验证码',
                    isDense: true,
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
          label: const Text('立即登录'),
        ),
        const SizedBox(height: 12),
        Text(
          '提示：推荐使用众合教育 / 竹马 App 扫码登录，更快更稳定且无需短信验证。',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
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
            '账号数据仅用于与官方学习平台同步您的题库与课程进度。',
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
