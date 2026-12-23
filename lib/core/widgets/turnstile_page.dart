import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../theme/koma_theme.dart';
import 'koma_ui.dart';

/// Official Bangumi `/p1/turnstile` accepts the `bangumi://` callback prefix.
const String komaTurnstileCallbackUri = 'bangumi://mubangumi/turnstile';

final Uri komaTurnstileVerificationUri = Uri.https(
  'next.bgm.tv',
  '/p1/turnstile',
  {
    'theme': 'auto',
    'redirect_uri': komaTurnstileCallbackUri,
  },
);

const String _turnstileLayoutScript = r'''
(function () {
  function apply() {
    try {
      var head = document.head || document.getElementsByTagName('head')[0];
      if (head && !document.querySelector('meta[name="viewport"]')) {
        var meta = document.createElement('meta');
        meta.setAttribute('name', 'viewport');
        meta.setAttribute('content', 'width=device-width, initial-scale=1');
        head.appendChild(meta);
      }
      if (document.documentElement) document.documentElement.style.minHeight = '100%';
      if (document.body) {
        document.body.style.margin = '0';
        document.body.style.minHeight = '100%';
        document.body.style.overflow = 'auto';
      }
      var box = document.getElementById('turnstile-container');
      if (box) {
        box.style.minHeight = '70vh';
        box.style.width = '100%';
      }
    } catch (e) {}
  }
  apply();
  document.addEventListener('DOMContentLoaded', apply);
  window.addEventListener('load', apply);
})();
''';

const String _turnstileBridgeScript = r'''
(function () {
  if (window.top !== window || location.origin !== 'https://next.bgm.tv' ||
      location.pathname !== '/p1/turnstile' || window.__komaTurnstileBridge) return;
  window.__komaTurnstileBridge = true;
  var delivered = false;
  function post(token) {
    if (delivered || !token) return;
    delivered = true;
    var payload = JSON.stringify({token: String(token)});
    if (window.KomaTurnstile) window.KomaTurnstile.postMessage(payload);
  }
  function wrap() {
    if (!document.getElementById('turnstile-container') ||
        typeof window.turnstileCallback !== 'function') return false;
    if (!window.turnstileCallback.__komaWrapped) {
      var orig = window.turnstileCallback;
      var wrapped = function (token) { post(token); return orig.apply(this, arguments); };
      wrapped.__komaWrapped = true;
      window.turnstileCallback = wrapped;
    }
    return true;
  }
  window.addEventListener('load', wrap, true);
  wrap();
  var timer = setInterval(function () {
    if (delivered) { clearInterval(timer); return; }
    if (!wrap()) return;
    try {
      if (window.turnstile && window.turnstile.getResponse) {
        post(window.turnstile.getResponse());
      }
    } catch (e) {}
  }, 300);
})();
''';

const String _turnstileReadTokenScript = r'''
(function () {
  if (window.top !== window || location.origin !== 'https://next.bgm.tv' ||
      location.pathname !== '/p1/turnstile' ||
      !document.getElementById('turnstile-container') ||
      typeof window.turnstileCallback !== 'function') return '';
  try {
    return window.turnstile && window.turnstile.getResponse
      ? window.turnstile.getResponse() || '' : '';
  } catch (e) { return ''; }
})();
''';

/// Validates a Cloudflare Turnstile token issued by Bangumi's official challenge.
bool isPlausibleTurnstileToken(String token) {
  final v = token.trim();
  if (v.length < 32 || v.length > 2048) return false;
  final lower = v.toLowerCase();
  return lower != 'null' && lower != 'undefined' && lower != 'true';
}

String? parseKomaTurnstileToken(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (s.startsWith('{')) {
    try {
      final decoded = jsonDecode(s);
      if (decoded is Map) {
        final t = decoded['token']?.toString().trim() ?? '';
        if (t.isNotEmpty) return t;
        final url = decoded['url']?.toString().trim() ?? '';
        if (url.isNotEmpty) return _tokenFromUri(url);
      }
    } catch (_) {}
  }
  return _tokenFromUri(s);
}

String? _tokenFromUri(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'bangumi' ||
      (uri.host != 'mubangumi' && uri.host != 'koma')) {
    return null;
  }
  final q = uri.queryParameters['token']?.trim() ?? '';
  if (q.isNotEmpty) return q;
  if (uri.fragment.isNotEmpty) {
    final f = Uri.splitQueryString(uri.fragment)['token']?.trim() ?? '';
    if (f.isNotEmpty) return f;
  }
  return null;
}

