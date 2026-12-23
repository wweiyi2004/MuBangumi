import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'anime_scene_match.dart';
import 'scene_image.dart';

typedef SceneSearchResult = ({
  List<AnimeSceneMatch> candidates,
  Uint8List? crop,
  String? notice,
});

/// Trace.moe anime screenshot recognition client with smart embedded-frame
/// auto-crop fallback for vertical phone screenshots.
class TraceMoeClient {
  TraceMoeClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                sendTimeout: const Duration(seconds: 30),
                receiveTimeout: const Duration(seconds: 45),
              ),
            );

  static const maxImageBytes = 25 * 1000 * 1000;
  final Dio _dio;

  Future<SceneSearchResult> recognize(
    Uint8List image, {
    required CancelToken cancelToken,
    bool tryEmbeddedFrame = true,
  }) async {
    final original = await search(image, cancelToken: cancelToken);
    if (cancelToken.isCancelled) throw cancelToken.cancelError!;
    final reliable = sceneCandidates(original);
    if (reliable.isNotEmpty) {
      return (candidates: reliable, crop: null, notice: null);
    }
    final weak = sceneCandidates(original, includeWeak: true);
    String? notice;
    if (tryEmbeddedFrame) {
      Uint8List? crop;
      try {
        crop = await findEmbeddedScene(image);
      } catch (_) {
        crop = null;
      }
      if (cancelToken.isCancelled) throw cancelToken.cancelError!;
      if (crop != null) {
        try {
          final cropped = await search(crop, cancelToken: cancelToken);
          if (cancelToken.isCancelled) throw cancelToken.cancelError!;
          final hits = sceneCandidates(cropped);
          if (hits.isNotEmpty) {
            return (candidates: hits, crop: crop, notice: null);
          }
          final weakCrop = sceneCandidates(cropped, includeWeak: true);
          if (weakCrop.isNotEmpty &&
              (weak.isEmpty ||
                  weakCrop.first.similarity > weak.first.similarity)) {
            return (candidates: weakCrop, crop: crop, notice: null);
          }
        } on TraceMoeFailure catch (error) {
          notice = '自动裁切动画画面重试时遇到问题：${error.message}';
        }
      }
    }
    return (candidates: weak, crop: null, notice: notice);
  }

  Future<List<AnimeSceneMatch>> search(
    Uint8List image, {
    required CancelToken cancelToken,
  }) async {
    if (image.isEmpty) throw const TraceMoeFailure('无法读取所选图片。');
    if (image.length > maxImageBytes) {
      throw const TraceMoeFailure('请选择 25 MB 以内的截图。');
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        'https://api.trace.moe/search?cutBorders=1&anilistInfo',
        data: image,
        options: Options(
          contentType: 'application/octet-stream',
          followRedirects: false,
        ),
        cancelToken: cancelToken,
      );
      final data = response.data;
      final errStr = data?['error']?.toString().trim() ?? '';
      if (data == null || data['result'] is! List || errStr.isNotEmpty) {
        throw const TraceMoeFailure('识图服务返回异常，请稍后重试。');
      }
      return (data['result'] as List)
          .whereType<Map>()
          .map((m) => AnimeSceneMatch.fromJson(Map<String, dynamic>.from(m)))
          .whereType<AnimeSceneMatch>()
          .toList();
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      final data = error.response?.data is Map
          ? Map<String, dynamic>.from(error.response!.data as Map)
          : const <String, dynamic>{};
      final status = error.response?.statusCode;
      final errText = data['error']?.toString().toLowerCase() ?? '';
      final message = switch (status) {
        400 || 415 => '无法识别这个图片文件，请换一张截图。',
        413 => '请选择 25 MB 以内的截图。',
        402
            when errText.contains('quota') ||
                (data['quota'] is num &&
                    data['quotaUsed'] is num &&
                    (data['quotaUsed'] as num) >= (data['quota'] as num)) =>
          '过去 24 小时的识图额度已用完，额度恢复后可再试。',
        402 => '当前网络已有识图请求在处理，请稍后重试。',
        429 => '请求太频繁，请稍等片刻再试。',
        500 || 502 || 503 || 504 => '识图服务暂时不可用，请稍后重试。',
        null => '连接识图服务失败，请检查网络后重试。',
        _ => '识图失败，请稍后重试。',
      };
      throw TraceMoeFailure(message);
    }
  }

  void close() => _dio.close(force: true);
}

class TraceMoeFailure implements Exception {
  const TraceMoeFailure(this.message);
  final String message;
}
