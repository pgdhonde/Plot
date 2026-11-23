import 'package:flutter/material.dart';

/// One filter in use, e.g. "Family: Rajesh Dhonde".
class ActiveFilter {
  const ActiveFilter(this.label, this.onRemove);
  final String label;
  final VoidCallback onRemove;
}

/// The filters in use as removable pills, with "Clear all" on the right.
/// Shows nothing when no filter is in use.
class ActiveFilters extends StatelessWidget {
  const ActiveFilters(
      {super.key, required this.filters, required this.onClearAll});

  final List<ActiveFilter> filters;
  final VoidCallback onClearAll;

  static const _fill = Color(0xFFE6EBFD);
  static const _ink = Color(0xFF2F4AA8);

  @override
  Widget build(BuildContext context) {
    if (filters.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final f in filters)
                  Material(
                    key: ValueKey('active-filter-${f.label}'),
                    color: _fill,
                    shape: const StadiumBorder(),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(f.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                    color: _ink)),
                          ),
                          const SizedBox(width: 2),
                          IconButton(
                            onPressed: f.onRemove,
                            tooltip: 'Remove ${f.label}',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                                minWidth: 32, minHeight: 32),
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.close,
                                size: 16, color: _ink),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          TextButton(
            key: const Key('clear-all-filters'),
            onPressed: onClearAll,
            child: const Text('Clear all',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
