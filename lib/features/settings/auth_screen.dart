import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/api/bgm_html_parser.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/auth/native_cookie_bridge.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import '../community/chat_room_screen.dart';

const String _kBgmClassicLoginUrl = 'https://bgm.tv/login';
const String _kBgmNextLoginUrl = 'https://next.bgm.tv/login';

/// Opens the full-screen native Bangumi WebView for login (`https://bgm.tv/login`)
/// or Cloudflare verification recovery (`https://bgm.tv/pm`).
/// Returns `true` when cookies + exact browser User-Agent are synced successfully.
Future<bool> openBangumiWebVerifyPage(
  BuildContext context, {
  String initialUrl = _kBgmClassicLoginUrl,
  String? title,
}) async {
  final supported = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  if (!supported) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('当前平台暂不支持内置网页验证，请在移动设备上操作或手动粘贴 Cookie'),
        ),
      );
    return false;
  }

  final synced = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute<bool>(
      fullscreenDialog: true,
      builder: (_) => _BangumiWebLoginPage(
        initialUrl: initialUrl,
        customTitle: title,
      ),
    ),
  );
  return synced == true;
}

enum _AuthTab {
  pat('个人令牌'),
  webLogin('网页登录'),
  oauth('OAuth2');

  final String label;
  const _AuthTab(this.label);
}

enum _WebLoginDomain {
  classic('bgm.tv 主站', _kBgmClassicLoginUrl),
  next('next.bgm.tv', _kBgmNextLoginUrl);

  final String label;
  final String loginUrl;
  const _WebLoginDomain(this.label, this.loginUrl);
}

