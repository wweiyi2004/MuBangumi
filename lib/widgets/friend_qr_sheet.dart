import 'dart:io';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../core/json_parse.dart';
import '../core/sharing/export_files.dart';
import '../core/sharing/image_export.dart';
import '../core/social/friend_qr.dart';
import '../core/social/friend_qr_export.dart';
import '../core/theme/anime_icon.dart';
import '../core/theme/app_tokens.dart';
import '../models/bangumi_models.dart';
import 'app_ui.dart';
import 'bounded_image.dart';
import 'brand_qr.dart';

Future<void> showFriendQrSheet(
  BuildContext context,
  BangumiUser user, {
  bool mine = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _FriendQrSheet(user: user, mine: mine),
  );
}

class _FriendQrSheet extends StatefulWidget {
  const _FriendQrSheet({required this.user, this.mine = false});

  final BangumiUser user;
  final bool mine;

  @override
  State<_FriendQrSheet> createState() => _FriendQrSheetState();
}

class _FriendQrSheetState extends State<_FriendQrSheet> {
  final _boundaryKey = GlobalKey();
  bool _busy = false;

  Future<void> _save() async {
    final file = await _exportPng();
    if (file == null || !mounted) return;
    final path = file.path;
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final message = await ImageExport.save(
          await file.readAsBytes(),
          path.split(Platform.pathSeparator).last,
        );
        if (mounted && message != null) showSnackMessage(context, message);
      } catch (_) {
        if (mounted) showSnackMessage(context, '保存到相册失败，请重试');
      }
      return;
    }
    showSnackMessage(
      context,
      '已保存：$path',
      action: SnackBarAction(
        label: '打开位置',
        onPressed: () => ExportFiles.reveal(path),
      ),
    );
  }

  Future<void> _share() async {
    final file = await _exportPng();
    if (file == null || !mounted) return;
    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'image/png')],
      text: '用 MuBangumi 扫描添加 @${widget.user.username}',
      sharePositionOrigin: sharePositionOriginOf(context),
    );
  }

  Future<File?> _exportPng() async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      if (!mounted) return null;
      final bytes = await FriendQrExporter.captureBoundary(_boundaryKey);
      return FriendQrExporter.savePng(
        username: widget.user.username,
        bytes: bytes,
      );
    } catch (error) {
      if (mounted) showSnackMessage(context, cleanErrorMessage(error));
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = widget.mine ? '我的二维码' : '${widget.user.displayName} 的二维码';
    final hint = widget.mine ? '仅限 MuBangumi 扫描添加好友' : '把这个码给别人扫描，即可推荐添加';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              hint,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            RepaintBoundary(
              key: _boundaryKey,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: AppRadius.large,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      BrandQr(
                        data: FriendQr.encode(widget.user.username),
                        size: 220,
                        backgroundColor: Colors.white,
                        eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square,
                          color: Colors.black,
                        ),
                        dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: Colors.black,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: AppPalette.qrAvatar,
                          backgroundImage: widget.user.avatarUrl.isEmpty
                              ? null
                              : boundedAvatarProvider(
                                  context,
                                  widget.user.avatarUrl,
                                  diameter: 40,
                                ),
                          child: widget.user.avatarUrl.isEmpty
                              ? Text(
                                  widget.user.displayName.characters.first
                                      .toUpperCase(),
                                  style: const TextStyle(color: Colors.black87),
                                )
                              : null,
                        ),
                        title: Text(
                          widget.user.displayName,
                          style: const TextStyle(color: Colors.black87),
                        ),
                        subtitle: Text(
                          '@${widget.user.username}',
                          style: const TextStyle(color: Colors.black54),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _save,
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const AnimeIcon(Icons.download_rounded),
                    label: const Text('保存图片'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _share,
                    icon: const AnimeIcon(Icons.ios_share_rounded),
                    label: const Text('分享'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
