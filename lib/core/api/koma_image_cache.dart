import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;

import 'koma_http.dart';

/// Shared image cache manager backed by [KomaHttpPool] so covers, avatars,
/// and Bangumi smiles reuse the same HTTP/2 + HTTP/3 (QUIC) + Brotli pool
/// instead of spawning separate HTTP/1.1 connections.
class KomaImageCacheManager {
  KomaImageCacheManager._();

  static const String cacheKey = 'koma_image_cache_v1';

  static CacheManager? _instance;

  static CacheManager get instance => _instance ??= CacheManager(
        Config(
          cacheKey,
          stalePeriod: const Duration(days: 14),
          maxNrOfCacheObjects: 600,
          fileService: _KomaDioFileService(),
        ),
      );
}

class _KomaDioFileService extends FileService {
  _KomaDioFileService() {
    concurrentFetches = 12;
  }

  late final Dio _dio = KomaHttpPool.createPooledDio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      responseType: ResponseType.stream,
      followRedirects: true,
      maxRedirects: 4,
      validateStatus: (s) => s != null && s < 500,
      headers: const {
        'User-Agent': 'MuBangumi/3.0.0 (https://github.com/wweiyi2004/MuBangumi)',
        'Referer': 'https://bgm.tv/',
      },
    ),
  );

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final res = await _dio.get<ResponseBody>(
      url,
      options: Options(
        headers: headers,
        responseType: ResponseType.stream,
      ),
    );
    final body = res.data;
    if (body == null) {
      throw const HttpException('Empty image response body');
    }
    return _DioFileServiceResponse(url, res, body);
  }
}

class _DioFileServiceResponse implements FileServiceResponse {
  final String _url;
  final Response<ResponseBody> _response;
  final ResponseBody _body;
  final DateTime _receivedAt = DateTime.now();

  _DioFileServiceResponse(this._url, this._response, this._body);

  String? _header(String name) => _response.headers.value(name);

  @override
  Stream<List<int>> get content => _body.stream;

  @override
  int? get contentLength {
    final raw = _header(HttpHeaders.contentLengthHeader);
    return raw == null ? null : int.tryParse(raw);
  }

  @override
  int get statusCode => _response.statusCode ?? 500;

  @override
  DateTime get validTill {
    var age = const Duration(days: 14);
    final control = _header(HttpHeaders.cacheControlHeader);
    if (control != null) {
      for (final token in control.split(',')) {
        final s = token.trim().toLowerCase();
        if (s == 'no-cache' || s == 'no-store') {
          age = Duration.zero;
          break;
        }
        if (s.startsWith('max-age=')) {
          final secs = int.tryParse(s.substring('max-age='.length));
          if (secs != null && secs > 0) {
            age = Duration(seconds: secs);
          }
        }
      }
    }
    return _receivedAt.add(age);
  }

  @override
  String? get eTag => _header(HttpHeaders.etagHeader);

  @override
  String get fileExtension {
    final ct = (_header(HttpHeaders.contentTypeHeader) ?? '').toLowerCase();
    if (ct.contains('webp')) return '.webp';
    if (ct.contains('png')) return '.png';
    if (ct.contains('gif')) return '.gif';
    if (ct.contains('jpeg') || ct.contains('jpg')) return '.jpg';
    if (ct.contains('svg')) return '.svg';
    final uriExt = p.extension(Uri.tryParse(_url)?.path ?? '').toLowerCase();
    if (const {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.avif'}
        .contains(uriExt)) {
      return uriExt;
    }
    return '.img';
  }
}
