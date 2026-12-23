import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';

/// Shared persistent HTTP transport pool for Bangumi APIs and web endpoints.
///
/// Uses Chromium Cronet (HTTP/2 + HTTP/3 QUIC + Brotli) on Android with
/// automatic fallback to a tuned `IOHttpClientAdapter` on devices without an
/// active Cronet provider, and `URLSession` (`cupertino_http`) on iOS/macOS.
///
/// Reusing [sharedAdapter] across `Dio` instances prevents tearing down warm
/// TCP/TLS/HTTP2/HTTP3 connections when `AuthState` rotates cookies or tokens,
/// while letting each `BangumiApiClient` keep strict per-request header
/// isolation.
class KomaHttpPool {
  KomaHttpPool._();

  static HttpClientAdapter? _sharedAdapter;
  static bool _warmedUp = false;

  /// Creates a tuned `dart:io` adapter with longer keep-alive and higher
  /// per-host concurrency than Dio's defaults.
  static IOHttpClientAdapter createTunedIoAdapter() {
    return IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 12)
          ..idleTimeout = const Duration(seconds: 45)
          ..maxConnectionsPerHost = 10
          ..autoUncompress = true;
        return client;
      },
    );
  }

  /// Creates the best available platform adapter (HTTP/2 + HTTP/3 when
  /// supported, tuned `IOHttpClientAdapter` otherwise).
  static HttpClientAdapter createFastAdapter() {
    if (kIsWeb) {
      return HttpClientAdapter();
    }
    if (Platform.isAndroid) {
      return NativeAdapter(
        createCronetEngine: () => CronetEngine.build(
          // Disable Cronet's opaque HTTP cache so private/PM/cookie responses
          // are never served stale; read caching is handled explicitly in Dart.
          cacheMode: CacheMode.disabled,
          enableBrotli: true,
          enableHttp2: true,
          enableQuic: true,
          enableStaleDns: true,
          quicHints: const [
            ('api.bgm.tv', 443, 443),
            ('next.bgm.tv', 443, 443),
            ('bgm.tv', 443, 443),
            ('lain.bgm.tv', 443, 443),
          ],
        ),
        createFallbackAdapter: (_, _) => createTunedIoAdapter(),
      );
    }
    if (Platform.isIOS || Platform.isMacOS) {
      if (Platform.environment.containsKey('FLUTTER_TEST')) {
        return createTunedIoAdapter();
      }
      return NativeAdapter(
        createCupertinoConfiguration: () =>
            URLSessionConfiguration.defaultSessionConfiguration()
              ..allowsCellularAccess = true
              ..waitsForConnectivity = false,
      );
    }
    return createTunedIoAdapter();
  }

  /// Process-wide shared adapter. Never call `close()` on it.
  static HttpClientAdapter get sharedAdapter =>
      _sharedAdapter ??= createFastAdapter();

  /// Builds a lightweight `Dio` wrapper backed by [sharedAdapter].
  static Dio createPooledDio(BaseOptions options) {
    final dio = Dio(options);
    dio.httpClientAdapter = sharedAdapter;
    return dio;
  }

  /// Pre-warms DNS + TLS + HTTP/2/HTTP/3 connections to `api.bgm.tv` and
  /// `next.bgm.tv` in the background so the first real interaction skips cold
  /// handshake latency.
  static Future<void> warmup({String userAgent = 'MuBangumi/3.0.0'}) async {
    if (_warmedUp || kIsWeb) return;
    _warmedUp = true;
    final dio = createPooledDio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 8),
        headers: {
          'User-Agent': userAgent,
          'Accept': 'application/json',
        },
        validateStatus: (s) => s != null && s < 600,
      ),
    );
    await Future.wait<void>([
      dio
          .head<dynamic>('https://api.bgm.tv/v0/subjects/1')
          .then<void>((_) {}, onError: (_) {}),
      dio
          .head<dynamic>('https://next.bgm.tv/p1/trending/subjects?type=2&limit=1')
          .then<void>((_) {}, onError: (_) {}),
      dio
          .head<dynamic>('https://lain.bgm.tv/pic/icon/s/000/00/00/1.jpg')
          .then<void>((_) {}, onError: (_) {}),
    ]);
  }
}