/// Opens Bangumi's official interactive Turnstile verification page in a full-screen
/// route so the user can complete human verification cleanly before posting/replying.
Future<String?> showKomaTurnstileVerification(
  BuildContext context, {
  String actionLabel = '发送内容',
}) {
  return Navigator.of(context, rootNavigator: true).push<String>(
    MaterialPageRoute<String>(
      fullscreenDialog: true,
      builder: (_) => _KomaTurnstilePage(actionLabel: actionLabel),
    ),
  );
}

class _KomaTurnstilePage extends StatefulWidget {
  final String actionLabel;
  const _KomaTurnstilePage({required this.actionLabel});

  @override
  State<_KomaTurnstilePage> createState() => _KomaTurnstilePageState();
}

class _KomaTurnstilePageState extends State<_KomaTurnstilePage> {
  WebViewController? _ctrl;
  bool _loading = true;
  bool _accepted = false;
  bool _loadStarted = false;
  String? _error;
  Timer? _poller;
  Timer? _timeout;
  Animation<double>? _routeAnim;
  AnimationStatusListener? _routeListener;

  static final Set<Factory<OneSequenceGestureRecognizer>> _gestures = {
    Factory<EagerGestureRecognizer>(() => EagerGestureRecognizer()),
  };

  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  void _restartTimeout() {
    _timeout?.cancel();
    _timeout = Timer(const Duration(minutes: 3), () {
      if (mounted && !_accepted) {
        setState(() {
          _loading = false;
          _error = '验证等待超时，请点右上角「重试」';
        });
      }
    });
  }

