import 'dart:io';

import 'package:banjian_server/banjian_server.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/anime_icon.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/ascii_refresh.dart';
import '../../widgets/brand_qr.dart';
import 'room_admin_page.dart';
import 'room_feedback.dart';
import 'room_host.dart';
import 'room_participation_page.dart';
import 'room_status_chip.dart';
import 'room_subject_picker.dart';
import 'room_wifi_share.dart';

class RoomHostPage extends ConsumerStatefulWidget {
  const RoomHostPage({super.key});
  @override
  ConsumerState<RoomHostPage> createState() => _RoomHostPageState();
}

class _RoomHostPageState extends ConsumerState<RoomHostPage> {
  final _hostLoading = GlobalKey<AsciiRefreshState>();
  bool _remote = false, _working = false;
  String? _address;
  final _server = TextEditingController(), _password = TextEditingController();
  @override
  void dispose() {
    _server.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool animate = false,
  }) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      if (animate && _hostLoading.currentState != null) {
        await _hostLoading.currentState!.refresh(
          initial: !ref.read(roomHostProvider).running,
          task: () async {
            try {
              await action();
            } catch (error) {
              if (mounted) roomMessage(context, error);
              rethrow;
            }
          },
        );
      } else {
        await action();
      }
    } catch (e) {
      if (mounted) roomMessage(context, e);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<String?> _input(
    String title, {
    String initial = '',
    int maxLength = 80,
  }) => showTextInputDialog(
    context,
    title: title,
    initialValue: initial,
    maxLength: maxLength,
  );

  Future<void> _invite(RoomHost host) async {
    if (_working) return;
    // A freshly started service has no activity yet; create one on the way.
    String? title;
    if (!host.history.any((v) => v['ended'] != true)) {
      title = await _input('先创建番键会', initial: '今晚的番键会');
      if (title == null || title.isEmpty || !mounted) return;
    }
    setState(() => _working = true);
    late RoomInvite invite;
    try {
      if (title != null) await host.command('create', {'title': title});
      invite = await host.prepareInvite(preferred: _address);
    } catch (e) {
      if (mounted) roomMessage(context, e);
      return;
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (!mounted) return;
    final e = host.event;
    if (e == null) return;
    final lan = !host.remote && isPrivateLanHost(invite.base.host);
    Widget joinCode(double size) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (lan) ...[
          Text('② 连上后扫码参与', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 12),
        ],
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(12),
          child: BrandQr(data: invite.url, size: size),
        ),
      ],
    );
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final current = ref.watch(roomHostProvider).event;
          if (current?['id'] != invite.eventId || current?['ended'] == true) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('这张二维码对应的活动已结束或已切换'),
                    const SizedBox(height: 12),
                    const Text('请关闭后重新点击「邀请参与」，获取当前活动的二维码。'),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ),
            );
          }
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    e['title'],
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text('扫码加入 · 有名入场，匿名评分'),
                  const SizedBox(height: 20),
                  if (!lan)
                    joinCode(230)
                  else
                    LayoutBuilder(
                      builder: (context, box) => box.maxWidth >= 520
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Expanded(
                                  child: RoomWifiJoinCard(qrSize: 200),
                                ),
                                const SizedBox(width: 24),
                                Expanded(child: joinCode(200)),
                              ],
                            )
                          : Column(
                              children: [
                                const RoomWifiJoinCard(),
                                const SizedBox(height: 24),
                                joinCode(230),
                              ],
                            ),
                    ),
                  const SizedBox(height: 16),
                  SelectableText(invite.url, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      FilledButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: invite.url),
                          );
                          if (context.mounted) roomMessage(context, '已复制参与链接');
                        },
                        icon: const AnimeIcon(Icons.copy),
                        label: const Text('复制链接'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          Navigator.pop(context);
                          openRoomInvite(this.context, invite);
                        },
                        child: const Text('本机参与'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    host.remote
                        ? '此链接可通过网络参与，不包含管理密码。'
                        : !isPrivateLanHost(invite.base.host)
                        ? '当前仅支持本机参与。请连接 Wi-Fi / 开启热点后重新分享二维码。'
                        : '对方先用系统相机扫 ① 加入网络，再扫 ② 参与：MuBangumi 自动寻找可用地址，其他扫码工具直接进入网页。参与二维码只包含参与权限。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openWeb(RoomHost host) async {
    await launchUrl(
      (_address == null ? host.base! : Uri.parse(_address!))
          .resolve('/admin')
          .replace(
            queryParameters: {
              'theme': Theme.of(context).brightness == Brightness.dark
                  ? 'dark'
                  : 'light',
            },
          ),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _openAdmin(RoomHost host) => pushPage<void>(
    context,
    RoomAdminPage(
      subjectPicker: (_) => const RoomSubjectPicker(),
      onInvite: () => _invite(host),
      onOpenWeb: () => _openWeb(host),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(roomHostProvider);
    final e = host.event;
    final disabled = host.busy || _working;
    final hasActive = host.history.any((v) => v['ended'] != true);
    if (_address != null && !host.addresses.contains(_address)) {
      _address = null;
    }
    final shareAddress = _address ?? host.addresses.firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: const Text('番剧鉴赏'),
        actions: [
          IconButton(
            onPressed: host.running
                ? () => _run(() async {
                    await host.refreshAddresses();
                    await host.refresh();
                  }, animate: true)
                : null,
            icon: const AnimeIcon(Icons.refresh),
            tooltip: '刷新地址和活动',
          ),
        ],
      ),
      body: AsciiRefresh(
        key: _hostLoading,
        initialRefresh: host.running,
        onRefresh: () async {
          if (host.running) {
            await host.refreshAddresses();
            await host.refresh(wait: true);
            if (host.error != null) throw StateError(host.error!);
          }
        },
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  children: [
                    AnimeIcon(
                      Icons.science_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    const Text('实验性功能 · 番键会'),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '把喜欢的番剧，放到一起聊',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text('服务设备保存活动。管理端可以是这台设备，也可以是另一台电脑。'),
                const SizedBox(height: 24),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      label: Text('本机局域网'),
                      icon: AnimeIcon(Icons.wifi),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('连接服务器'),
                      icon: AnimeIcon(Icons.cloud_outlined),
                    ),
                  ],
                  selected: {host.running ? host.remote : _remote},
                  onSelectionChanged: host.running || disabled
                      ? null
                      : (v) => setState(() => _remote = v.first),
                ),
                const SizedBox(height: 16),
                if (!host.running && _remote) ...[
                  TextField(
                    controller: _server,
                    decoration: const InputDecoration(
                      labelText: '服务器地址',
                      hintText: 'https://banjian.example.com',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: '服务器管理密码'),
                  ),
                  const SizedBox(height: 8),
                  const Text('连接部署好的番键会服务。手机关闭后，在线活动仍由服务器承载。'),
                ],
                if (!host.running) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: disabled
                        ? null
                        : () => _run(() async {
                            if (_remote) {
                              await host.connectRemote(
                                Uri.parse(_server.text.trim()),
                                _password.text,
                              );
                            } else {
                              await host.start();
                            }
                          }, animate: true),
                    icon: disabled
                        ? const AnimeIcon(Icons.movie_outlined, size: 18)
                        : AnimeIcon(
                            _remote
                                ? Icons.cloud_sync_outlined
                                : Icons.play_arrow,
                          ),
                    label: Text(_remote ? '连接管理服务' : '启动局域网服务'),
                  ),
                  const SizedBox(height: 12),
                  const Text('局域网模式请保持服务设备开机、联网。热点需在系统设置中开启。'),
                  if (Platform.isIOS)
                    const Text('iOS 当前支持参与和远程管理，本机服务请使用 Android 或 Windows。'),
                ],
                if (host.error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      host.error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (host.running) ...[
                  if (e?['ended'] == true)
                    Card(
                      child: ListTile(
                        title: const Text('正在查看已结束的活动'),
                        subtitle: const Text('历史活动不能邀请新参与者，请使用当前活动的新二维码。'),
                        trailing: host.history.any((v) => v['ended'] != true)
                            ? TextButton(
                                onPressed: () => _run(
                                  () => host.refresh(
                                    eventId: host.history.firstWhere(
                                      (v) => v['ended'] != true,
                                    )['id'],
                                  ),
                                ),
                                child: const Text('返回当前活动'),
                              )
                            : null,
                      ),
                    ),
                  if (host.networkNotice != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(host.networkNotice!),
                    ),
                  if (host.hasPendingCommand)
                    Card(
                      child: ListTile(
                        title: const Text('有一项管理操作尚未确认'),
                        subtitle: const Text('先核对上次操作，避免重复添加或切换轮次。'),
                        trailing: TextButton(
                          onPressed: disabled
                              ? null
                              : () => _run(host.retryCommand),
                          child: const Text('核对'),
                        ),
                      ),
                    ),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const AnimeIcon(
                                Icons.circle,
                                color: Colors.green,
                                size: 10,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                host.remote ? '已连接在线服务器' : '局域网服务运行中',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            host.remote
                                ? '在线参与地址'
                                : _address == null
                                ? '自动推荐 · ${host.addressLabel(shareAddress ?? '')}'
                                : '已选择 · ${host.addressLabel(shareAddress ?? '')}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 6),
                          SelectableText(shareAddress ?? ''),
                          if (!host.remote &&
                              (shareAddress?.startsWith('http://127.') ??
                                  false))
                            const Text(
                              '尚未找到可分享的局域网地址。请连接 Wi-Fi 或开启热点；当前仅本机可进入。',
                            ),
                          if (!host.remote)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                '直接点击「邀请参与」即可。MuBangumi 扫码会自动尝试备选地址；系统相机等扫码工具使用上方地址。',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          if (host.addresses.length > 1)
                            ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: const Text('连接问题 / 切换网络'),
                              children: [
                                DropdownButtonFormField<String>(
                                  borderRadius: BorderRadius.circular(16),
                                  dropdownColor: Theme.of(
                                    context,
                                  ).colorScheme.surface,
                                  key: ValueKey(shareAddress),
                                  isExpanded: true,
                                  initialValue: shareAddress,
                                  items: host.addresses
                                      .map(
                                        (a) => DropdownMenuItem(
                                          value: a,
                                          child: Text(
                                            '${host.addressLabel(a)} · $a',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) =>
                                      setState(() => _address = v),
                                  decoration: const InputDecoration(
                                    labelText: '网页参与使用的地址',
                                  ),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _address = null),
                                  child: const Text('恢复自动推荐'),
                                ),
                              ],
                            ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            children: [
                              FilledButton.icon(
                                onPressed: () => _openAdmin(host),
                                icon: const AnimeIcon(Icons.dashboard_outlined),
                                label: const Text('进入管理'),
                              ),
                              OutlinedButton.icon(
                                // Viewing an ended activity while another is
                                // live must not create a second one.
                                onPressed:
                                    disabled ||
                                        (e?['ended'] == true && hasActive)
                                    ? null
                                    : () => _invite(host),
                                icon: const AnimeIcon(Icons.qr_code),
                                label: const Text('邀请参与'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          if (host.password != null) ...[
                            const Text('管理密码 · 仅分享给主持人'),
                            const SizedBox(height: 6),
                            SelectableText(
                              host.password!,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            const Text('服务重启会更换管理密码。参与二维码不含此密码。'),
                          ],
                          const SizedBox(height: 12),
                          const Text(
                            '关闭管理网页不会停止活动。若同网设备无法访问，请检查网卡、防火墙或 Wi-Fi 客户端隔离。',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                          TextButton(
                            onPressed: disabled
                                ? null
                                : () => _run(() async {
                                    final yes = await showConfirmDialog(
                                      context,
                                      title: host.remote ? '断开管理连接？' : '停止服务？',
                                      content: host.remote
                                          ? '服务器中的活动会继续运行。'
                                          : '参与端将断开，已确认数据保留；可以稍后重新启动恢复。',
                                    );
                                    if (yes) await host.stop();
                                  }),
                            child: Text(host.remote ? '断开管理连接' : '停止本机服务'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (e != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e['title'],
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${e['ended'] == true ? '已结束' : '进行中'} · ${(e['rounds'] as List).length} 部番剧 · ${e['memberCount']} 人已入场',
                            ),
                            const SizedBox(height: 16),
                            if (e['ended'] != true)
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: disabled
                                        ? null
                                        : () => pushPage<void>(
                                            context,
                                            const RoomSubjectPicker(),
                                          ),
                                    icon: const AnimeIcon(Icons.playlist_add),
                                    label: const Text('添加番剧 / 导入收藏'),
                                  ),
                                  OutlinedButton(
                                    onPressed: () => _invite(host),
                                    child: const Text('分享参与入口'),
                                  ),
                                ],
                              ),
                            for (final r in e['rounds'] as List)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(r['subject']['title']),
                                subtitle: Text(RoomStatusChip.label(r['status'])),
                                trailing:
                                    r['status'] == 'waiting' &&
                                        e['ended'] != true
                                    ? TextButton(
                                        onPressed: disabled
                                            ? null
                                            : () => _run(
                                                () => host.command('start', {
                                                  'round': r['id'],
                                                }),
                                              ),
                                        child: const Text('开始'),
                                      )
                                    : null,
                              ),
                            const Text(
                              '评分开关、匿名短评管理、统计、导出和结束活动，请进入管理页面。',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                            if ((e['rounds'] as List).any(
                              (r) => (r['subject']['cover'] as String? ?? '')
                                  .isEmpty,
                            ))
                              TextButton.icon(
                                onPressed: disabled
                                    ? null
                                    : () => _run(() async {
                                        await host.api!.request(
                                          'repair-covers',
                                          {'event': e['id']},
                                        );
                                        if (context.mounted) {
                                          roomMessage(
                                            context,
                                            '正在后台补齐封面，请保持服务设备联网',
                                          );
                                        }
                                      }),
                                icon: const AnimeIcon(Icons.image_outlined),
                                label: const Text('重试补全封面'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (e == null || !hasActive)
                    FilledButton.icon(
                      onPressed: disabled
                          ? null
                          : () => _run(() async {
                              final name = await _input(
                                '创建番键会',
                                initial: '今晚的番键会',
                              );
                              if (name != null && name.isNotEmpty) {
                                await host.command('create', {'title': name});
                              }
                            }),
                      icon: const AnimeIcon(Icons.add),
                      label: const Text('创建新活动'),
                    ),
                  const SizedBox(height: 24),
                  Text('历史活动', style: Theme.of(context).textTheme.titleMedium),
                  for (final item in host.history)
                    ListTile(
                      title: Text(item['title']),
                      subtitle: Text(
                        '${item['ended'] == true ? '已结束' : '进行中'} · ${item['rounds']} 部番剧',
                      ),
                      trailing: const AnimeIcon(Icons.chevron_right),
                      onTap: () =>
                          _run(() => host.refresh(eventId: item['id'])),
                    ),
                ],
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  onPressed: () async {
                    final raw = await _input('粘贴参与链接', maxLength: 2048);
                    if (raw == null || !context.mounted) return;
                    final target = RoomInvite.parse(raw);
                    if (target == null) {
                      roomMessage(context, '请粘贴完整番键会邀请链接');
                      return;
                    }
                    await openRoomInvite(context, target);
                  },
                  icon: const AnimeIcon(Icons.link),
                  label: const Text('通过邀请链接参与'),
                ),
                const ParticipationReturnTile(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
