import 'package:flutter/material.dart';

import '../core/theme/anime_icon.dart';
import '../features/anime_appreciation/room_host_page.dart';
import '../features/anime_scene/presentation/anime_scene_page.dart';
import '../features/tier_print/tier_print_page.dart';
import '../widgets/app_ui.dart';

class ExperimentalFeaturesPage extends StatelessWidget {
  const ExperimentalFeaturesPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('实验性功能')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('提前体验正在完善的新功能。', style: TextStyle(color: Colors.grey)),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.all(18),
            leading: const AnimeIcon(Icons.document_scanner_outlined),
            title: const Text('截图识番'),
            subtitle: const Text('用动画截图查找番剧、集数和画面时间'),
            trailing: const AnimeIcon(Icons.chevron_right),
            onTap: () => pushPage<void>(context, const AnimeScenePage()),
          ),
        ),
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.all(18),
            leading: const AnimeIcon(Icons.content_cut),
            title: const Text('从夯到拉 · 打印工坊'),
            subtitle: const Text('季度 / 全年封面裁剪页与同尺寸排行榜底板'),
            trailing: const AnimeIcon(Icons.chevron_right),
            onTap: () => pushPage<void>(context, const TierPrintPage()),
          ),
        ),
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.all(18),
            leading: const AnimeIcon(Icons.movie_filter_outlined),
            title: const Text('番剧鉴赏 · 番键会'),
            subtitle: const Text('选番、扫码入场、匿名评分和短评'),
            trailing: const AnimeIcon(Icons.chevron_right),
            onTap: () => pushPage<void>(context, const RoomHostPage()),
          ),
        ),
      ],
    ),
  );
}
