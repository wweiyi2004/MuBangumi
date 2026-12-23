import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native platform bridge to extract real WebView cookies INCLUDING `HttpOnly`
/// session cookies (`chii_auth`, `chii_sid`, `chiiNextSessionID`) that JavaScript
/// `document.cookie` is security-restricted from accessing.
class NativeCookieBridge {
  static const MethodChannel _channel =
      MethodChannel('com.wweiyi.mubangumi/cookies');

  static bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<String> getBangumiCookies({
    List<String> urls = const [
      'https://bgm.tv',
      'https://bangumi.tv',
      'https://next.bgm.tv',
    ],
  }) async {
    if (!isSupported) return '';
    try {
      final res = await _channel.invokeMethod<String>(
        'getCookies',
        {'urls': urls},
      );
      return (res ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  static Future<void> clearBangumiCookies() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('clearCookies');
    } catch (_) {}
  }

  /// Parses a Cookie header string into key-value pairs.
  static Map<String, String> parseCookieMap(String raw) {
    final map = <String, String>{};
    for (final part in raw.split(';')) {
      final trimmed = part.trim();
      final idx = trimmed.indexOf('=');
      if (idx > 0) {
        final k = trimmed.substring(0, idx).trim();
        final v = trimmed.substring(idx + 1).trim();
        if (k.isNotEmpty && v.isNotEmpty) {
          map[k] = v;
        }
      }
    }
    return map;
  }

  /// Merges two cookie header strings, keeping newer values on conflict.
  static String mergeCookies(String? base, String incoming) {
    final merged = <String, String>{};
    if (base != null && base.isNotEmpty) {
      merged.addAll(parseCookieMap(base));
    }
    merged.addAll(parseCookieMap(incoming));
    return merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  static bool hasClassicAuth(String? cookie) {
    if (cookie == null || cookie.isEmpty) return false;
    final map = parseCookieMap(cookie);
    return (map['chii_auth']?.isNotEmpty ?? false);
  }

  static bool hasNextSession(String? cookie) {
    if (cookie == null || cookie.isEmpty) return false;
    final map = parseCookieMap(cookie);
    return (map['chiiNextSessionID']?.isNotEmpty ?? false);
  }

  /// Splits `Set-Cookie` headers that may have been comma-joined by HTTP
  /// adapters (such as `package:http` / `cronet_http` / `cupertino_http`)
  /// without splitting inside `Expires=Wed, 23 Dec 2026 ...` attributes.
  static List<String> splitCombinedSetCookies(List<String> headers) {
    final out = <String>[];
    final splitRe = RegExp(r',\s*(?=[!#$%&*+\-.^_`|~0-9A-Za-z]+=)');
    for (final raw in headers) {
      if (!raw.contains(',')) {
        out.add(raw);
        continue;
      }
      for (final part in raw.split(splitRe)) {
        final trimmed = part.trim();
        if (trimmed.isNotEmpty) out.add(trimmed);
      }
    }
    return out;
  }
}
