import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';

enum UpdateStatus {
  idle,
  checking,
  available,
  upToDate,
  downloading,
  paused,
  verifying,
  readyToInstall,
  error,
}

class UpdateState {
  final UpdateStatus status;
  final String currentVersion;
  final int currentBuildNumber;
  final String feedUrl;
  final AppUpdateInfo? availableUpdate;
  final int downloadedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final String? localFilePath;
  final String? statusHint;
  final String? errorMessage;
  final String? ignoredVersion;
  final bool usedRangeResume;

  const UpdateState({
    this.status = UpdateStatus.idle,
    this.currentVersion = '1.0.0',
    this.currentBuildNumber = 1,
    this.feedUrl = UpdateNotifier.defaultFeedUrl,
    this.availableUpdate,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
    this.localFilePath,
    this.statusHint,
    this.errorMessage,
    this.ignoredVersion,
    this.usedRangeResume = false,
  });

  double get progress {
    if (totalBytes <= 0) return 0.0;
    return (downloadedBytes / totalBytes).clamp(0.0, 1.0);
  }

  int get etaSeconds {
    if (bytesPerSecond <= 1024 || totalBytes <= downloadedBytes) return 0;
    return ((totalBytes - downloadedBytes) / bytesPerSecond).ceil();
  }

  bool get hasPartialDownload =>
      downloadedBytes > 0 && (totalBytes == 0 || downloadedBytes < totalBytes);

  UpdateState copyWith({
    UpdateStatus? status,
    String? currentVersion,
    int? currentBuildNumber,
    String? feedUrl,
    AppUpdateInfo? availableUpdate,
    int? downloadedBytes,
    int? totalBytes,
    double? bytesPerSecond,
    String? localFilePath,
    String? statusHint,
    String? errorMessage,
    String? ignoredVersion,
    bool? usedRangeResume,
    bool clearError = false,
    bool clearHint = false,
    bool clearLocalFile = false,
    bool clearIgnored = false,
  }) {
    return UpdateState(
      status: status ?? this.status,
      currentVersion: currentVersion ?? this.currentVersion,
      currentBuildNumber: currentBuildNumber ?? this.currentBuildNumber,
      feedUrl: feedUrl ?? this.feedUrl,
      availableUpdate: availableUpdate ?? this.availableUpdate,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      localFilePath:
          clearLocalFile ? null : (localFilePath ?? this.localFilePath),
      statusHint: clearHint ? null : (statusHint ?? this.statusHint),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      ignoredVersion:
          clearIgnored ? null : (ignoredVersion ?? this.ignoredVersion),
      usedRangeResume: usedRangeResume ?? this.usedRangeResume,
    );
  }
}

/// Production-grade Auto-Update Manager with GitHub + Gitee dual-source lookup,
/// true HTTP Range Resumable Download (断点续传), ETag/If-Range validation, and SHA-256 verification.
class UpdateNotifier extends Notifier<UpdateState> {
  static const defaultFeedUrl =
      'https://api.github.com/repos/wweiyi2004/MuBangumi/releases/latest';
  static const defaultGiteeMirrorUrl =
      'https://gitee.com/api/v5/repos/wweiyi/mu-bangumi/releases/latest';
  static const _kFeedUrl = 'koma_update_feed_url';
  static const _kIgnoredVersion = 'koma_update_ignored_version';
  static const _kCheckpoint = 'koma_update_checkpoint_v1';

  CancelToken? _cancelToken;
  Timer? _demoTimer;
  Future<void>? _activeDownload;
  int _downloadSeq = 0;
  bool _userPaused = false;
  final math.Random _rng = math.Random();

  @override
  UpdateState build() {
    ref.onDispose(() {
      _downloadSeq++;
      _cancelToken?.cancel('disposed');
      _demoTimer?.cancel();
    });
    _init();
    return const UpdateState();
  }