/// Clean, trustworthy 3-Tab Bangumi Account Sign-In Hub supporting:
/// 1. Personal Access Token (recommended fast connect)
/// 2. Full-Screen Native WebView One-Tap Session Sync (reads HttpOnly cookies) + manual cookie drawer
/// 3. Standard OAuth2 Authorization Flow
class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  _AuthTab _tab = _AuthTab.pat;

  // Tab 1: PAT
  final TextEditingController _tokenCtrl = TextEditingController();
  bool _obscureToken = true;

  // Tab 2: Manual Cookie Drawer
  bool _showManualCookie = false;
  final TextEditingController _cookieCtrl = TextEditingController();

  // Tab 3: OAuth2
  final TextEditingController _clientIdCtrl = TextEditingController();
  final TextEditingController _oauthTokenCtrl = TextEditingController();

  bool get _webViewSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _showManualCookie = !_webViewSupported;
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _cookieCtrl.dispose();
    _clientIdCtrl.dispose();
    _oauthTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitToken() async {
    HapticFeedback.lightImpact();
    final ok = await ref
        .read(authProvider.notifier)
        .loginWithToken(_tokenCtrl.text);
    if (!mounted) return;
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bangumi 个人令牌验证成功，已同步账号资料')),
      );
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _openWebLoginModal() async {
    HapticFeedback.lightImpact();
    if (!_webViewSupported) {
      setState(() => _showManualCookie = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前平台暂不支持内置网页登录，请使用下方手动粘贴 Cookie 模式')),
      );
      return;
    }

    final synced = await openBangumiWebVerifyPage(
      context,
      initialUrl: _kBgmClassicLoginUrl,
    );

    if (!mounted) return;
    if (synced) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('网页会话同步成功！已解锁好友私信与完整社区功能'),
          ),
        );
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _submitManualCookie() async {
    HapticFeedback.lightImpact();
    final ok = await ref
        .read(authProvider.notifier)
        .loginWithWebCookie(_cookieCtrl.text);
    if (!mounted) return;
    if (ok) {
      unawaited(
        ref
            .read(chatConversationsProvider.notifier)
            .syncFromServer(ref.read(bangumiApiProvider)),
      );
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('网页会话同步成功！已解锁好友私信与完整社区功能'),
          ),
        );
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _launchOAuthBrowser() async {
    HapticFeedback.lightImpact();
    final clientId = _clientIdCtrl.text.trim();
    if (clientId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写你的 Bangumi OAuth2 Client ID')),
      );
      return;
    }
    final uri = Uri.https('bgm.tv', '/oauth/authorize', {
      'client_id': clientId,
      'response_type': 'code',
      'redirect_uri': 'mubangumi://oauth/callback',
    });
    try {
      final launched =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未能打开外部浏览器，请稍后重试')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('打开授权页面失败：$e')),
        );
      }
    }
  }

  Future<void> _confirmLogout() async {
    HapticFeedback.mediumImpact();
    final c = KomaColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出当前 Bangumi 账号？'),
        content: const Text('退出后将清除本地加密存储的 Access Token 与网页会话，切换为访客浏览模式。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('退出登录', style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(authProvider.notifier).logout();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已安全退出 Bangumi 账号')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);

    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: SafeArea(
          child: Column(
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                child: Row(
                  children: [
                    KomaIconPill(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '接入 Bangumi 账号',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const KomaLogo(size: 28, showShadow: false),
                  ],
                ),
              ),

              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(14, 2, 14, 28),
                  children: [
                    // Connected Status Card when authenticated
                    if (auth.isAuthenticated) ...[
                      _buildConnectedCard(c, auth),
                      const SizedBox(height: 14),
                    ],

                    // 3-Tab Segmented Switcher
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.border, width: 0.7),
                      ),
                      child: Row(
                        children: _AuthTab.values.map((t) {
                          final active = t == _tab;
                          return Expanded(
                            child: KomaPressScale(
                              scaleDown: 0.97,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _tab = t);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                curve: Curves.easeOutCubic,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 9),
                                decoration: BoxDecoration(
                                  color: active
                                      ? c.surface
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(11),
                                  boxShadow: active && !c.isDark
                                      ? [
                                          BoxShadow(
                                            color: Colors.black
                                                .withValues(alpha: 0.05),
                                            blurRadius: 8,
                                            offset: const Offset(0, 2),
                                          ),
                                        ]
                                      : null,
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  t.label,
                                  style: TextStyle(
                                    fontSize: 12.8,
                                    fontWeight: active
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: active
                                        ? c.accentDeep
                                        : c.inkSecondary,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),

                    // Animated Error Banner
                    if (auth.error != null && auth.error!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: c.danger.withValues(alpha: 0.11),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: c.danger.withValues(alpha: 0.35),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              size: 16,
                              color: c.danger,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                auth.error!,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: c.danger,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),

                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: switch (_tab) {
                        _AuthTab.pat => _buildPatTab(c, auth),
                        _AuthTab.webLogin => _buildWebLoginTab(c, auth),
                        _AuthTab.oauth => _buildOAuthTab(c, auth),
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConnectedCard(KomaColors c, AuthState auth) {
    final user = auth.user;
    final hasPat = auth.accessToken != null && auth.accessToken!.isNotEmpty;
    final hasPm = auth.hasPmCookie;
    final hasNext = auth.hasNextSessionCookie;
    final patOnly = hasPat && !hasPm;

    return KomaCard(
      padding: const EdgeInsets.all(15),
      borderSide: BorderSide(color: c.mint.withValues(alpha: 0.4), width: 1.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              KomaAvatar(
                url: user?.avatar ?? '',
                name: user?.nickname ?? 'B',
                size: 48,
                showBorder: true,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user?.nickname ?? '已连接 Bangumi',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    if (user != null)
                      Text(
                        '@${user.handle}',
                        style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                      ),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      children: [
                        if (hasPat)
                          KomaTagPill(
                            label: 'Access Token ✓',
                            color: c.mint,
                            compact: true,
                          ),
                        if (hasPm)
                          KomaTagPill(
                            label: '主站私信 chii_auth ✓',
                            color: c.accentDeep,
                            compact: true,
                          ),
                        if (hasNext)
                          KomaTagPill(
                            label: 'Next 会话 ✓',
                            color: c.epBlue,
                            compact: true,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (patOnly) ...[
            const SizedBox(height: 11),
            KomaPressScale(
              scaleDown: 0.985,
              haptic: true,
              onTap: () => setState(() => _tab = _AuthTab.webLogin),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: c.accent.withValues(alpha: 0.30),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.mark_chat_unread_outlined,
                      size: 14.5,
                      color: c.accentDeep,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '提示：再完成一次网页一键登录即可解锁好友站内私信双向收发',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                          color: c.accentDeep,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: c.accentDeep,
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Divider(height: 0.7, color: c.border),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: KomaPressScale(
                  haptic: true,
                  onTap: () async {
                    await ref.read(authProvider.notifier).refreshProfile();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已刷新 Bangumi 个人资料')),
                      );
                    }
                  },
                  child: Container(
                    height: 38,
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: c.border, width: 0.7),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '刷新资料',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KomaPressScale(
                  haptic: true,
                  onTap: _confirmLogout,
                  child: Container(
                    height: 38,
                    decoration: BoxDecoration(
                      color: c.danger.withValues(alpha: 0.11),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: c.danger.withValues(alpha: 0.35),
                        width: 0.7,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '退出登录',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: c.danger,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPatTab(KomaColors c, AuthState auth) {
    return Column(
      key: const ValueKey('tab_pat'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KomaCard(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  KomaTagPill(
                    label: '推荐快速接入',
                    color: c.accentDeep,
                    compact: true,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '本地加密安全保存',
                    style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _stepRow(
                c,
                step: '1',
                text: '前往 Bangumi Next 开发者页面创建一个 Personal Access Token（建议有效期选 365 天）。',
              ),
              const SizedBox(height: 8),
              _stepRow(
                c,
                step: '2',
                text: '复制生成的令牌粘贴到下方输入框，即可立刻同步收藏、点格子进度与时光机。',
              ),
              const SizedBox(height: 12),
              KomaPressScale(
                haptic: true,
                onTap: () => launchUrl(
                  Uri.parse('https://next.bgm.tv/demo/access-token'),
                  mode: LaunchMode.externalApplication,
                ),
                child: Container(
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.epBlueSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: c.epBlue.withValues(alpha: 0.3),
                      width: 0.7,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.open_in_new_rounded,
                          size: 15, color: c.epBlue),
                      const SizedBox(width: 6),
                      Text(
                        '打开 next.bgm.tv 获取个人令牌',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: c.epBlue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        KomaCard(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Bangumi Access Token',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _tokenCtrl,
                obscureText: _obscureToken,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitToken(),
                decoration: InputDecoration(
                  hintText: '粘贴个人访问令牌...',
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.content_paste_rounded,
                          size: 18,
                          color: c.inkSecondary,
                        ),
                        tooltip: '粘贴',
                        onPressed: () async {
                          final data = await Clipboard.getData('text/plain');
                          if (data?.text != null) {
                            _tokenCtrl.text = data!.text!.trim();
                          }
                        },
                      ),
                      IconButton(
                        icon: Icon(
                          _obscureToken
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 18,
                          color: c.inkSecondary,
                        ),
                        onPressed: () =>
                            setState(() => _obscureToken = !_obscureToken),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              KomaPressScale(
                haptic: true,
                onTap: auth.isLoading ? null : _submitToken,
                child: Container(
                  height: 45,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [c.accent, c.accentDeep]),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: Alignment.center,
                  child: auth.isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          '验证并登录',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWebLoginTab(KomaColors c, AuthState auth) {
    return Column(
      key: const ValueKey('tab_web'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Editorial Web Login Hero Card
        KomaCard(
          padding: const EdgeInsets.fromLTRB(17, 17, 17, 18),
          radius: 20,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  KomaTagPill(
                    label: '独立全屏安全登录',
                    color: c.accentDeep,
                    compact: true,
                  ),
                  if (auth.hasPmCookie)
                    KomaTagPill(
                      label: '主站私信 chii_auth ✓',
                      color: c.mint,
                      compact: true,
                    ),
                  if (auth.hasNextSessionCookie)
                    KomaTagPill(
                      label: 'Next 会话 ✓',
                      color: c.epBlue,
                      compact: true,
                    ),
                ],
              ),
              const SizedBox(height: 13),
              Text(
                '同步 Bangumi 完整网页会话',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                '在原生全屏窗口中登录 bgm.tv，MuBangumi 会自动通过系统级安全通道提取完整 Cookie（含 HttpOnly 主站私信凭证），无需手动抓包。',
                style: TextStyle(
                  fontSize: 12.6,
                  height: 1.5,
                  color: c.inkSecondary,
                ),
              ),
              const SizedBox(height: 15),
              _webFeatureRow(
                c,
                icon: Icons.mark_chat_read_outlined,
                tint: c.accentDeep,
                tintBg: c.accentSoft,
                title: '好友站内私信收发',
                subtitle: '完整读取主站 chii_auth 凭证，解锁班友真实私信记录拉取与即时回复',
              ),
              const SizedBox(height: 11),
              _webFeatureRow(
                c,
                icon: Icons.auto_awesome_outlined,
                tint: c.epBlue,
                tintBg: c.epBlueSoft,
                title: '超展开 / 小组 / 时光机同步',
                subtitle: '支持一键切换同步 next.bgm.tv 会话，畅享小组讨论与完整社区互动',
              ),
              const SizedBox(height: 16),
              Divider(height: 0.7, color: c.border),
              const SizedBox(height: 14),

              // Primary Glowing Bangumi Sakura Button
              KomaPressScale(
                haptic: true,
                onTap: auth.isLoading ? null : _openWebLoginModal,
                child: Container(
                  height: 49,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [c.accent, c.accentDeep],
                    ),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: c.accent
                            .withValues(alpha: c.isDark ? 0.28 : 0.34),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.language_rounded,
                        size: 18,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        '打开 Bangumi 网页一键登录（推荐）',
                        style: TextStyle(
                          fontSize: 13.8,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 13,
                    color: c.inkMuted,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '凭证仅加密保存在你的设备本地，不经过任何第三方服务器',
                    style: TextStyle(fontSize: 11, color: c.inkMuted),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Secondary Collapsible Manual Cookie Drawer
        KomaCard(
          padding: EdgeInsets.zero,
          radius: 17,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(17),
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _showManualCookie = !_showManualCookie);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 13.5,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: c.border, width: 0.7),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.code_rounded,
                          size: 15.5,
                          color: c.inkSecondary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '手动粘贴 Cookie（高级模式）',
                              style: TextStyle(
                                fontSize: 13.2,
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                            Text(
                              '适合桌面调试或已从浏览器提取请求头的进阶用户',
                              style: TextStyle(
                                fontSize: 11,
                                color: c.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      AnimatedRotation(
                        turns: _showManualCookie ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: c.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedCrossFade(
                duration: const Duration(milliseconds: 240),
                sizeCurve: Curves.easeOutCubic,
                crossFadeState: _showManualCookie
                    ? CrossFadeState.showSecond
                    : CrossFadeState.showFirst,
                firstChild: const SizedBox.shrink(),
                secondChild: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 0, 15, 15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(height: 0.7, color: c.border),
                      const SizedBox(height: 12),
                      Text(
                        '在浏览器登录 bgm.tv 或 next.bgm.tv 后，复制请求头中的 Cookie 字符串粘贴到下方：',
                        style: TextStyle(
                          fontSize: 11.8,
                          height: 1.45,
                          color: c.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _cookieCtrl,
                        maxLines: 3,
                        style: const TextStyle(fontSize: 12.8),
                        decoration: InputDecoration(
                          hintText:
                              'chii_auth=...; chii_sid=...; chiiNextSessionID=...',
                          suffixIcon: IconButton(
                            icon: Icon(
                              Icons.content_paste_rounded,
                              size: 18,
                              color: c.inkSecondary,
                            ),
                            tooltip: '粘贴 Cookie',
                            onPressed: () async {
                              final data =
                                  await Clipboard.getData('text/plain');
                              if (data?.text != null) {
                                _cookieCtrl.text = data!.text!.trim();
                              }
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      KomaPressScale(
                        haptic: true,
                        onTap: auth.isLoading ? null : _submitManualCookie,
                        child: Container(
                          height: 42,
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: c.accent.withValues(alpha: 0.45),
                              width: 0.9,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: auth.isLoading
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.accentDeep,
                                  ),
                                )
                              : Text(
                                  '保存并同步网页会话',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: c.accentDeep,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _webFeatureRow(
    KomaColors c, {
    required IconData icon,
    required Color tint,
    required Color tintBg,
    required String title,
    required String subtitle,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: tintBg,
            borderRadius: BorderRadius.circular(11),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 17.5, color: tint),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.8,
                  height: 1.42,
                  color: c.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOAuthTab(KomaColors c, AuthState auth) {
    return KomaCard(
      key: const ValueKey('tab_oauth'),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              KomaTagPill(
                label: 'OAuth2 标准协议',
                color: c.mint,
                compact: true,
              ),
              const SizedBox(width: 8),
              Text(
                '进阶开发者接入',
                style: TextStyle(fontSize: 11.5, color: c.inkMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Bangumi 官方支持标准 OAuth2 授权流程。授权端为 https://bgm.tv/oauth/authorize，回调 URI 为 mubangumi://oauth/callback。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _clientIdCtrl,
            decoration: const InputDecoration(
              labelText: 'App ID (client_id)',
              hintText: '输入你的 Bangumi 开发者 App ID',
            ),
          ),
          const SizedBox(height: 12),
          KomaPressScale(
            haptic: true,
            onTap: _launchOAuthBrowser,
            child: Container(
              height: 43,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [c.accent, c.accentDeep]),
                borderRadius: BorderRadius.circular(999),
              ),
              alignment: Alignment.center,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.open_in_browser_rounded,
                      size: 16, color: Colors.white),
                  SizedBox(width: 6),
                  Text(
                    '前往浏览器完成 OAuth2 授权',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Divider(height: 0.7, color: c.border),
          const SizedBox(height: 12),
          Text(
            '已换取 Access Token？可直接在此导入：',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: c.inkSecondary,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _oauthTokenCtrl,
            decoration: const InputDecoration(
              hintText: '粘贴 OAuth2 返回的 access_token...',
            ),
          ),
          const SizedBox(height: 10),
          KomaPressScale(
            haptic: true,
            onTap: () async {
              final ok = await ref
                  .read(authProvider.notifier)
                  .loginWithToken(_oauthTokenCtrl.text);
              if (ok && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('OAuth2 令牌导入成功')),
                );
                Navigator.of(context).maybePop();
              }
            },
            child: Container(
              height: 40,
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: c.border, width: 0.8),
              ),
              alignment: Alignment.center,
              child: Text(
                '使用该 OAuth2 令牌登录',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepRow(KomaColors c, {required String step, required String text}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: c.accentSoft,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            step,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: c.accentDeep,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.2,
              color: c.inkSecondary,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}

const String _kBrowserStateProbeJs = r'''
(function () {
  try {
    var selectors = ['#headerNeue2', '#badgeUserPanel', '#dock'];
    var parts = [];
    for (var i = 0; i < selectors.length; i++) {
      var el = document.querySelector(selectors[i]);
      if (el) parts.push(el.outerHTML);
    }
    var title = document.title || '';
    var isChallenge = !!(
      document.querySelector('#challenge-form, #cf-challenge-running, #cf-challenge-error') ||
      /just a moment|checking your browser|attention required/i.test(title)
    );
    return JSON.stringify({
      ua: navigator.userAgent || '',
      chromeHtml: parts.join('\n'),
      isChallenge: isChallenge,
      title: title,
      href: location.href || ''
    });
  } catch (e) {
    return JSON.stringify({
      ua: '',
      chromeHtml: '',
      isChallenge: false,
      title: '',
      href: ''
    });
  }
})();
''';

/// Dedicated full-screen native WebView login & Cloudflare verification modal
/// for Bangumi (`bgm.tv` & `next.bgm.tv`).
/// Uses `NativeCookieBridge` to extract real `HttpOnly` session cookies (`chii_auth`,
/// `chii_sid`, `cf_clearance`, `chiiNextSessionID`), captures the WebView's real
/// `navigator.userAgent`, and verifies signed-in chrome DOM (`#headerNeue2`).
class _BangumiWebLoginPage extends ConsumerStatefulWidget {
  final String initialUrl;
  final String? customTitle;

  const _BangumiWebLoginPage({
    this.initialUrl = _kBgmClassicLoginUrl,
    this.customTitle,
  });

  @override
  ConsumerState<_BangumiWebLoginPage> createState() =>
      _BangumiWebLoginPageState();
}

class _BangumiWebLoginPageState extends ConsumerState<_BangumiWebLoginPage> {
  static final Set<Factory<OneSequenceGestureRecognizer>> _gestures = {
    Factory<EagerGestureRecognizer>(() => EagerGestureRecognizer()),
  };

  late final WebViewController _controller;

  late _WebLoginDomain _domain;
  late String _currentUrl;
  int _progress = 0;
  bool _canGoBack = false;
  bool _isSyncing = false;
  bool _checkingCookies = false;
  bool _inspecting = false;
  bool _loadStarted = false;
  bool _pageLoadedOnce = false;
  bool _isChallengeVisible = false;
  bool _autoSyncTriggered = false;
  String? _pageError;

  String _capturedCookies = '';
  String? _capturedUserAgent;
  String? _browserVerifiedHandle;
  bool _hasClassicAuth = false;
  bool _hasNextSession = false;

  Timer? _followUpInspectTimer;
  Timer? _verifyPollTimer;
  Animation<double>? _routeAnim;
  AnimationStatusListener? _routeListener;

  bool get _isVerifyMode {
    final uri = Uri.tryParse(widget.initialUrl);
    final path = (uri?.path ?? '').toLowerCase();
    return path.isNotEmpty && !path.contains('/login');
  }

  static bool _isLoginUrl(String rawUrl) {
    final path = (Uri.tryParse(rawUrl)?.path ?? '').toLowerCase();
    return path.startsWith('/login') || path.startsWith('/followtherabbit');
  }

  static String _decodeJsStringResult(Object? result) {
    if (result == null) return '';
    var raw = result.toString().trim();
    if (raw.isEmpty || raw == 'null' || raw == 'undefined') return '';
    if (raw.startsWith('"') && raw.endsWith('"') && raw.length >= 2) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is String) return decoded;
      } catch (_) {
        return raw.substring(1, raw.length - 1).replaceAll(r'\"', '"');
      }
    }
    return raw;
  }

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.initialUrl;
    _domain = widget.initialUrl.contains('next.bgm.tv')
        ? _WebLoginDomain.next
        : _WebLoginDomain.classic;

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            final scheme = uri?.scheme.toLowerCase() ?? '';
            if (scheme == 'https' || scheme == 'http' || scheme == 'about') {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (url) {
            _handleUrlChanged(url);
            if (_isLoginUrl(url)) {
              _browserVerifiedHandle = null;
            }
            if (mounted && _pageError != null) {
              setState(() => _pageError = null);
            }
          },
          onUrlChange: (change) {
            if (change.url != null && change.url!.isNotEmpty) {
              _handleUrlChanged(change.url!);
            }
          },
          onPageFinished: (url) async {
            _handleUrlChanged(url);
            if (url.startsWith('http')) {
              _pageLoadedOnce = true;
            }
            await _refreshNavigationState();
            await _inspectCookies();
            _scheduleFollowUpInspect();
          },
          onWebResourceError: (err) {
            if (err.isForMainFrame == true && mounted) {
              final url = err.url ?? '';
              if (url.startsWith('http')) {
                setState(() {
                  _pageError = '网页加载受阻：${err.description}';
                });
              }
            }
          },
        ),
      );

    _scheduleLoadAfterRouteSettles();
  }

  /// Waits for the fullscreen modal route transition to finish before loading,
  /// so Cloudflare Turnstile measures the real viewport and taps register cleanly.
  void _scheduleLoadAfterRouteSettles() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _loadStarted) return;
      final anim = ModalRoute.of(context)?.animation;
      if (anim == null || anim.status == AnimationStatus.completed) {
        unawaited(_beginLoad());
        return;
      }
      _routeAnim = anim;
      _routeListener = (status) {
        if (status == AnimationStatus.completed) {
          unawaited(_beginLoad());
        }
      };
      anim.addStatusListener(_routeListener!);
    });
  }

  void _startVerifyPollTimerIfNeeded() {
    if (!_isVerifyMode || !mounted) return;
    _verifyPollTimer?.cancel();
    _verifyPollTimer = Timer.periodic(
      const Duration(milliseconds: 1200),
      (_) {
        if (!mounted || _isSyncing || _autoSyncTriggered || _inspecting) return;
        if (_pageLoadedOnce) {
          unawaited(_inspectCookies(quiet: true));
        }
      },
    );
  }

  Future<void> _beginLoad() async {
    if (_loadStarted || !mounted) return;
    _loadStarted = true;
    _detachRouteListener();
    try {
      await _controller.setBackgroundColor(KomaColors.of(context).surface);
      if (Platform.isAndroid) {
        final platform = _controller.platform;
        if (platform is AndroidWebViewController) {
          await AndroidWebViewCookieManager(
            AndroidWebViewCookieManagerCreationParams
                .fromPlatformWebViewCookieManagerCreationParams(
              const PlatformWebViewCookieManagerCreationParams(),
            ),
          ).setAcceptThirdPartyCookies(platform, true);
          await platform.enableZoom(true);
        }
      }
      if (!mounted) return;
      await _controller.loadRequest(Uri.parse(widget.initialUrl));
      unawaited(_inspectCookies(allowJsFallback: false));
      _startVerifyPollTimerIfNeeded();
    } catch (e) {
      if (mounted) {
        setState(() => _pageError = '无法启动内置浏览器：$e');
      }
    }
  }

  void _detachRouteListener() {
    if (_routeAnim != null && _routeListener != null) {
      _routeAnim!.removeStatusListener(_routeListener!);
    }
    _routeAnim = null;
    _routeListener = null;
  }

  @override
  void dispose() {
    _detachRouteListener();
    _followUpInspectTimer?.cancel();
    _verifyPollTimer?.cancel();
    super.dispose();
  }

  void _handleUrlChanged(String url) {
    if (!mounted) return;
    final nextDomain = url.contains('next.bgm.tv')
        ? _WebLoginDomain.next
        : _WebLoginDomain.classic;
    setState(() {
      _currentUrl = url;
      _domain = nextDomain;
    });
  }

  Future<void> _refreshNavigationState() async {
    try {
      final canBack = await _controller.canGoBack();
      if (mounted) setState(() => _canGoBack = canBack);
    } catch (_) {}
  }

  void _scheduleFollowUpInspect() {
    _followUpInspectTimer?.cancel();
    _followUpInspectTimer = Timer(const Duration(milliseconds: 750), () {
      if (mounted) {
        unawaited(_inspectCookies());
      }
    });
  }

  Future<({String? userAgent, String? signedInHandle, bool isChallenge})>
      _probeBrowserState() async {
    try {
      final rawResult = await _controller.runJavaScriptReturningResult(
        _kBrowserStateProbeJs,
      );
      Map<String, dynamic>? payload;
      if (rawResult is Map) {
        payload = Map<String, dynamic>.from(rawResult);
      } else {
        final jsonText = _decodeJsStringResult(rawResult);
        if (jsonText.isNotEmpty) {
          final decoded = jsonDecode(jsonText);
          if (decoded is Map<String, dynamic>) {
            payload = decoded;
          } else if (decoded is String && decoded.startsWith('{')) {
            final nested = jsonDecode(decoded);
            if (nested is Map<String, dynamic>) payload = nested;
          }
        }
      }
      if (payload == null) {
        return (userAgent: null, signedInHandle: null, isChallenge: false);
      }
      final ua = (payload['ua']?.toString() ?? '').trim();
      final chromeHtml = payload['chromeHtml']?.toString() ?? '';
      final isChallenge = payload['isChallenge'] == true;
      String? handle;
      if (chromeHtml.isNotEmpty) {
        handle = BgmHtmlPage(chromeHtml).signedInUser;
      }
      return (
        userAgent: ua.isEmpty ? null : ua,
        signedInHandle: (handle == null || handle.isEmpty) ? null : handle,
        isChallenge: isChallenge,
      );
    } catch (_) {
      return (userAgent: null, signedInHandle: null, isChallenge: false);
    }
  }

  Future<String> _readFreshCookies({bool allowJsFallback = true}) async {
    var cookies = await NativeCookieBridge.getBangumiCookies();
    if (cookies.isEmpty && allowJsFallback) {
      try {
        final jsResult =
            await _controller.runJavaScriptReturningResult('document.cookie');
        final raw = _decodeJsStringResult(jsResult);
        if (raw.isNotEmpty) {
          cookies = raw;
        }
      } catch (_) {}
    }
    return NativeCookieBridge.mergeCookies(_capturedCookies, cookies);
  }

  Future<void> _inspectCookies({
    bool allowJsFallback = true,
    bool quiet = false,
  }) async {
    if (!mounted || _inspecting) return;
    _inspecting = true;
    if (!quiet) setState(() => _checkingCookies = true);
    try {
      final merged = await _readFreshCookies(allowJsFallback: allowJsFallback);
      final probe = allowJsFallback
          ? await _probeBrowserState()
          : (userAgent: null, signedInHandle: null, isChallenge: false);
      if (!mounted) return;

      final hadClassic = _hasClassicAuth;
      final hasClassic = NativeCookieBridge.hasClassicAuth(merged);
      final hasNext = NativeCookieBridge.hasNextSession(merged);
      final nextUa = probe.userAgent ?? _capturedUserAgent;
      final nextHandle = probe.signedInHandle ??
          (probe.isChallenge || _isLoginUrl(_currentUrl)
              ? null
              : _browserVerifiedHandle);

      if (!hadClassic && hasClassic) {
        HapticFeedback.mediumImpact();
      }

      setState(() {
        _capturedCookies = merged;
        _capturedUserAgent = nextUa;
        _browserVerifiedHandle = nextHandle;
        _isChallengeVisible = probe.isChallenge;
        _hasClassicAuth = hasClassic;
        _hasNextSession = hasNext;
        _checkingCookies = false;
      });

      // In Cloudflare verification recovery mode (`https://bgm.tv/pm`),
      // auto-sync & return immediately once `#headerNeue2` confirms signed-in user
      // AND `chii_auth` is present!
      final readyForAutoVerify = _isVerifyMode &&
          _loadStarted &&
          _pageLoadedOnce &&
          !_isSyncing &&
          !_autoSyncTriggered &&
          !probe.isChallenge &&
          !_isLoginUrl(_currentUrl) &&
          hasClassic &&
          probe.signedInHandle != null &&
          probe.signedInHandle!.isNotEmpty;

      if (readyForAutoVerify) {
        _autoSyncTriggered = true;
        _verifyPollTimer?.cancel();
        Future<void>.delayed(const Duration(milliseconds: 220), () {
          if (mounted && !_isSyncing) {
            unawaited(_syncAndComplete());
          }
        });
      }
    } catch (_) {
      if (mounted && !quiet) setState(() => _checkingCookies = false);
    } finally {
      _inspecting = false;
    }
  }

  Future<void> _switchDomain(_WebLoginDomain target) async {
    HapticFeedback.selectionClick();
    setState(() {
      _domain = target;
      _currentUrl = target.loginUrl;
      _browserVerifiedHandle = null;
      _pageError = null;
    });
    await _controller.loadRequest(Uri.parse(target.loginUrl));
  }

  Future<void> _handleBackTap() async {
    HapticFeedback.selectionClick();
    if (_canGoBack) {
      await _controller.goBack();
      await _refreshNavigationState();
      return;
    }
    if (mounted) Navigator.of(context).pop(false);
  }

  Future<void> _syncAndComplete() async {
    if (_isSyncing) return;
    HapticFeedback.lightImpact();
    setState(() => _isSyncing = true);

    try {
      final cookies = await _readFreshCookies(allowJsFallback: true);
      final probe = await _probeBrowserState();
      if (!mounted) return;

      final capturedUa = probe.userAgent ?? _capturedUserAgent;
      final verifiedHandle = probe.signedInHandle ?? _browserVerifiedHandle;
      final hasClassic = NativeCookieBridge.hasClassicAuth(cookies);
      final hasNext = NativeCookieBridge.hasNextSession(cookies);
      setState(() {
        _capturedCookies = cookies;
        _capturedUserAgent = capturedUa;
        _browserVerifiedHandle = verifiedHandle;
        _isChallengeVisible = probe.isChallenge;
        _hasClassicAuth = hasClassic;
        _hasNextSession = hasNext;
      });

      if (!hasClassic && !hasNext) {
        setState(() => _isSyncing = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('暂未检测到有效登录凭证（chii_auth / Next 会话），请先在网页中完成登录'),
            ),
          );
        return;
      }

      final ok = await ref.read(authProvider.notifier).loginWithWebCookie(
            cookies,
            userAgent: capturedUa,
            browserVerifiedHandle: verifiedHandle,
          );
      if (!mounted) return;

      if (ok) {
        HapticFeedback.mediumImpact();
        _verifyPollTimer?.cancel();
        unawaited(
          ref
              .read(chatConversationsProvider.notifier)
              .syncFromServer(ref.read(bangumiApiProvider)),
        );
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _isSyncing = false;
          _autoSyncTriggered = false;
        });
        _startVerifyPollTimerIfNeeded();
        final err = ref.read(authProvider).error ?? '会话验证未通过，请确认登录成功后重试';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(err)));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSyncing = false;
        _autoSyncTriggered = false;
      });
      _startVerifyPollTimerIfNeeded();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('同步网页会话失败：$e')));
    }
  }

  String _formatCompactUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) return raw;
    final path = uri.path == '/' ? '' : uri.path;
    return '${uri.host}$path';
  }

  Widget _buildWebView() {
    final platform = _controller.platform;
    if (Platform.isAndroid && platform is AndroidWebViewController) {
      return WebViewWidget.fromPlatformCreationParams(
        params: AndroidWebViewWidgetCreationParams(
          controller: platform,
          displayWithHybridComposition: true,
          gestureRecognizers: _gestures,
        ),
      );
    }
    return WebViewWidget(
      controller: _controller,
      gestureRecognizers: _gestures,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final hasAnySession = _hasClassicAuth || _hasNextSession;
    final showMintBanner = _hasClassicAuth &&
        !_isChallengeVisible &&
        (!_isVerifyMode || _browserVerifiedHandle != null);

    return Scaffold(
      backgroundColor: c.bg,
      body: Column(
        children: [
          _buildTopBar(c),
          if (_progress > 0 && _progress < 100)
            LinearProgressIndicator(
              value: _progress / 100.0,
              minHeight: 2,
              color: c.accent,
              backgroundColor: Colors.transparent,
            )
          else
            Divider(height: 0.7, thickness: 0.7, color: c.border),
          Expanded(
            child: Stack(
              children: [
                _buildWebView(),

                if (_pageError != null)
                  Positioned(
                    left: 14,
                    right: 14,
                    top: 12,
                    child: KomaCard(
                      color: c.surface,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      borderSide: BorderSide(
                        color: c.danger.withValues(alpha: 0.35),
                        width: 0.9,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.wifi_off_rounded,
                            size: 16,
                            color: c.danger,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _pageError!,
                              style: TextStyle(
                                fontSize: 11.8,
                                fontWeight: FontWeight.w600,
                                color: c.danger,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          KomaTagPill(
                            label: '重试',
                            color: c.accent,
                            compact: true,
                            onTap: () {
                              setState(() => _pageError = null);
                              _controller.reload();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),

                // Glowing Mint Floating Banner the instant chii_auth + session is ready
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 14,
                  child: IgnorePointer(
                    ignoring: !showMintBanner,
                    child: AnimatedSlide(
                      offset: showMintBanner
                          ? Offset.zero
                          : const Offset(0, 0.35),
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      child: AnimatedOpacity(
                        opacity: showMintBanner ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        child: _buildFloatingMintBanner(c),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          _buildBottomBar(c, hasAnySession),
        ],
      ),
    );
  }

  Widget _buildTopBar(KomaColors c) {
    final isVerify = _isVerifyMode;
    final headerTitle = widget.customTitle?.trim().isNotEmpty == true
        ? widget.customTitle!.trim()
        : (isVerify ? '完成私信安全验证' : null);

    final statusColor = _isChallengeVisible
        ? c.amber
        : (_hasClassicAuth && (!_isVerifyMode || _browserVerifiedHandle != null)
            ? c.mint
            : (_hasNextSession ? c.epBlue : c.inkMuted));

    final statusLabel = _isChallengeVisible
        ? '请勾选完成安全核验'
        : (_browserVerifiedHandle != null && _hasClassicAuth
            ? '已识别 @$_browserVerifiedHandle'
            : (_hasClassicAuth
                ? (_isVerifyMode ? '等待私信页载入' : '主站会话就绪')
                : (_hasNextSession ? 'Next 会话就绪' : '等待完成登录')));

    return Container(
      color: c.surface,
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Controls + Title or Domain Switcher Row
            SizedBox(
              height: 48,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    KomaPressScale(
                      haptic: true,
                      scaleDown: 0.9,
                      onTap: _handleBackTap,
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: c.border, width: 0.7),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          _canGoBack
                              ? Icons.arrow_back_ios_new_rounded
                              : Icons.close_rounded,
                          size: 16.5,
                          color: c.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),

                    if (isVerify)
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              headerTitle ?? '完成私信安全验证',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: c.ink,
                              ),
                            ),
                            Text(
                              '验证通过进入私信页后自动同步并返回',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.8,
                                color: c.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      // Domain Switcher Pills (`bgm.tv 主站` / `next.bgm.tv`)
                      Expanded(
                        child: Container(
                          height: 34,
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: c.border, width: 0.7),
                          ),
                          child: Row(
                            children: _WebLoginDomain.values.map((d) {
                              final active = _domain == d;
                              final isCaptured = d == _WebLoginDomain.classic
                                  ? _hasClassicAuth
                                  : _hasNextSession;
                              return Expanded(
                                child: KomaPressScale(
                                  scaleDown: 0.96,
                                  onTap: () => _switchDomain(d),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    curve: Curves.easeOutCubic,
                                    decoration: BoxDecoration(
                                      color: active
                                          ? c.surface
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(9),
                                      boxShadow: active && !c.isDark
                                          ? [
                                              BoxShadow(
                                                color: Colors.black
                                                    .withValues(alpha: 0.05),
                                                blurRadius: 6,
                                                offset: const Offset(0, 1.5),
                                              ),
                                            ]
                                          : null,
                                    ),
                                    alignment: Alignment.center,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (isCaptured) ...[
                                          Icon(
                                            Icons.check_circle_rounded,
                                            size: 12,
                                            color: c.mint,
                                          ),
                                          const SizedBox(width: 4),
                                        ],
                                        Flexible(
                                          child: Text(
                                            d.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11.8,
                                              fontWeight: active
                                                  ? FontWeight.w800
                                                  : FontWeight.w600,
                                              color: active
                                                  ? c.ink
                                                  : c.inkSecondary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ),

                    const SizedBox(width: 8),
                    KomaPressScale(
                      haptic: true,
                      scaleDown: 0.9,
                      onTap: () {
                        setState(() => _pageError = null);
                        _controller.reload();
                      },
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: c.border, width: 0.7),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.refresh_rounded,
                          size: 17.5,
                          color: c.inkSecondary,
                        ),
                      ),
                    ),
                    if (_canGoBack) ...[
                      const SizedBox(width: 6),
                      KomaPressScale(
                        haptic: true,
                        scaleDown: 0.9,
                        onTap: () => Navigator.of(context).pop(false),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: c.border, width: 0.7),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: c.inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Friendly custom prompt strip when opened in login mode with a custom reason
            if (!isVerify && headerTitle != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 5.5,
                ),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  border: Border(
                    top: BorderSide(color: c.border, width: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      size: 13.5,
                      color: c.accentDeep,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '$headerTitle · 登录成功后点下方按钮即可自动返回',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.3,
                          fontWeight: FontWeight.w600,
                          color: c.accentDeep,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Live Cookie & Chrome DOM Detection Status Strip
            Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: _isChallengeVisible
                    ? c.amberSoft
                    : (_hasClassicAuth && _browserVerifiedHandle != null
                        ? c.mintSoft
                        : c.surfaceSubtle.withValues(alpha: 0.7)),
                border: Border(
                  top: BorderSide(color: c.border, width: 0.6),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _isChallengeVisible
                        ? Icons.shield_outlined
                        : Icons.lock_outline_rounded,
                    size: 12.5,
                    color: statusColor,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      _formatCompactUrl(_currentUrl),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.2,
                        color: c.inkSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_checkingCookies)
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: c.accent,
                      ),
                    )
                  else
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  const SizedBox(width: 5),
                  Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingMintBanner(KomaColors c) {
    final bg = c.isDark
        ? const Color(0xFF152924).withValues(alpha: 0.96)
        : const Color(0xFFEDFAF5).withValues(alpha: 0.97);
    final handleSuffix = _browserVerifiedHandle != null
        ? ' (@$_browserVerifiedHandle)'
        : '';
    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: c.mint.withValues(alpha: 0.55),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: c.mint.withValues(alpha: c.isDark ? 0.24 : 0.22),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          KomaPressScale(
            scaleDown: 0.985,
            onTap: _isSyncing ? null : _syncAndComplete,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 11, 11, 11),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: c.mint.withValues(alpha: 0.20),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.check_rounded,
                      size: 16.5,
                      color: c.mint,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _isVerifyMode
                          ? '安全核验已通过$handleSuffix · 点击立即返回同步'
                          : '已检测到 Bangumi 主站登录$handleSuffix · 点击立即完成同步',
                      style: TextStyle(
                        fontSize: 12.6,
                        fontWeight: FontWeight.w800,
                        color: c.isDark
                            ? const Color(0xFF9DF0D7)
                            : const Color(0xFF1C6F58),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 17,
                    color: c.mint,
                  ),
                ],
              ),
            ),
          ),
          if (!_hasNextSession && !_isVerifyMode) ...[
            Divider(
              height: 0.7,
              thickness: 0.7,
              color: c.mint.withValues(alpha: 0.22),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 7, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '可选：再顺手同步一次 Next 会话以增强社区体验',
                      style: TextStyle(
                        fontSize: 11,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  KomaTagPill(
                    label: '同步 next.bgm.tv',
                    color: c.epBlue,
                    compact: true,
                    onTap: () => _switchDomain(_WebLoginDomain.next),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomBar(KomaColors c, bool hasAnySession) {
    final ready = hasAnySession && !_isChallengeVisible;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.border, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Live Cookie Checkmarks Row
              Row(
                children: [
                  _cookieStatusChip(
                    c,
                    label: _hasClassicAuth ? '主站 chii_auth ✓' : '主站 chii_auth',
                    active: _hasClassicAuth,
                    activeColor: c.mint,
                  ),
                  const SizedBox(width: 7),
                  if (_isVerifyMode)
                    _cookieStatusChip(
                      c,
                      label: _browserVerifiedHandle != null
                          ? '已核验 @$_browserVerifiedHandle'
                          : '网页安全核验',
                      active: _browserVerifiedHandle != null,
                      activeColor: c.epBlue,
                    )
                  else
                    _cookieStatusChip(
                      c,
                      label: _hasNextSession ? 'Next 会话 ✓' : 'Next 会话',
                      active: _hasNextSession,
                      activeColor: c.epBlue,
                    ),
                  const Spacer(),
                  KomaPressScale(
                    haptic: true,
                    scaleDown: 0.94,
                    onTap: () => _inspectCookies(allowJsFallback: true),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: c.border, width: 0.7),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.radar_rounded,
                            size: 13,
                            color: c.inkSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '重新检测',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: c.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Prominent Bottom Extract / Sync Button
              KomaPressScale(
                haptic: true,
                onTap: _isSyncing ? null : _syncAndComplete,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  height: 46,
                  decoration: BoxDecoration(
                    gradient: ready
                        ? LinearGradient(colors: [c.accent, c.accentDeep])
                        : null,
                    color: ready ? null : c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(999),
                    border: ready
                        ? null
                        : Border.all(
                            color: c.accent.withValues(alpha: 0.45),
                            width: 0.9,
                          ),
                    boxShadow: ready
                        ? [
                            BoxShadow(
                              color: c.accent
                                  .withValues(alpha: c.isDark ? 0.25 : 0.30),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: _isSyncing
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: ready ? Colors.white : c.accentDeep,
                          ),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              ready
                                  ? Icons.check_circle_outline_rounded
                                  : Icons.sync_rounded,
                              size: 17,
                              color: ready ? Colors.white : c.accentDeep,
                            ),
                            const SizedBox(width: 7),
                            Text(
                              _isVerifyMode
                                  ? (ready ? '已完成验证 · 立即同步返回' : '完成验证后同步会话')
                                  : (ready ? '完成并同步会话' : '完成并提取会话'),
                              style: TextStyle(
                                fontSize: 13.8,
                                fontWeight: FontWeight.w800,
                                color: ready ? Colors.white : c.accentDeep,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cookieStatusChip(
    KomaColors c, {
    required String label,
    required bool active,
    required Color activeColor,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
      decoration: BoxDecoration(
        color: active
            ? activeColor.withValues(alpha: c.isDark ? 0.20 : 0.12)
            : c.surfaceSubtle,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: active ? activeColor.withValues(alpha: 0.45) : c.border,
          width: 0.7,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            active
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            size: 12.5,
            color: active ? activeColor : c.inkMuted,
          ),
          const SizedBox(width: 4.5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.2,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? activeColor : c.inkMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
