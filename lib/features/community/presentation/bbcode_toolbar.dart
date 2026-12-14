import 'package:flutter/material.dart';

void applyBbCode(
  TextEditingController controller, {
  required String tag,
  String? closingTag,
}) {
  final text = controller.text;
  final selection = controller.selection;
  final rawStart = selection.isValid ? selection.start : text.length;
  final rawEnd = selection.isValid ? selection.end : text.length;
  final start = rawStart.clamp(0, text.length).toInt();
  final end = rawEnd.clamp(start, text.length).toInt();
  final open = '[$tag]';
  final close = closingTag ?? '[/$tag]';
  final selected = text.substring(start, end);
  final replacement = '$open$selected$close';
  final cursorStart = start + open.length;
  controller.value = TextEditingValue(
    text: text.replaceRange(start, end, replacement),
    selection: selected.isEmpty
        ? TextSelection.collapsed(offset: cursorStart)
        : TextSelection(
            baseOffset: cursorStart,
            extentOffset: cursorStart + selected.length,
          ),
  );
}

class BbCodeToolbar extends StatelessWidget {
  const BbCodeToolbar({
    super.key,
    required this.controller,
    this.enabled = true,
    this.onChanged,
  });

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback? onChanged;

  void _apply(String tag) {
    applyBbCode(controller, tag: tag);
    onChanged?.call();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !enabled,
    child: Opacity(
      opacity: enabled ? 1 : .5,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _BbButton(label: 'B', tooltip: '粗体', onTap: () => _apply('b')),
            _BbButton(label: 'I', tooltip: '斜体', onTap: () => _apply('i')),
            _BbButton(label: 'U', tooltip: '下划线', onTap: () => _apply('u')),
            _BbButton(label: 'S', tooltip: '删除线', onTap: () => _apply('s')),
            _BbButton(label: '链接', tooltip: '链接', onTap: () => _apply('url')),
            _BbButton(label: '图片', tooltip: '图片', onTap: () => _apply('img')),
            _BbButton(label: '引用', tooltip: '引用', onTap: () => _apply('quote')),
            PopupMenuButton<String>(
              tooltip: '文字颜色',
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text('颜色'),
              ),
              onSelected: (color) {
                applyBbCode(
                  controller,
                  tag: 'color=$color',
                  closingTag: 'color',
                );
                onChanged?.call();
              },
              itemBuilder: (_) => [
                for (final entry in const {
                  'red': '红色',
                  'green': '绿色',
                  'blue': '蓝色',
                  'orange': '橙色',
                  'purple': '紫色',
                }.entries)
                  PopupMenuItem(value: entry.key, child: Text(entry.value)),
              ],
            ),
            PopupMenuButton<String>(
              tooltip: '文字对齐',
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Text('对齐'),
              ),
              onSelected: (value) {
                applyBbCode(
                  controller,
                  tag: 'align=$value',
                  closingTag: 'align',
                );
                onChanged?.call();
              },
              itemBuilder: (_) => [
                for (final entry in const {
                  'left': '左对齐',
                  'center': '居中',
                  'right': '右对齐',
                }.entries)
                  PopupMenuItem(value: entry.key, child: Text(entry.value)),
              ],
            ),
            _BbButton(
              label: '剧透',
              tooltip: '剧透遮罩',
              onTap: () => _apply('mask'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _BbButton extends StatelessWidget {
  const _BbButton({
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Tooltip(
      message: tooltip,
      child: ActionChip(
        visualDensity: VisualDensity.compact,
        label: Text(label),
        onPressed: onTap,
      ),
    ),
  );
}
