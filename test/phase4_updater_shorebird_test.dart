import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/features/updater/shorebird_patch_service.dart';
import 'package:mubangumi/features/updater/update_manager.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart' as sb;

class _FakeShorebirdEngine implements ShorebirdPatchEngine {
  _FakeShorebirdEngine({
    required this.isAvailable,
    this.status = sb.UpdateStatus.upToDate,
    this.currentPatch,
    this.nextPatch,
  });

  @override
  final bool isAvailable;
  final sb.UpdateStatus status;
  final int? currentPatch;
  final int? nextPatch;
  bool downloaded = false;

  @override
  Future<sb.UpdateStatus> checkForUpdate() async => status;

  @override
  Future<void> downloadUpdate() async {
    downloaded = true;
  }

  @override
  Future<int?> readCurrentPatchNumber() async => currentPatch;

  @override
  Future<int?> readNextPatchNumber() async => downloaded ? nextPatch : null;
}

void main() {
  group('Phase 4: Shorebird Dart Hot Patch Service', () {
    test('downloads outdated patch silently and enters restartRequired without force-close', () async {
      final fake = _FakeShorebirdEngine(
        isAvailable: true,
        status: sb.UpdateStatus.outdated,
        currentPatch: 1,
        nextPatch: 2,
      );
      final container = ProviderContainer(
        overrides: [shorebirdEngineProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      await container.read(shorebirdPatchProvider.notifier).checkAndDownload();
      final st = container.read(shorebirdPatchProvider);
      expect(fake.downloaded, isTrue);
      expect(st.phase, ShorebirdPatchPhase.restartRequired);
      expect(st.isRestartReady, isTrue);
      expect(st.currentPatch, 1);
      expect(st.nextPatch, 2);
      expect(st.statusLabel, contains('#2'));
    });

    test('reports unavailable cleanly for non-Shorebird builds', () async {
      final fake = _FakeShorebirdEngine(isAvailable: false);
      final container = ProviderContainer(
        overrides: [shorebirdEngineProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      expect(
        container.read(shorebirdPatchProvider).phase,
        ShorebirdPatchPhase.unavailable,
      );
    });
  });

  group('Phase 4: GitHub / Gitee Dual-Source Release Manifest Parser', () {
    test('parses vx.y.z+build tag and prefers arm64-v8a APK asset', () {
      final info = UpdateNotifier.parseReleaseManifest({
        'tag_name': 'v3.0.1+5010',
        'body': '- 优化点格子性能\n- 修复 RSS 解码',
        'published_at': '2026-12-22T08:00:00Z',
        'html_url': 'https://gitee.com/wweiyi/mu-bangumi/releases/v3.0.1+5010',
        'assets': [
          {
            'name': 'MuBangumi-3.0.1-build5010-android-armeabi-v7a.apk',
            'browser_download_url': 'https://example.com/v7a.apk',
            'size': 21000000,
          },
          {
            'name': 'MuBangumi-3.0.1-build5010-android-arm64-v8a.apk',
            'browser_download_url': 'https://example.com/arm64.apk',
            'size': 24000000,
          },
        ],
      });

      expect(info.version, '3.0.1');
      expect(info.buildNumber, 5010);
      expect(info.apkUrl, 'https://example.com/arm64.apk');
      expect(info.fileSize, 24000000);
      expect(info.iosUrl, 'https://gitee.com/wweiyi/mu-bangumi/releases/v3.0.1+5010');
      expect(info.iosFileSize, 0);
      expect(UpdateNotifier.isNewerVersion(info.version, '3.0.0'), isTrue);
    });

    test('parses unsigned iOS IPA asset metadata alongside Android APKs', () {
      final info = UpdateNotifier.parseReleaseManifest({
        'tag_name': 'v3.0.2+5020',
        'body': '- 补齐 iOS WidgetKit 小组件与侧载 IPA 发布',
        'published_at': '2026-12-24T08:00:00Z',
        'html_url': 'https://github.com/wweiyi2004/MuBangumi/releases/tag/v3.0.2+5020',
        'assets': [
          {
            'name': 'MuBangumi-3.0.2-build5020-android-arm64-v8a.apk',
            'browser_download_url': 'https://example.com/arm64.apk',
            'size': 25000000,
          },
          {
            'name': 'MuBangumi-3.0.2-build5020-ios-unsigned.ipa',
            'browser_download_url': 'https://example.com/ios-unsigned.ipa',
            'size': 31000000,
            'digest': 'sha256:abcdef0123456789',
          },
        ],
      });

      expect(info.version, '3.0.2');
      expect(info.buildNumber, 5020);
      expect(info.apkUrl, 'https://example.com/arm64.apk');
      expect(info.iosUrl, 'https://example.com/ios-unsigned.ipa');
      expect(info.iosFileSize, 31000000);
      expect(info.iosSha256, 'abcdef0123456789');
    });
  });
}
