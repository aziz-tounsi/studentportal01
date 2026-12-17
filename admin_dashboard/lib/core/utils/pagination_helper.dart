import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Immutable pagination computation result that never mutates widget state
/// during `build()` and always produces valid `sublist` bounds.
class PaginatedSlice<T> {
  final int currentPage;
  final int displayPage;
  final int totalPages;
  final int totalItems;
  final int startIndex;
  final int endIndex;
  final List<T> items;

  const PaginatedSlice({
    required this.currentPage,
    required this.displayPage,
    required this.totalPages,
    required this.totalItems,
    required this.startIndex,
    required this.endIndex,
    required this.items,
  });

  bool get hasPrev => displayPage > 1;
  bool get hasNext => displayPage < totalPages;
  int get prevPage => currentPage - 1;
  int get nextPage => currentPage + 1;
}

/// Safely slices [items] for either 1-based (`zeroIndexed: false`) or 0-based
/// (`zeroIndexed: true`) pagination state without ever throwing `RangeError` or
/// mutating state during `build()`.
PaginatedSlice<T> paginateItems<T>(
  List<T> items, {
  required int page,
  required int perPage,
  bool zeroIndexed = false,
}) {
  final meta = paginateCount(
    items.length,
    page: page,
    perPage: perPage,
    zeroIndexed: zeroIndexed,
  );
  return PaginatedSlice<T>(
    currentPage: meta.currentPage,
    displayPage: meta.displayPage,
    totalPages: meta.totalPages,
    totalItems: meta.totalItems,
    startIndex: meta.startIndex,
    endIndex: meta.endIndex,
    items: items.sublist(meta.startIndex, meta.endIndex),
  );
}

/// Computes pagination metadata from an item count without needing the list.
PaginatedSlice<Never> paginateCount(
  int totalItems, {
  required int page,
  required int perPage,
  bool zeroIndexed = false,
}) {
  final safeCount = totalItems < 0 ? 0 : totalItems;
  final showAll = perPage <= 0;
  final totalPages = showAll || safeCount == 0 ? 1 : (safeCount / perPage).ceil();
  if (zeroIndexed) {
    final safePage = page.clamp(0, totalPages - 1);
    final start = showAll ? 0 : (safePage * perPage).clamp(0, safeCount);
    final end = showAll ? safeCount : (start + perPage).clamp(start, safeCount);
    return PaginatedSlice<Never>(
      currentPage: safePage,
      displayPage: safePage + 1,
      totalPages: totalPages,
      totalItems: safeCount,
      startIndex: start,
      endIndex: end,
      items: const <Never>[],
    );
  }
  final safePage = page.clamp(1, totalPages);
  final start = showAll ? 0 : ((safePage - 1) * perPage).clamp(0, safeCount);
  final end = showAll ? safeCount : (start + perPage).clamp(start, safeCount);
  return PaginatedSlice<Never>(
    currentPage: safePage,
    displayPage: safePage,
    totalPages: totalPages,
    totalItems: safeCount,
    startIndex: start,
    endIndex: end,
    items: const <Never>[],
  );
}

/// Shared bottom pagination bar for admin tables and card lists.
class AdminPaginationBar extends StatelessWidget {
  final PaginatedSlice<dynamic> slice;
  final int itemsPerPage;
  final List<int> perPageOptions;
  final ValueChanged<int> onItemsPerPageChanged;
  final ValueChanged<int> onPageChanged;
  final Color? backgroundColor;
  final BorderRadius? borderRadius;

  const AdminPaginationBar({
    super.key,
    required this.slice,
    required this.itemsPerPage,
    required this.perPageOptions,
    required this.onItemsPerPageChanged,
    required this.onPageChanged,
    this.backgroundColor,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    final effectivePerPage =
        perPageOptions.contains(itemsPerPage) ? itemsPerPage : perPageOptions.first;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: BoxDecoration(
        color: backgroundColor ?? const Color(0xFFFAFAFB),
        border: Border(top: BorderSide(color: AppColors.border.withOpacity(0.3))),
        borderRadius: borderRadius ??
            const BorderRadius.only(
              bottomLeft: Radius.circular(8),
              bottomRight: Radius.circular(8),
            ),
      ),
      child: Row(
        children: [
          Text(
            'Afficher par ',
            style: TextStyle(fontSize: 12, color: AppColors.textTertiary),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                value: effectivePerPage,
                isDense: true,
                borderRadius: BorderRadius.circular(10),
                dropdownColor: Colors.white,
                elevation: 4,
                menuMaxHeight: 200,
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 14,
                  color: AppColors.textTertiary,
                ),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
                items: perPageOptions
                    .map(
                      (v) => DropdownMenuItem(
                        value: v,
                        child: Text(
                          v == -1 ? 'All' : '$v',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) onItemsPerPageChanged(v);
                },
              ),
            ),
          ),
          const Spacer(),
          Text(
            'Page ${slice.displayPage} sur ${slice.totalPages}',
            style: TextStyle(fontSize: 12, color: AppColors.textTertiary),
          ),
          const SizedBox(width: 12),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Material(
                  color: Colors.transparent,
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(5)),
                  child: InkWell(
                    onTap: slice.hasPrev ? () => onPageChanged(slice.prevPage) : null,
                    borderRadius: const BorderRadius.horizontal(left: Radius.circular(5)),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.chevron_left,
                        size: 18,
                        color: slice.hasPrev ? AppColors.textSecondary : AppColors.textTertiary,
                      ),
                    ),
                  ),
                ),
                Container(width: 1, height: 24, color: AppColors.border),
                Material(
                  color: Colors.transparent,
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(5)),
                  child: InkWell(
                    onTap: slice.hasNext ? () => onPageChanged(slice.nextPage) : null,
                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(5)),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: slice.hasNext ? AppColors.textSecondary : AppColors.textTertiary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
