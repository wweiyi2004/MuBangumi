import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api/koma_image_cache.dart';
import '../theme/koma_theme.dart';

/// Official Bangumi `(bgmNN)` / `(musume_NN)` / `(blake_NN)` smile resolver.
class BangumiSmilePart {
  final String text;
  final String? imageUrl;
  const BangumiSmilePart._({this.text = '', this.imageUrl});
  bool get isImage => imageUrl != null && imageUrl!.isNotEmpty;
}

class BangumiSmiles {
  BangumiSmiles._();

  static final RegExp tokenRe = RegExp(
    r'\((bgm|musume_|blake_)(\d{1,3})\)',
    caseSensitive: false,
  );

  /// Curated fan-favorite Bangumi smiles for quick picker bars.
  static const List<String> quickTokens = [
    '(bgm38)',
    '(bgm24)',
    '(bgm25)',
    '(bgm26)',
    '(bgm27)',
    '(bgm28)',
    '(bgm29)',
    '(bgm30)',
    '(bgm31)',
    '(bgm32)',
    '(bgm33)',
    '(bgm34)',
    '(bgm35)',
    '(bgm36)',
    '(bgm37)',
    '(bgm39)',
    '(bgm40)',
    '(bgm41)',
    '(bgm42)',
    '(bgm43)',
    '(bgm44)',
    '(bgm45)',
    '(bgm46)',
    '(bgm67)',
    '(bgm69)',
    '(bgm72)',
    '(bgm74)',
    '(bgm88)',
    '(bgm105)',
    '(bgm124)',
    '(bgm125)',
  ];

  static String? urlFor(String kind, int id) {
    final pack = kind.toLowerCase();
    final pad = id.toString().padLeft(2, '0');
    if (pack == 'musume_') {
      return 'https://lain.bgm.tv/img/smiles/musume/musume_$pad.gif';
    }
    if (pack == 'blake_') {
      return 'https://lain.bgm.tv/img/smiles/blake/blake_$pad.gif';
    }
    if (id >= 1 && id <= 23) {
      final ext = (id == 11 || id == 23) ? 'gif' : 'png';
      return 'https://lain.bgm.tv/img/smiles/bgm/$pad.$ext';
    }
    if (id >= 24 && id <= 125) {
      final tvPad = (id - 23).toString().padLeft(2, '0');
      return 'https://lain.bgm.tv/img/smiles/tv/$tvPad.gif';
    }
    if (id >= 200 && id <= 238) {
      return 'https://lain.bgm.tv/img/smiles/tv_vs/bgm_$id.png';
    }
    if (id >= 500 && id <= 529) {
      return 'https://lain.bgm.tv/img/smiles/tv_500/bgm_$id.gif';
    }
    return null;
  }

  static String? imageUrl(String rawToken) {
    final m = tokenRe.firstMatch(rawToken.trim());
    if (m == null || m.start != 0 || m.end != rawToken.trim().length) {
      return null;
    }
    return urlFor(m.group(1)!, int.parse(m.group(2)!));
  }

  static List<BangumiSmilePart> split(String text) {
    if (text.isEmpty) return const [];
    final parts = <BangumiSmilePart>[];
    var cursor = 0;
    for (final m in tokenRe.allMatches(text)) {
      if (m.start > cursor) {
        parts.add(BangumiSmilePart._(text: text.substring(cursor, m.start)));
      }
      final url = urlFor(m.group(1)!, int.parse(m.group(2)!));
      parts.add(BangumiSmilePart._(text: m.group(0)!, imageUrl: url));
      cursor = m.end;
    }
    if (cursor < text.length) {
      parts.add(BangumiSmilePart._(text: text.substring(cursor)));
    }
    return parts;
  }
}

/// Official Bangumi 贴贴 reaction mapping (API value -> bgm smile ID).
class BangumiReactionDef {
  final int value;
  final int smileId;
  const BangumiReactionDef(this.value, this.smileId);
  String get imageUrl => BangumiSmiles.urlFor('bgm', smileId)!;
}

const List<BangumiReactionDef> bangumiOfficialReactions = [
  BangumiReactionDef(0, 67),
  BangumiReactionDef(79, 63),
  BangumiReactionDef(54, 38),
  BangumiReactionDef(140, 124),
  BangumiReactionDef(62, 46),
  BangumiReactionDef(122, 106),
  BangumiReactionDef(104, 88),
  BangumiReactionDef(85, 69),
  BangumiReactionDef(90, 74),
];

/// Compact horizontal Bangumi `(bgm38)` smile picker bar for replies, posts & chat.
class BangumiSmilePickerBar extends StatelessWidget {
  final ValueChanged<String> onPick;
  final double height;

  const BangumiSmilePickerBar({
    super.key,
    required this.onPick,
    this.height = 42,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        itemCount: BangumiSmiles.quickTokens.length,
        separatorBuilder: (_, _) => const SizedBox(width: 4),
        itemBuilder: (context, index) {
          final token = BangumiSmiles.quickTokens[index];
          final url = BangumiSmiles.imageUrl(token) ?? '';
          return Material(
            color: c.surfaceSubtle,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                HapticFeedback.selectionClick();
                onPick(token);
              },
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border, width: 0.6),
                ),
                alignment: Alignment.center,
                child: url.isNotEmpty
                    ? CachedNetworkImage(
                        cacheManager: KomaImageCacheManager.instance,
                        imageUrl: url,
                        width: 22,
                        height: 22,
                        memCacheWidth: 96,
                        memCacheHeight: 96,
                        fit: BoxFit.contain,
                        fadeInDuration: const Duration(milliseconds: 90),
                        errorWidget: (_, _, _) => Text(
                          token.replaceAll(RegExp(r'[^0-9]'), ''),
                          style: TextStyle(fontSize: 9.5, color: c.inkMuted),
                        ),
                      )
                    : Text(
                        token,
                        style: TextStyle(fontSize: 9, color: c.inkMuted),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}