  bool _isAllowedNavigationUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'about' && uri.path == 'blank') return true;
    if (scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'next.bgm.tv' ||
        host == 'bgm.tv' ||
        host == 'bangumi.tv' ||
        host == 'chii.in' ||
        host == 'challenges.cloudflare.com' ||
        host.endsWith('.bgm.tv') ||
        host.endsWith('.bangumi.tv') ||
        host.endsWith('.cloudflare.com');
  }

  @override
  void initState() {
    super.initState();
    if (_isMobile) {
      _initMobileController();
      _restartTimeout();
    } else {
      _loading = false;
      _error = '当前桌面/网页环境不支持内置人机验证，请在 Android 或 iOS 设备上完成验证后发布。';
    }
  }

  void _initMobileController() {
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'KomaTurnstile',
        onMessageReceived: (msg) => _tryConsume(msg.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            if (_tryConsume(req.url)) return NavigationDecision.prevent;
            final uri = Uri.tryParse(req.url);
            if (uri == null || uri.scheme.toLowerCase() == 'bangumi') {
              return NavigationDecision.prevent;
            }
            if (req.isMainFrame && !_isAllowedNavigationUri(uri)) {
              return NavigationDecision.prevent;
            }
            if (!req.isMainFrame &&
                uri.scheme.toLowerCase() != 'https' &&
                uri.scheme.toLowerCase() != 'about') {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (url) {
            _tryConsume(url);
            if (mounted && url.startsWith('http')) {
              setState(() => _loading = true);
            }
            unawaited(_injectBridge());
          },
          onPageFinished: (url) {
            _tryConsume(url);
            unawaited(_injectBridge());
            if (!mounted || _accepted) return;
            final uri = Uri.tryParse(url);
            setState(() {
              _loading = false;
              if (uri?.host == 'next.bgm.tv') _error = null;
            });
          },
          onUrlChange: (change) {
            if (change.url != null) _tryConsume(change.url!);
          },
          onWebResourceError: (err) {
            if (err.url != null && _tryConsume(err.url!)) return;
            unawaited(_pollHiddenToken());
            if (err.errorType == WebResourceErrorType.unsupportedScheme) return;
            final u = err.url ?? '';
            if (!u.startsWith('http')) return;
            if (err.isForMainFrame == true && !_accepted && mounted) {
              setState(() {
                _loading = false;
                _error = '验证页面加载失败：${err.description}';
              });
            }
          },
        ),
      );
    _ctrl = ctrl;
    _poller = Timer.periodic(
      const Duration(milliseconds: 550),
      (_) => unawaited(_pollHiddenToken()),
    );
    _scheduleLoadAfterRouteSettles();
  }

  /// Waits for the fullscreen route transition to finish so Turnstile measures
  /// the true viewport and taps on the checkbox register accurately.
  void _scheduleLoadAfterRouteSettles() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _loadStarted || _accepted) return;
      final anim = ModalRoute.of(context)?.animation;
      if (anim == null || anim.status == AnimationStatus.completed) {
        _beginLoad();
        return;
      }
      _routeAnim = anim;
      _routeListener = (status) {
        if (status == AnimationStatus.completed) _beginLoad();
      };
      anim.addStatusListener(_routeListener!);
    });
  }

  Future<void> _beginLoad() async {
    if (_loadStarted || !mounted || _accepted) return;
    _loadStarted = true;
    _detachRouteListener();
    final ctrl = _ctrl;
    if (ctrl == null) return;
    try {
      await ctrl.setBackgroundColor(KomaColors.of(context).surface);
      if (Platform.isAndroid) {
        final p = ctrl.platform;
        if (p is AndroidWebViewController) {
          await AndroidWebViewCookieManager(
            AndroidWebViewCookieManagerCreationParams
                .fromPlatformWebViewCookieManagerCreationParams(
              const PlatformWebViewCookieManagerCreationParams(),
            ),
          ).setAcceptThirdPartyCookies(p, true);
          await p.setUseWideViewPort(false);
          await p.enableZoom(true);
        }
      }
      if (!mounted || _accepted) return;
      await ctrl.loadRequest(komaTurnstileVerificationUri);
    } catch (e) {
      if (mounted && !_accepted) {
        setState(() {
          _loading = false;
          _error = '无法启动验证页面：$e';
        });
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

  Future<void> _injectBridge() async {
    final ctrl = _ctrl;
    if (ctrl == null || _accepted) return;
    try {
      await ctrl.runJavaScript(_turnstileLayoutScript);
      await ctrl.runJavaScript(_turnstileBridgeScript);
    } catch (_) {}
  }

  Future<void> _pollHiddenToken() async {
    final ctrl = _ctrl;
    if (ctrl == null || _accepted || !mounted) return;
    try {
      final res = await ctrl.runJavaScriptReturningResult(
        _turnstileReadTokenScript,
      );
      var raw = res.toString().trim();
      if (raw.isEmpty || raw == 'null' || raw == '""') return;
      if (raw.startsWith('"') && raw.endsWith('"')) {
        raw = jsonDecode(raw) as String;
      }
      if (raw.isNotEmpty) {
        _tryConsume(jsonEncode({'token': raw}));
      }
    } catch (_) {}
  }

  bool _tryConsume(String raw) {
    final token = parseKomaTurnstileToken(raw);
    if (token == null || !isPlausibleTurnstileToken(token)) return false;
    if (_accepted || !mounted) return true;
    _accepted = true;
    _poller?.cancel();
    _timeout?.cancel();
    Navigator.of(context).pop(token);
    return true;
  }

  Future<void> _reload() async {
    final ctrl = _ctrl;
    if (ctrl == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '当前桌面/网页环境不支持内置人机验证，请在 Android 或 iOS 设备上完成验证后发布。';
        });
      }
      return;
    }
    setState(() {
      _error = null;
      _loading = true;
    });
    _restartTimeout();
    if (!_loadStarted) {
      await _beginLoad();
      return;
    }
    await ctrl.loadRequest(komaTurnstileVerificationUri);
  }

  @override
  void dispose() {
    _detachRouteListener();
    _poller?.cancel();
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(
          children: [
            // Delicate Koma Header
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Row(
                children: [
                  KomaIconPill(
                    icon: Icons.close_rounded,
                    tooltip: '取消',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '安全验证',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '验证通过后自动继续${widget.actionLabel}',
                          style: TextStyle(fontSize: 11, color: c.inkMuted),
                        ),
                      ],
                    ),
                  ),
                  KomaTagPill(
                    label: '重试',
                    color: c.accentDeep,
                    onTap: _reload,
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.border, width: 0.7),
                ),
                child: Row(
                  children: [
                    Icon(Icons.verified_user_outlined,
                        size: 16, color: c.accentDeep),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Bangumi 社区发帖/回复需要官方人机核验，请勾选下方验证框，通过后将自动返回发送。',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.inkSecondary,
                          height: 1.38,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            if (_loading)
              LinearProgressIndicator(
                minHeight: 2,
                color: c.accent,
                backgroundColor: c.surfaceSubtle,
              ),

            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_ctrl != null) _buildWebView(),
                  if (_error != null)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: KomaCard(
                          color: c.surface,
                          borderSide: BorderSide(
                            color: c.danger.withValues(alpha: 0.35),
                            width: 0.9,
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.info_outline_rounded,
                                  size: 18, color: c.danger),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.danger,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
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

  Widget _buildWebView() {
    final ctrl = _ctrl!;
    final platform = ctrl.platform;
    if (Platform.isAndroid && platform is AndroidWebViewController) {
      return WebViewWidget.fromPlatformCreationParams(
        params: AndroidWebViewWidgetCreationParams(
          controller: platform,
          displayWithHybridComposition: true,
          gestureRecognizers: _gestures,
        ),
      );
    }
    return WebViewWidget(controller: ctrl, gestureRecognizers: _gestures);
  }
}
