import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/format/date_format.dart';
import '../../../core/insights/collection_summary.dart';
import '../../../core/sharing/share_content.dart';
import '../../../core/theme/anime_icon.dart';
import '../../../models/bangumi_models.dart';
import '../../../models/collection_coverage.dart';
import '../../../widgets/content_share_sheet.dart';

enum _ExportAction { save, share }

AppBar collectionStatsAppBar({
  required bool annual,
  required bool exporting,
  required GlobalKey exportButtonKey,
  required VoidCallback? onExport,
  required VoidCallback onShare,
}) => AppBar(
  title: const Text('统计与回顾'),
  actions: [
    IconButton(
      tooltip: annual ? '分享年度回顾' : '分享收藏概览',
      onPressed: onShare,
      icon: const AnimeIcon(Icons.ios_share_rounded),
    ),
    IconButton(
      key: exportButtonKey,
      tooltip: '导出收藏数据',
      onPressed: onExport,
      icon: exporting
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const AnimeIcon(Icons.file_download_outlined),
    ),
  ],
);

Future<void> showCollectionStatsShareSheet(
  BuildContext context, {
  required String username,
  required String displayName,
  required List<UserCollection> collections,
  required SubjectType? subjectType,
  required int? year,
  required bool partial,
}) => showContentShareSheet(
  context,
  ShareContent.collection(
    username: username,
    displayName: displayName,
    collections: collections,
    subjectType: subjectType,
    year: year,
    partial: partial,
  ),
);

Future<void> exportCollectionStatsJson(
  BuildContext context, {
  required GlobalKey exportButtonKey,
  required String Function() readUsername,
  required List<UserCollection> Function() readCollections,
  required CollectionCoverage? Function() readCoverage,
  required bool Function() isMounted,
  required VoidCallback onChoose,
  required VoidCallback onExport,
  required VoidCallback onFinished,
  required ValueChanged<SnackBar> showSnackBar,
}) async {
  final owner = readUsername();
  onChoose();
  try {
    final box =
        exportButtonKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    final action = await showModalBottomSheet<_ExportAction>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                readCoverage()?.isComplete == false ? '导出已加载收藏' : '导出全部收藏',
              ),
              subtitle: Text(
                readCoverage()?.isComplete == false
                    ? readCoverage()!.notice
                    : '包含评分、短评、标签及隐私标记',
              ),
            ),
            ListTile(
              leading: const AnimeIcon(Icons.save_alt_rounded),
              title: const Text('另存为 JSON'),
              subtitle: const Text('选择保存位置'),
              onTap: () => Navigator.pop(context, _ExportAction.save),
            ),
            ListTile(
              leading: const AnimeIcon(Icons.share_rounded),
              title: const Text('分享收藏文件'),
              onTap: () => Navigator.pop(context, _ExportAction.share),
            ),
          ],
        ),
      ),
    );
    if (action == null || !isMounted() || owner != readUsername()) return;
    onExport();
    final now = DateTime.now();
    final stamp = formatFileStamp(now);
    final safeUsername = readUsername().replaceAll(
      RegExp(r'[^a-zA-Z0-9_-]'),
      '_',
    );
    final filename = 'MuBangumi_${safeUsername}_$stamp.json';
    final bytes = await compute(encodeCollectionExport, (
      at: now,
      username: owner,
      items: readCollections(),
      coverage: readCoverage(),
    ));
    if (!isMounted() || owner != readUsername()) return;
    if (action == _ExportAction.share) {
      await Share.shareXFiles(
        [XFile.fromData(bytes, mimeType: 'application/json')],
        fileNameOverrides: [filename],
        subject: 'MuBangumi 收藏数据',
        sharePositionOrigin: origin,
      );
    } else {
      final destination = await FilePicker.platform.saveFile(
        dialogTitle: '保存收藏数据',
        fileName: filename,
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: bytes,
        lockParentWindow: true,
      );
      if (destination == null || !isMounted()) return;
      showSnackBar(const SnackBar(content: Text('收藏数据已保存到所选位置')));
    }
  } catch (error) {
    if (!isMounted()) return;
    showSnackBar(SnackBar(content: Text('导出失败：$error')));
  } finally {
    if (isMounted()) {
      onFinished();
    }
  }
}
