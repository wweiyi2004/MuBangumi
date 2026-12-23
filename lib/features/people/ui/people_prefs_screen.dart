import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/koma_theme.dart';
import '../../../core/widgets/koma_ui.dart';
import '../data/people_prefs_repository.dart';

/// Local user notes & blocklist management screen.
class PeoplePrefsScreen extends ConsumerWidget {
  const PeoplePrefsScreen({super.key});

  Future<void> _addOrEditDialog(
    BuildContext context,
    WidgetRef ref, {
    LocalPersonPref? existing,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _PeoplePrefDialog(existing: existing),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KomaColors.of(context);
    final prefs = ref.watch(peoplePrefsProvider).values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('备注与屏蔽名单'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: c.accent,
        foregroundColor: Colors.white,
        onPressed: () => _addOrEditDialog(context, ref),
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('添加用户'),
      ),
      body: prefs.isEmpty
          ? Center(
              child: Text(
                '暂无本地备注或屏蔽记录',
                style: TextStyle(color: c.inkMuted),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: prefs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, idx) {
                final item = prefs[idx];
                return KomaCard(
                  padding: const EdgeInsets.all(12),
                  onTap: () => _addOrEditDialog(context, ref, existing: item),
                  child: Row(
                    children: [
                      Icon(
                        item.blocked
                            ? Icons.block_rounded
                            : Icons.sticky_note_2_outlined,
                        color: item.blocked ? c.danger : c.epBlue,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '@${item.username}',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                            if (item.note.isNotEmpty)
                              Text(
                                item.note,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: c.inkSecondary,
                                ),
                              ),
                            if (item.blocked)
                              Text(
                                '已屏蔽社区发言与动态',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: c.danger,
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.delete_outline, color: c.inkMuted),
                        onPressed: () => ref
                            .read(peoplePrefsProvider.notifier)
                            .remove(item.username),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _PeoplePrefDialog extends ConsumerStatefulWidget {
  const _PeoplePrefDialog({this.existing});

  final LocalPersonPref? existing;

  @override
  ConsumerState<_PeoplePrefDialog> createState() => _PeoplePrefDialogState();
}

class _PeoplePrefDialogState extends ConsumerState<_PeoplePrefDialog> {
  late final TextEditingController _userCtrl;
  late final TextEditingController _noteCtrl;
  late bool _blocked;

  @override
  void initState() {
    super.initState();
    _userCtrl = TextEditingController(text: widget.existing?.username ?? '');
    _noteCtrl = TextEditingController(text: widget.existing?.note ?? '');
    _blocked = widget.existing?.blocked ?? false;
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    return AlertDialog(
      title: Text(existing == null ? '添加备注 / 屏蔽用户' : '编辑 @${existing.username}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _userCtrl,
            enabled: existing == null,
            decoration: const InputDecoration(
              labelText: 'Bangumi 用户名（handle）',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: '本地备注（仅自己可见）',
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('屏蔽该用户的社区内容'),
            value: _blocked,
            onChanged: (v) => setState(() => _blocked = v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () async {
            final handle = _userCtrl.text.trim();
            if (handle.isEmpty) return;
            final notifier = ref.read(peoplePrefsProvider.notifier);
            await notifier.setNote(handle, _noteCtrl.text.trim());
            await notifier.setBlocked(handle, _blocked);
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