  Future<void> _init() async {
    String version = '1.0.0';
    int buildNum = 1;
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) version = info.version;
      buildNum = int.tryParse(info.buildNumber) ?? 1;
    } catch (_) {}

    String feedUrl = defaultFeedUrl;
    String? ignored;
    Map<String, dynamic>? checkpoint;

    try {
      final prefs = await SharedPreferences.getInstance();
      feedUrl = prefs.getString(_kFeedUrl) ?? defaultFeedUrl;
      ignored = prefs.getString(_kIgnoredVersion);
      final rawCp = prefs.getString(_kCheckpoint);
      if (rawCp != null && rawCp.isNotEmpty) {
        final decoded = jsonDecode(rawCp);
        if (decoded is Map<String, dynamic>) checkpoint = decoded;
      }
    } catch (_) {}

    UpdateState next = state.copyWith(
      currentVersion: version,
      currentBuildNumber: buildNum,
      feedUrl: feedUrl,
      ignoredVersion: ignored,
    );

    // Restore resumable checkpoint from disk if an unfinished .part file exists
    if (checkpoint != null && !kIsWeb) {
      final partPath = checkpoint['partPath'] as String? ?? '';
      final cpVersion = checkpoint['version'] as String? ?? '';
      final cpUrl = checkpoint['url'] as String? ?? '';
      final cpTotal = (checkpoint['totalBytes'] as num?)?.toInt() ?? 0;
      if (partPath.isNotEmpty &&
          cpVersion.isNotEmpty &&
          isNewerVersion(cpVersion, version)) {
        try {
          final file = File(partPath);
          if (await file.exists()) {
            final len = await file.length();
            if (len > 0) {
              next = next.copyWith(
                status: UpdateStatus.paused,
                downloadedBytes: len,
                totalBytes: math.max(cpTotal, len),
                localFilePath: partPath,
                usedRangeResume: true,
                statusHint: '已恢复上次下载断点，点击即可继续续传',
                availableUpdate: AppUpdateInfo(
                  version: cpVersion,
                  buildNumber: (checkpoint['buildNumber'] as num?)?.toInt() ?? 1,
                  releaseDate: checkpoint['releaseDate'] as String? ?? '',
                  changelog: checkpoint['changelog'] as String? ?? '已保存未完成的安装包断点。',
                  apkUrl: cpUrl,
                  iosUrl: checkpoint['iosUrl'] as String? ?? '',
                  fileSize: cpTotal,
                  sha256: checkpoint['sha256'] as String? ?? '',
                ),
              );
            }
          }
        } catch (_) {}
      }
    }

    state = next;
  }

  /// Semantic version comparison: returns true if [remote] is strictly newer than [local].
  static bool isNewerVersion(String remote, String local) {
    List<int> parse(String v) {
      final cleaned = v.trim().replaceFirst(RegExp(r'^[vV]'), '');
      final core = cleaned.split(RegExp(r'[-+]')).first;
      return core.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    }

    final r = parse(remote);
    final l = parse(local);
    final maxLen = math.max(r.length, l.length);
    for (var i = 0; i < maxLen; i++) {
      final rv = i < r.length ? r[i] : 0;
      final lv = i < l.length ? l[i] : 0;
      if (rv != lv) return rv > lv;
    }
    return false;
  }

  Future<void> setFeedUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    state = state.copyWith(feedUrl: trimmed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFeedUrl, trimmed);
  }

  Future<void> ignoreVersion(String version) async {
    state = state.copyWith(
      ignoredVersion: version,
      status: UpdateStatus.idle,
      clearError: true,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kIgnoredVersion, version);
  }

  /// Checks configured release manifest URL (auto-supports GitHub Releases API
  /// AND custom latest.json schemas). Returns [AppUpdateInfo] if newer version found.
  Future<AppUpdateInfo?> checkForUpdates({bool silent = false}) async {
    if (state.status == UpdateStatus.downloading ||
        state.status == UpdateStatus.verifying) {
      return state.availableUpdate;
    }
    state = state.copyWith(
      status: UpdateStatus.checking,
      clearError: true,
      clearHint: true,
    );

    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 12),
          headers: const {
            'User-Agent': komaUserAgent,
            'Accept': 'application/json',
          },
        ),
      );

      // Dual-source resolution: try configured feed first; when using the
      // default GitHub source and it fails/times out, seamlessly fall back to Gitee mirror.
      final candidateUrls = <String>[
        state.feedUrl,
        if (state.feedUrl == defaultFeedUrl) defaultGiteeMirrorUrl,
      ];
      Map<String, dynamic>? jsonMap;
      String? usedSource;
      Object? lastErr;
      for (final url in candidateUrls) {
        try {
          final res = await dio.get<dynamic>(url);
          final raw = res.data;
          jsonMap = raw is String
              ? (jsonDecode(raw) as Map<String, dynamic>)
              : (raw as Map<String, dynamic>);
          usedSource = url.contains('gitee.com') ? 'Gitee 国内镜像' : 'GitHub';
          break;
        } catch (err) {
          lastErr = err;
        }
      }
      if (jsonMap == null) {
        throw lastErr ?? Exception('无法连接更新源');
      }

      final info = parseReleaseManifest(jsonMap);
      final newer = isNewerVersion(info.version, state.currentVersion) ||
          (info.version == state.currentVersion &&
              info.buildNumber > state.currentBuildNumber);

      if (!newer) {
        state = state.copyWith(
          status: UpdateStatus.upToDate,
          statusHint: '当前 v${state.currentVersion} 已是最新版本（$usedSource）',
        );
        return null;
      }

      if (silent && state.ignoredVersion == info.version) {
        state = state.copyWith(status: UpdateStatus.idle);
        return null;
      }

      // Check if we already have partial bytes on disk for this version
      final isIos = !kIsWeb && Platform.isIOS;
      int existingBytes = 0;
      String? existingPath;
      if (!kIsWeb && !isIos) {
        final partFile = await _partFileForVersion(info.version);
        if (await partFile.exists()) {
          existingBytes = await partFile.length();
          existingPath = partFile.path;
        }
      }

      state = state.copyWith(
        status: existingBytes > 0
            ? UpdateStatus.paused
            : UpdateStatus.available,
        availableUpdate: info,
        downloadedBytes: existingBytes,
        totalBytes: isIos && info.iosFileSize > 0
            ? info.iosFileSize
            : info.fileSize,
        localFilePath: existingPath,
        usedRangeResume: existingBytes > 0,
        statusHint: existingBytes > 0
            ? '检测到本地断点 (${formatBytes(existingBytes)})，可直接续传'
            : null,
      );
      return info;
    } catch (e) {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: '无法连接更新源，请检查网络或在设置中核对更新地址',
      );
      return null;
    }
  }

  /// Parses GitHub Releases API, Gitee Releases API, and custom latest.json manifests.
  static AppUpdateInfo parseReleaseManifest(Map<String, dynamic> json) {
    // Auto-detect GitHub / Gitee Releases API shape
    if (json.containsKey('tag_name')) {
      final tag = (json['tag_name'] ?? '1.0.0').toString();
      final cleanTag = tag.replaceFirst(RegExp(r'^[vV]'), '');
      final plusIdx = cleanTag.indexOf('+');
      final cleanVer = plusIdx > 0 ? cleanTag.substring(0, plusIdx) : cleanTag;
      final parsedBuild = plusIdx > 0
          ? (int.tryParse(cleanTag.substring(plusIdx + 1).split('-').first) ?? 1)
          : 1;
      final body = (json['body'] ?? '优化性能与细节体验。').toString();
      final pubAt = (json['published_at'] ?? json['created_at'] ?? '').toString();
      final dateStr = pubAt.length >= 10 ? pubAt.substring(0, 10) : pubAt;

      String apkUrl = '';
      int fileSize = 0;
      String sha256 = '';
      String ipaUrl = '';
      int iosFileSize = 0;
      String iosSha256 = '';
      final assets = json['assets'] as List? ?? const [];
      // Prefer arm64-v8a APK first, then universal android APK, then any .apk.
      Map<String, dynamic>? preferredApk;
      // Prefer unsigned/universal iOS IPA asset for sideloading.
      Map<String, dynamic>? preferredIpa;
      for (final item in assets) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final name = (map['name'] ?? '').toString().toLowerCase();
        if (name.endsWith('.apk')) {
          if (name.contains('arm64-v8a')) {
            preferredApk = map;
          } else if (preferredApk == null) {
            preferredApk = map;
          } else if (!(preferredApk['name'] ?? '')
                  .toString()
                  .toLowerCase()
                  .contains('arm64-v8a') &&
              !name.contains('armeabi') &&
              !name.contains('x86')) {
            preferredApk = map;
          }
        } else if (name.endsWith('.ipa')) {
          if (name.contains('ios-unsigned')) {
            preferredIpa = map;
          } else {
            preferredIpa ??= map;
          }
        }
      }
      if (preferredApk != null) {
        apkUrl = (preferredApk['browser_download_url'] ?? '').toString().trim();
        fileSize = (preferredApk['size'] as num?)?.toInt() ?? 0;
        final rawDigest =
            (preferredApk['digest'] ?? preferredApk['sha256'] ?? '')
                .toString()
                .trim();
        if (rawDigest.isNotEmpty) {
          sha256 = rawDigest
              .replaceFirst(RegExp(r'^sha256:', caseSensitive: false), '')
              .trim();
        }
      }
      if (preferredIpa != null) {
        ipaUrl = (preferredIpa['browser_download_url'] ?? '').toString().trim();
        iosFileSize = (preferredIpa['size'] as num?)?.toInt() ?? 0;
        final rawDigest =
            (preferredIpa['digest'] ?? preferredIpa['sha256'] ?? '')
                .toString()
                .trim();
        if (rawDigest.isNotEmpty) {
          iosSha256 = rawDigest
              .replaceFirst(RegExp(r'^sha256:', caseSensitive: false), '')
              .trim();
        }
      }
      final htmlUrl = (json['html_url'] ?? '').toString().trim();
      return AppUpdateInfo(
        version: cleanVer,
        buildNumber: parsedBuild,
        releaseDate: dateStr,
        changelog: body,
        apkUrl: apkUrl,
        iosUrl: ipaUrl.isNotEmpty ? ipaUrl : htmlUrl,
        fileSize: fileSize,
        sha256: sha256,
        iosFileSize: iosFileSize,
        iosSha256: iosSha256,
      );
    }

    // Standard custom latest.json schema
    return AppUpdateInfo.fromJson(json);
  }

  /// Launches a realistic interactive demo update so users can inspect the
  /// changelog dialog, pause/resume HTTP Range simulation, and test network drop recovery.
  AppUpdateInfo triggerDemoUpdate() {
    _cancelToken?.cancel('switch_demo');
    _demoTimer?.cancel();

    final demo = AppUpdateInfo(
      version: '1.2.0',
      buildNumber: 12,
      releaseDate: '2026-12-19',
      changelog: '''
• 全新单屏 Bento 个人主页与程序员点格热力图，零滑动尽览收藏与班友
• 原生个人名片二维码与樱粉激光扫一扫，支持相册识别与手动直达
• X 风格条目分享工作室，支持 3 倍高清海报、卡片+二维码一键导出
• 升级中/日/英三语分字族排版引擎，支持导入本地 .ttf / .otf 字体
• 全新 HTTP Range 断点续传更新器，断网与暂停均可无缝续传''',
      apkUrl: 'https://releases.koma-bgm.example/koma-v1.2.0-arm64.apk',
      iosUrl: 'https://github.com/koma-bgm/koma/releases',
      fileSize: 29989274, // ~28.6 MB
      sha256: 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      isDemo: true,
    );

    final keepResume = state.availableUpdate?.isDemo == true &&
        state.downloadedBytes > 0 &&
        state.downloadedBytes < demo.fileSize;

    state = state.copyWith(
      status: keepResume ? UpdateStatus.paused : UpdateStatus.available,
      availableUpdate: demo,
      downloadedBytes: keepResume ? state.downloadedBytes : 0,
      totalBytes: demo.fileSize,
      bytesPerSecond: 0,
      usedRangeResume: keepResume,
      clearError: true,
      statusHint: keepResume ? '已保留演示断点，点击继续断点续传' : null,
    );
    return demo;
  }

  /// Starts a fresh download or seamlessly resumes from existing .part byte offset
  /// via HTTP `Range: bytes=<offset>-` and `If-Range: <etag>`.
  Future<void> startOrResumeDownload() async {
    final update = state.availableUpdate;
    if (update == null) return;
    if (state.status == UpdateStatus.downloading ||
        state.status == UpdateStatus.verifying) {
      return;
    }

    _userPaused = false;

    if (update.isDemo) {
      _runDemoResumableDownload(update);
      return;
    }

    if (!kIsWeb && Platform.isIOS) {
      final url = update.iosUrl.trim();
      if (url.isEmpty) {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorMessage: '该发布版本暂未提供 iOS IPA 下载或发布页链接',
        );
        return;
      }
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      state = state.copyWith(
        status: opened ? UpdateStatus.available : UpdateStatus.error,
        statusHint: opened
            ? '已在浏览器打开 iOS 安装包链接，可使用 AltStore / SideStore / TrollStore 自签安装'
            : null,
        errorMessage: opened ? null : '无法打开外部浏览器，请稍后重试',
        clearError: opened,
      );
      return;
    }

    if (update.apkUrl.isEmpty) {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: '该发布版本暂未提供 APK 安装包下载链接',
      );
      return;
    }

    if (kIsWeb) {
      await launchUrl(
        Uri.parse(update.apkUrl),
        mode: LaunchMode.externalApplication,
      );
      return;
    }

    // Wait for any cancelling download to close its IOSink before reopening.
    final prev = _activeDownload;
    if (prev != null) {
      try {
        await prev;
      } catch (_) {}
      if (state.status == UpdateStatus.downloading ||
          state.status == UpdateStatus.verifying) {
        return;
      }
    }

    final seq = ++_downloadSeq;
    final task = _runRealDownload(update, seq: seq, allowRetry416: true);
    _activeDownload = task;
    try {
      await task;
    } finally {
      if (identical(_activeDownload, task)) {
        _activeDownload = null;
      }
    }
  }

  Future<void> _runRealDownload(
    AppUpdateInfo update, {
    required int seq,
    required bool allowRetry416,
  }) async {
    IOSink? sink;
    Dio? dio;
    try {
      final partFile = await _partFileForVersion(update.version);
      await partFile.parent.create(recursive: true);

      int existingBytes = 0;
      if (await partFile.exists()) {
        existingBytes = await partFile.length();
      }

      final prefs = await SharedPreferences.getInstance();
      String savedEtag = '';
      final rawCp = prefs.getString(_kCheckpoint);
      if (rawCp != null) {
        try {
          final cp = jsonDecode(rawCp) as Map<String, dynamic>;
          if (cp['version'] == update.version && cp['url'] == update.apkUrl) {
            savedEtag = (cp['etag'] ?? '').toString();
          }
        } catch (_) {}
      }

      if (seq != _downloadSeq) return;

      _cancelToken = CancelToken();
      dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(minutes: 5),
          validateStatus: (code) =>
              code != null &&
              (code == 200 || code == 206 || code == 416),
        ),
      );

      final headers = <String, dynamic>{
        'User-Agent': komaUserAgent,
        if (existingBytes > 0) 'Range': 'bytes=$existingBytes-',
        if (existingBytes > 0 && savedEtag.isNotEmpty) 'If-Range': savedEtag,
      };

      state = state.copyWith(
        status: UpdateStatus.downloading,
        downloadedBytes: existingBytes,
        totalBytes: math.max(state.totalBytes, update.fileSize),
        bytesPerSecond: 0,
        usedRangeResume: existingBytes > 0,
        statusHint: existingBytes > 0
            ? '正在从 ${formatBytes(existingBytes)} 处发起 HTTP Range 续传...'
            : '正在连接下载服务器...',
        clearError: true,
      );

      final response = await dio.get<ResponseBody>(
        update.apkUrl,
        options: Options(
          responseType: ResponseType.stream,
          headers: headers,
        ),
        cancelToken: _cancelToken,
      );

      if (seq != _downloadSeq) return;

      final statusCode = response.statusCode ?? 200;

      // 416 Range Not Satisfiable: file may already be complete or changed on server
      if (statusCode == 416) {
        final cr = response.headers.value('content-range') ?? '';
        final totalMatch = RegExp(r'/(\d+)$').firstMatch(cr);
        final headerTotal = totalMatch != null
            ? (int.tryParse(totalMatch.group(1)!) ?? 0)
            : 0;
        final expectedTotal =
            update.fileSize > 0 ? update.fileSize : headerTotal;
        if (expectedTotal > 0 && existingBytes == expectedTotal) {
          await _verifyAndFinalize(partFile, update, seq: seq);
          return;
        }
        // Reset stale partial file and retry cleanly from byte 0
        if (await partFile.exists()) await partFile.delete();
        await _clearCheckpoint();
        if (!allowRetry416) {
          state = state.copyWith(
            status: UpdateStatus.error,
            downloadedBytes: 0,
            usedRangeResume: false,
            clearLocalFile: true,
            errorMessage: '服务器拒绝断点范围请求，请稍后重试下载',
          );
          return;
        }
        state = state.copyWith(
          downloadedBytes: 0,
          usedRangeResume: false,
          clearLocalFile: true,
        );
        dio.close(force: true);
        dio = null;
        await _runRealDownload(update, seq: seq, allowRetry416: false);
        return;
      }

      var isPartial = statusCode == 206;
      final etag = response.headers.value('etag') ?? savedEtag;
      int totalBytes = update.fileSize;

      if (isPartial) {
        // Parse Content-Range: bytes start-end/total and verify start offset matches
        final cr = response.headers.value('content-range') ?? '';
        final rangeMatch = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)', caseSensitive: false)
            .firstMatch(cr);
        if (rangeMatch == null) {
          // Malformed 206 without Content-Range: restart cleanly from byte 0
          if (await partFile.exists()) await partFile.delete();
          await _clearCheckpoint();
          if (!allowRetry416) {
            throw Exception('服务器返回无效的分片响应头');
          }
          dio.close(force: true);
          dio = null;
          await _runRealDownload(update, seq: seq, allowRetry416: false);
          return;
        }
        final startByte = int.tryParse(rangeMatch.group(1)!) ?? -1;
        if (startByte != existingBytes) {
          if (startByte == 0) {
            // Treat as full-file restart from byte 0
            isPartial = false;
            existingBytes = 0;
          } else {
            if (await partFile.exists()) await partFile.delete();
            await _clearCheckpoint();
            if (!allowRetry416) {
              throw Exception('断点偏移校验不匹配，请重新下载');
            }
            dio.close(force: true);
            dio = null;
            await _runRealDownload(update, seq: seq, allowRetry416: false);
            return;
          }
        }
        final totalStr = rangeMatch.group(3)!;
        if (totalStr != '*') {
          final parsedTotal = int.tryParse(totalStr) ?? 0;
          if (parsedTotal > 0) totalBytes = parsedTotal;
        } else {
          final cl =
              int.tryParse(response.headers.value('content-length') ?? '') ?? 0;
          if (cl > 0) totalBytes = existingBytes + cl;
        }
      } else {
        // Server returned 200 OK -> start fresh from byte 0
        existingBytes = 0;
        final cl =
            int.tryParse(response.headers.value('content-length') ?? '') ?? 0;
        if (cl > 0) totalBytes = cl;
      }

      await _saveCheckpoint(
        update: update,
        partPath: partFile.path,
        totalBytes: totalBytes,
        etag: etag,
      );

      if (seq != _downloadSeq) return;

      final activeSink = partFile.openWrite(
        mode: isPartial ? FileMode.append : FileMode.write,
      );
      sink = activeSink;

      int received = existingBytes;
      int windowBytes = 0;
      var lastTick = DateTime.now();

      state = state.copyWith(
        status: UpdateStatus.downloading,
        downloadedBytes: received,
        totalBytes: totalBytes,
        localFilePath: partFile.path,
        usedRangeResume: isPartial && existingBytes > 0,
        statusHint: isPartial && existingBytes > 0
            ? 'HTTP 206 断点续传中'
            : '高速下载中 · 支持断点续传',
      );

      final stream = response.data?.stream;
      if (stream == null) {
        throw Exception('下载响应流为空');
      }

      await for (final chunk in stream) {
        if (seq != _downloadSeq) {
          await _safeCloseSink(activeSink);
          sink = null;
          return;
        }
        activeSink.add(chunk);
        received += chunk.length;
        windowBytes += chunk.length;

        final now = DateTime.now();
        final elapsedMs = now.difference(lastTick).inMilliseconds;
        if (elapsedMs >= 140) {
          final speed = windowBytes / (elapsedMs / 1000.0);
          final smoothedSpeed = state.bytesPerSecond > 0
              ? (state.bytesPerSecond * 0.55 + speed * 0.45)
              : speed;
          state = state.copyWith(
            downloadedBytes: received,
            totalBytes: math.max(totalBytes, received),
            bytesPerSecond: smoothedSpeed,
          );
          windowBytes = 0;
          lastTick = now;
        }
      }

      await activeSink.flush();
      await activeSink.close();
      sink = null;

      if (seq != _downloadSeq) return;

      if (received <= 0 || (totalBytes > 0 && received != totalBytes)) {
        state = state.copyWith(
          status: received > 0 && (totalBytes == 0 || received < totalBytes)
              ? UpdateStatus.paused
              : UpdateStatus.error,
          downloadedBytes: received,
          totalBytes: math.max(totalBytes, received),
          bytesPerSecond: 0,
          usedRangeResume: received > 0 && received < totalBytes,
          errorMessage: totalBytes > 0
              ? '安装包下载不完整（${formatBytes(received)} / ${formatBytes(totalBytes)}），请重试或续传'
              : '下载响应为空，请重试',
        );
        return;
      }

      state = state.copyWith(
        downloadedBytes: received,
        totalBytes: math.max(totalBytes, received),
        bytesPerSecond: 0,
      );

      await _verifyAndFinalize(partFile, update, seq: seq);
    } on DioException catch (e) {
      await _safeCloseSink(sink);
      sink = null;
      if (seq != _downloadSeq) return;
      final persistedLen = await _readPartLength(update.version);
      if (CancelToken.isCancel(e) && _userPaused) {
        state = state.copyWith(
          status: UpdateStatus.paused,
          downloadedBytes: persistedLen > 0 ? persistedLen : state.downloadedBytes,
          bytesPerSecond: 0,
          usedRangeResume: true,
          statusHint: '已暂停 · 断点已安全保存于本地',
          clearError: true,
        );
      } else {
        state = state.copyWith(
          status: UpdateStatus.paused,
          downloadedBytes: persistedLen > 0 ? persistedLen : state.downloadedBytes,
          bytesPerSecond: 0,
          usedRangeResume: true,
          statusHint: '网络连接中断 · 已保留断点，点击即可继续续传',
          errorMessage: '网络波动中断，已保存进度 ${formatBytes(persistedLen)}',
        );
      }
    } catch (e) {
      await _safeCloseSink(sink);
      sink = null;
      if (seq != _downloadSeq) return;
      final persistedLen = await _readPartLength(update.version);
      state = state.copyWith(
        status: persistedLen > 0 ? UpdateStatus.paused : UpdateStatus.error,
        downloadedBytes: persistedLen > 0 ? persistedLen : state.downloadedBytes,
        bytesPerSecond: 0,
        errorMessage: '下载出现异常：$e',
      );
    } finally {
      await _safeCloseSink(sink);
      dio?.close(force: false);
    }
  }

  void _runDemoResumableDownload(AppUpdateInfo update) {
    _demoTimer?.cancel();
    final resuming = state.downloadedBytes > 0;
    state = state.copyWith(
      status: UpdateStatus.downloading,
      totalBytes: update.fileSize,
      usedRangeResume: resuming,
      clearError: true,
      statusHint: resuming
          ? 'HTTP 206 演示续传 · 从 ${formatBytes(state.downloadedBytes)} 继续'
          : 'HTTP Range 断点续传演示中',
    );

    _demoTimer = Timer.periodic(const Duration(milliseconds: 140), (timer) {
      if (state.status != UpdateStatus.downloading) {
        timer.cancel();
        return;
      }
      // Realistic fluctuating speed: ~2.1 to 3.4 MB/s
      final speed = (2.1 + _rng.nextDouble() * 1.3) * 1024 * 1024;
      final delta = (speed * 0.14).round();
      final nextBytes = math.min(update.fileSize, state.downloadedBytes + delta);

      if (nextBytes >= update.fileSize) {
        timer.cancel();
        state = state.copyWith(
          status: UpdateStatus.verifying,
          downloadedBytes: update.fileSize,
          totalBytes: update.fileSize,
          bytesPerSecond: 0,
          statusHint: '正在执行 SHA-256 完整性校验...',
        );
        Future.delayed(const Duration(milliseconds: 650), () {
          if (state.status == UpdateStatus.verifying) {
            state = state.copyWith(
              status: UpdateStatus.readyToInstall,
              localFilePath: 'demo://koma_v${update.version}.apk',
              statusHint: 'SHA-256 校验通过 · 安装包已就绪',
            );
          }
        });
      } else {
        state = state.copyWith(
          downloadedBytes: nextBytes,
          totalBytes: update.fileSize,
          bytesPerSecond: speed,
        );
      }
    });
  }

  /// Pauses active download while preserving exact .part file offset on disk.
  void pauseDownload() {
    if (state.status != UpdateStatus.downloading) return;
    _userPaused = true;
    _demoTimer?.cancel();
    _cancelToken?.cancel('user_paused');
    state = state.copyWith(
      status: UpdateStatus.paused,
      bytesPerSecond: 0,
      usedRangeResume: true,
      statusHint: '已暂停 · 断点已保存，随时继续续传',
      clearError: true,
    );
  }

  /// Simulates an unexpected network drop mid-download in demo mode so users
  /// can experience true resumable recovery firsthand.
  void simulateNetworkDrop() {
    if (state.status != UpdateStatus.downloading) return;
    _userPaused = false;
    _demoTimer?.cancel();
    _cancelToken?.cancel('simulated_drop');
    state = state.copyWith(
      status: UpdateStatus.paused,
      bytesPerSecond: 0,
      usedRangeResume: true,
      statusHint: '模拟断网触发 · 断点已锁定于 ${formatBytes(state.downloadedBytes)}',
      errorMessage: '网络意外断开，点击「继续断点续传」将从精确字节偏移恢复',
    );
  }

  Future<void> resetDownload() async {
    _userPaused = true;
    _downloadSeq++;
    _demoTimer?.cancel();
    _cancelToken?.cancel('reset');
    final prev = _activeDownload;
    if (prev != null) {
      try {
        await prev;
      } catch (_) {}
    }
    final update = state.availableUpdate;
    if (update != null && !update.isDemo && !kIsWeb) {
      try {
        final f = await _partFileForVersion(update.version);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      await _clearCheckpoint();
    }
    state = state.copyWith(
      status: update != null ? UpdateStatus.available : UpdateStatus.idle,
      downloadedBytes: 0,
      bytesPerSecond: 0,
      usedRangeResume: false,
      clearLocalFile: true,
      clearError: true,
      clearHint: true,
    );
  }

  /// Triggers platform-native installer for verified APK or launches iOS release link.
  Future<String> installDownloadedUpdate() async {
    final update = state.availableUpdate;
    if (update == null) return '未找到可安装的更新包';

    if (update.isDemo) {
      return '演示校验通过 (SHA-256 ✓)：正式构建将直接拉起系统安装器安装 v${update.version}';
    }

    if (!kIsWeb && Platform.isIOS) {
      final url = update.iosUrl.isNotEmpty ? update.iosUrl : update.apkUrl;
      if (url.isNotEmpty) {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        return '正在前往发布页面更新';
      }
      return '未配置 iOS 更新地址';
    }

    final path = state.localFilePath;
    if (path == null || path.isEmpty) {
      return '未找到本地安装包文件';
    }
    final result = await OpenFilex.open(path);
    if (result.type == ResultType.done) {
      return '正在拉起系统安装程序...';
    }
    return result.message.isNotEmpty ? result.message : '已尝试打开安装包';
  }

  Future<void> _verifyAndFinalize(
    File partFile,
    AppUpdateInfo update, {
    required int seq,
  }) async {
    state = state.copyWith(
      status: UpdateStatus.verifying,
      bytesPerSecond: 0,
      statusHint: '正在验证安装包 SHA-256 完整性...',
    );

    if (update.sha256.trim().isNotEmpty) {
      final digest = await crypto.sha256.bind(partFile.openRead()).first;
      if (seq != _downloadSeq) return;
      final actual = digest.toString().toLowerCase();
      final expected = update.sha256.trim().toLowerCase();
      if (actual != expected) {
        if (await partFile.exists()) await partFile.delete();
        await _clearCheckpoint();
        state = state.copyWith(
          status: UpdateStatus.error,
          downloadedBytes: 0,
          clearLocalFile: true,
          errorMessage: 'SHA-256 校验未通过，已清理损坏缓存，请重新下载',
        );
        return;
      }
    } else {
      // No published SHA-256 digest: verify ZIP/APK magic header (PK\x03\x04)
      // so HTML error pages or corrupt downloads are never launched as APKs.
      final header = await partFile.openRead(0, 4).fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      if (seq != _downloadSeq) return;
      final isZipApk = header.length >= 4 &&
          header[0] == 0x50 &&
          header[1] == 0x4B &&
          header[2] == 0x03 &&
          header[3] == 0x04;
      if (!isZipApk) {
        if (await partFile.exists()) await partFile.delete();
        await _clearCheckpoint();
        state = state.copyWith(
          status: UpdateStatus.error,
          downloadedBytes: 0,
          clearLocalFile: true,
          errorMessage: '下载文件不是有效的 APK 安装包，已清理损坏缓存',
        );
        return;
      }
    }

    final finalFile = await _apkFileForVersion(update.version);
    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    final renamed = await partFile.rename(finalFile.path);
    await _clearCheckpoint();
    if (seq != _downloadSeq) return;

    state = state.copyWith(
      status: UpdateStatus.readyToInstall,
      localFilePath: renamed.path,
      statusHint: update.sha256.trim().isNotEmpty
          ? 'SHA-256 校验通过 · 安装包已就绪'
          : '安装包格式校验通过 · 已就绪',
      clearError: true,
    );
  }

  Future<File> _partFileForVersion(String version) async {
    final dir = await getTemporaryDirectory();
    final safeVer = version.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File('${dir.path}/koma_updates/koma_$safeVer.apk.part');
  }

  Future<File> _apkFileForVersion(String version) async {
    final dir = await getTemporaryDirectory();
    final safeVer = version.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File('${dir.path}/koma_updates/koma_$safeVer.apk');
  }

  Future<int> _readPartLength(String version) async {
    if (kIsWeb) return 0;
    try {
      final f = await _partFileForVersion(version);
      if (await f.exists()) return await f.length();
    } catch (_) {}
    return 0;
  }

  Future<void> _safeCloseSink(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.flush();
      await sink.close();
    } catch (_) {}
  }

  Future<void> _saveCheckpoint({
    required AppUpdateInfo update,
    required String partPath,
    required int totalBytes,
    required String etag,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kCheckpoint,
        jsonEncode({
          'url': update.apkUrl,
          'version': update.version,
          'buildNumber': update.buildNumber,
          'releaseDate': update.releaseDate,
          'changelog': update.changelog,
          'iosUrl': update.iosUrl,
          'partPath': partPath,
          'totalBytes': totalBytes,
          'etag': etag,
          'sha256': update.sha256,
        }),
      );
    } catch (_) {}
  }

  Future<void> _clearCheckpoint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kCheckpoint);
    } catch (_) {}
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

final updateProvider = NotifierProvider<UpdateNotifier, UpdateState>(
  UpdateNotifier.new,
);
