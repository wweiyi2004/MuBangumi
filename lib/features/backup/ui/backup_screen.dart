import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/auth/auth_provider.dart';
import '../../../core/theme/koma_theme.dart';
import '../../../core/widgets/koma_ui.dart';
import '../../people/data/people_prefs_repository.dart';
import '../../rss/state/rss_controller.dart';
import '../../schedule/state/schedule_controller.dart';
import '../data/backup_archive.dart';
import '../data/backup_service.dart';

/// Backup & Restore screen compatible with both MuBangumi v2.x and v3.x JSON archives.
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _busy = false;
  BackupArchive? _previewArchive;
  BackupImportMode _mode = BackupImportMode.merge;

  Future<void> _exportBackup() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final user = ref.read(authProvider).user;
      final owner = BackupOwner(
        user?.id ?? 1,
        (user?.handle.isNotEmpty ?? false) ? user!.handle : 'local_user',
      );
      final archive =
          await ref.read(backupServiceProvider).exportArchive(owner: owner);
      final bytes = archive.encode();
      final dir = await getTemporaryDirectory();
      final ts = DateTime.now().toIso8601String().replaceAll(':', '-').substring(0, 19);
      final file = File('${dir.path}/mubangumi-backup-$ts.json');
      await file.writeAsBytes(bytes, flush: true);

      final shareOrigin = mounted ? komaShareOrigin(context) : null;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/json')],
          text: 'MuBangumi 本地数据备份',
          sharePositionOrigin: shareOrigin,
        ),
      );
    } on BackupException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickBackupFile() async {
    if (_busy) return;
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (picked.isEmpty) return;
      final f = picked.single;
      final path = f.path;
      if (path == null || path.isEmpty) return;
      final file = File(path);
      final len = await file.length();
      if (len > BackupArchive.maxBytes) {
        throw const BackupException('备份文件超过 16 MB 限制');
      }
      final bytes = await file.readAsBytes();
      final archive = BackupArchive.decode(bytes);
      if (!mounted) return;
      setState(() => _previewArchive = archive);
    } on BackupException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取备份失败：$e')),
      );
    }
  }

  Future<void> _confirmImport() async {
    final archive = _previewArchive;
    if (archive == null || _busy) return;
    setState(() => _busy = true);
    try {
      final activeAccount = ref.read(authProvider).accountKey;
      final summary = await ref.read(backupServiceProvider).importArchive(
            archive,
            mode: _mode,
            targetAccountKey: activeAccount.isNotEmpty ? activeAccount : null,
          );
      await ref.read(scheduleProvider.notifier).loadSeason(
            ref.read(scheduleProvider).season,
          );
      await ref.read(rssProvider.notifier).reload();
      await ref.read(peoplePrefsProvider.notifier).reload();
      if (!mounted) return;
      setState(() => _previewArchive = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '导入成功：新番 ${summary.schedulesCount} 部 · RSS 源 ${summary.rssSourcesCount} 个 · 规则 ${summary.rssBindingsCount} 条 · 备注/屏蔽 ${summary.peopleCount} 条',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导入失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final preview = _previewArchive;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('本地数据备份与恢复'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          KomaCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '完全兼容 MuBangumi v2.x 与 v3.0 备份包',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '备份包含新番表、RSS 订阅与规则、本地备注与屏蔽及草稿，自动附带 SHA-256 完整性校验，绝不含账号 Token 或 Cookie。',
                  style: TextStyle(fontSize: 12.5, color: c.inkMuted),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: _busy ? null : _exportBackup,
                        icon: const Icon(Icons.ios_share_rounded),
                        label: const Text('导出 JSON 备份'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: _busy ? null : _pickBackupFile,
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('选择备份导入'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (preview != null) ...[
            const SizedBox(height: 16),
            KomaCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.verified_rounded, color: c.mint, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        'SHA-256 校验通过 · 导入预览',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '来源账号：@${preview.owner.username} · 导出时间：${preview.createdAt.toLocal().toString().substring(0, 16)}',
                    style: TextStyle(fontSize: 12, color: c.inkMuted),
                  ),
                  const SizedBox(height: 12),
                  for (final entry in preview.data.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Text(
                            entry.key.label,
                            style: TextStyle(fontSize: 13, color: c.ink),
                          ),
                          const Spacer(),
                          Text(
                            '${entry.value.length} 项',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.epBlue,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  SegmentedButton<BackupImportMode>(
                    segments: const [
                      ButtonSegment(
                        value: BackupImportMode.merge,
                        label: Text('合并导入（保留现有）'),
                      ),
                      ButtonSegment(
                        value: BackupImportMode.replace,
                        label: Text('覆盖替换'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (set) =>
                        setState(() => _mode = set.first),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _busy ? null : _confirmImport,
                      child: const Text('确认导入到本地数据库'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
