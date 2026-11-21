import 'package:flutter/material.dart';

import '../../../core/insights/collection_year_review.dart';
import '../../../core/theme/anime_icon.dart';
import '../../../models/bangumi_models.dart';
import 'collection_stats_memories.dart';

Future<void> showCollectionStatsMemoriesSheet(
  BuildContext context, {
  required String title,
  required Iterable<UserCollection> items,
  required CollectionMemoryOrder Function() readOrder,
  required void Function(BuildContext context, Subject subject) onOpenSubject,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 850),
  builder: (_) => FractionallySizedBox(
    heightFactor: .9,
    child: _MemoriesSheet(
      title: title,
      items: items.toList(),
      order: readOrder(),
      onOpenSubject: onOpenSubject,
    ),
  ),
);

class _MemoriesSheet extends StatefulWidget {
  const _MemoriesSheet({
    required this.title,
    required this.items,
    required this.order,
    required this.onOpenSubject,
  });
  final String title;
  final List<UserCollection> items;
  final CollectionMemoryOrder order;
  final void Function(BuildContext context, Subject subject) onOpenSubject;

  @override
  State<_MemoriesSheet> createState() => _MemoriesSheetState();
}

class _MemoriesSheetState extends State<_MemoriesSheet> {
  final _search = TextEditingController();
  late CollectionMemoryOrder _order = widget.order;
  late List<UserCollection> _items = collectionMemories(
    widget.items,
    order: _order,
  );

  void _filter() => setState(() {
    _items = collectionMemories(
      widget.items,
      order: _order,
      query: _search.text,
    );
  });

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        0,
        18,
        MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: keyboard ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: keyboard
                      ? Theme.of(context).textTheme.titleMedium
                      : Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: '关闭记录',
                onPressed: () => Navigator.pop(context),
                icon: const AnimeIcon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            onChanged: (_) => _filter(),
            decoration: InputDecoration(
              hintText: '搜索作品、标签或短评',
              prefixIcon: const AnimeIcon(Icons.search_rounded),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      onPressed: () {
                        _search.clear();
                        _filter();
                      },
                      icon: const AnimeIcon(Icons.close_rounded),
                    ),
            ),
          ),
          if (!keyboard)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${_items.length} / ${widget.items.length} 条记录'),
                DropdownButton<CollectionMemoryOrder>(
                  borderRadius: BorderRadius.circular(16),
                  dropdownColor: Theme.of(context).colorScheme.surface,
                  value: _order,
                  items: [
                    for (final order in CollectionMemoryOrder.values)
                      DropdownMenuItem(value: order, child: Text(order.label)),
                  ],
                  onChanged: (order) {
                    if (order != null) {
                      _order = order;
                      _filter();
                    }
                  },
                ),
              ],
            ),
          Expanded(
            child: _items.isEmpty
                ? const Center(child: Text('没有匹配的收藏记录'))
                : ListView.separated(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: _items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    padding: const EdgeInsets.only(bottom: 18),
                    itemBuilder: (context, index) {
                      final item = _items[index];
                      return CollectionStatsMemoryCard(
                        item: item,
                        showFullComment: true,
                        onTap: () =>
                            widget.onOpenSubject(context, item.subject),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
