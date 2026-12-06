import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:go_router/go_router.dart';

import '../../../data/repositories/resource_repository.dart';
import '../../../data/repositories/tag_repository.dart';
import '../../../data/repositories/thumbnail_repository.dart';
import '../../../domain/core/result.dart';
import '../../../domain/models/resource_query.dart';
import '../../../domain/models/resource.dart';
import '../../../domain/use_cases/filter_resources_by_tags_use_case.dart';
import '../../core/view_models/base_view_model.dart';
import '../../core/navigation/browse_position_session.dart';
import 'view_models/home_view_model.dart';
import 'widgets/filter_bar.dart';
import 'widgets/resource_grid.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.initialTagId});

  final String? initialTagId;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final HomeViewModel _viewModel;
  bool _isSearchActive = false;
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _scrollController = ScrollController();
  final _positionSession = BrowsePositionSession();
  bool _restorePending = false;
  bool _restoringLoadedItems = false;
  bool _resetPositionOnNextLoad = false;

  static const _homeLocationKey = 'home-resource-library';

  @override
  void initState() {
    super.initState();
    _viewModel = HomeViewModel(
      resourceRepository: context.read<ResourceRepository>(),
      thumbnailRepository: context.read<ThumbnailRepository>(),
      tagRepository: context.read<TagRepository>(),
      filterResourcesByTags: FilterResourcesByTagsUseCase(
        context.read<ResourceRepository>(),
      ),
      initialTagId: widget.initialTagId,
    );
    _viewModel.addListener(_onStateChanged);
    _viewModel.initialize();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    _positionSession.clear();
    _viewModel.removeListener(_onStateChanged);
    _viewModel.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (_viewModel.state == UiState.loading) {
      if (_resetPositionOnNextLoad) {
        _positionSession.remove(_homeLocationKey);
        _restorePending = false;
        _resetPositionOnNextLoad = false;
      } else if (_scrollController.hasClients) {
        _saveHomePosition();
        _restorePending = true;
      }
    }
    setState(() {});
    _scheduleHomePositionRestore();
  }

  void _openSearch() {
    setState(() => _isSearchActive = true);
    _searchFocusNode.requestFocus();
  }

  void _closeSearch() {
    setState(() {
      _isSearchActive = false;
      _searchController.clear();
    });
    _resetHomePosition();
    _viewModel.setSearchQuery('');
  }

  void _enterMultiSelect() {
    _closeSearch();
    _viewModel.enterMultiSelectMode();
  }

  Future<void> _batchDeleteResources() async {
    final count = _viewModel.selectedCount;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认批量删除'),
        content: Text('确定要删除选中的 $count 个资源吗？此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final result = await _viewModel.batchDeleteSelectedResources();
    if (mounted) {
      switch (result) {
        case Ok(:final value):
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '已删除 ${value.deleted} 个资源${value.failed > 0 ? '，${value.failed} 个失败' : ''}',
              ),
            ),
          );
        case Err(:final error):
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final multiSelect = _viewModel.isMultiSelectMode;

    return Scaffold(
      appBar: AppBar(
        leading: multiSelect
            ? IconButton(
                icon: const Icon(Icons.close),
                tooltip: '退出多选',
                onPressed: _viewModel.exitMultiSelectMode,
              )
            : null,
        title: multiSelect
            ? Text('已选 ${_viewModel.selectedCount} 项')
            : const Text('资源库'),
        actions: multiSelect
            ? <Widget>[
                TextButton(
                  onPressed: _viewModel.toggleSelectAllVisible,
                  child: Text(_viewModel.isAllVisibleSelected ? '取消全选' : '全选'),
                ),
              ]
            : <Widget>[
                IconButton(
                  icon: const Icon(Icons.checklist),
                  tooltip: '多选',
                  onPressed: _enterMultiSelect,
                ),
                PopupMenuButton<ResourceSort>(
                  tooltip: '排序',
                  icon: const Icon(Icons.sort),
                  initialValue: _viewModel.sort,
                  onSelected: (sort) async {
                    if (sort == _viewModel.sort) return;
                    await _runQueryChange(() => _viewModel.setSort(sort));
                  },
                  itemBuilder: (context) => ResourceSort.values
                      .map(
                        (sort) => PopupMenuItem(
                          value: sort,
                          child: Row(
                            children: [
                              Expanded(child: Text(_resourceSortLabel(sort))),
                              if (_viewModel.sort == sort)
                                const Icon(Icons.check, size: 18),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
                if (_isSearchActive)
                  _buildSearchCapsule(theme)
                else
                  IconButton(
                    icon: const Icon(Icons.search),
                    tooltip: '搜索',
                    onPressed: _openSearch,
                  ),
              ],
      ),
      body: _buildBody(),
      bottomNavigationBar: multiSelect
          ? _buildMultiSelectBottomBar(theme)
          : null,
    );
  }

  String _resourceSortLabel(ResourceSort sort) => switch (sort) {
    ResourceSort.createdDesc => '添加时间：新到旧',
    ResourceSort.createdAsc => '添加时间：旧到新',
    ResourceSort.nameAsc => '名称：A 到 Z',
    ResourceSort.nameDesc => '名称：Z 到 A',
  };

  Widget _buildSearchCapsule(ThemeData theme) {
    return Container(
      height: 36,
      width: 220,
      margin: const EdgeInsets.only(right: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          Icon(
            Icons.search,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              autofocus: true,
              onChanged: (query) {
                _resetHomePosition();
                _viewModel.setSearchQuery(query);
              },
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText: '搜索资源...',
                hintStyle: TextStyle(
                  fontSize: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          GestureDetector(
            onTap: _closeSearch,
            child: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Icon(
                Icons.close,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMultiSelectBottomBar(ThemeData theme) {
    final count = _viewModel.selectedCount;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            const Spacer(),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: count > 0 ? _batchDeleteResources : null,
              icon: const Icon(Icons.delete_outline),
              label: Text('批量删除 ($count)'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    switch (_viewModel.state) {
      case UiState.idle:
      case UiState.loading:
        return const Center(child: CircularProgressIndicator());
      case UiState.error:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_viewModel.errorMessage ?? '加载失败'),
              if (_viewModel.canRetry) ...[
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _viewModel.retry,
                  child: const Text('重试'),
                ),
              ],
            ],
          ),
        );
      case UiState.success:
        return Column(
          children: [
            // 筛选栏（多选模式时隐藏）
            if (!_viewModel.isMultiSelectMode)
              FilterBar(
                customTags: _viewModel.customTags,
                selectedTagIds: _viewModel.selectedTagIds,
                isAllSelected: _viewModel.isAllSelected,
                isFavoriteSelected: _viewModel.isFavoriteSelected,
                filteredCount: _viewModel.loadedCount,
                totalCount: _viewModel.totalCount,
                hasActiveFilter: _viewModel.hasActiveFilter,
                onAllTap: () => _runQueryChange(_viewModel.selectAll),
                onFavoriteTap: () => _runQueryChange(_viewModel.selectFavorite),
                onTagTap: (tagId) =>
                    _runQueryChange(() => _viewModel.toggleTag(tagId)),
              ),
            // 资源网格
            Expanded(
              child: ResourceGrid(
                resources: _viewModel.resources,
                thumbnailPaths: _viewModel.thumbnailPaths,
                favoriteResourceIds: _viewModel.favoriteResourceIds,
                onAddSource: () => context.go('/sources'),
                onFavoriteTap: _viewModel.toggleFavorite,
                isMultiSelectMode: _viewModel.isMultiSelectMode,
                selectedResourceIds: _viewModel.selectedResourceIds,
                onToggleSelection: _viewModel.toggleResourceSelection,
                hasMore: _viewModel.hasMore,
                isLoadingMore: _viewModel.isLoadingMore,
                loadMoreError: _viewModel.loadMoreError,
                onLoadMore: _viewModel.loadNextPage,
                controller: _scrollController,
                onResourceTap: _openResource,
              ),
            ),
          ],
        );
    }
  }

  void _saveHomePosition({String? anchorId}) {
    if (!_scrollController.hasClients) return;
    _positionSession.save(
      _homeLocationKey,
      BrowsePosition(
        offset: _scrollController.offset,
        loadedItemCount: _viewModel.loadedCount,
        anchorId: anchorId,
      ),
    );
  }

  Future<void> _openResource(Resource resource) async {
    _saveHomePosition(anchorId: resource.id);
    _restorePending = true;
    await context.push('/viewer/${resource.id}');
    if (!mounted) return;
    _scheduleHomePositionRestore();
  }

  void _scheduleHomePositionRestore() {
    if (!_restorePending || _viewModel.state != UiState.success) return;
    final position = _positionSession.positionFor(_homeLocationKey);
    if (position == null) {
      _restorePending = false;
      return;
    }
    if (position.loadedItemCount > _viewModel.loadedCount &&
        _viewModel.hasMore &&
        !_restoringLoadedItems) {
      _restoringLoadedItems = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _viewModel.ensureLoadedCount(position.loadedItemCount);
        if (!mounted) return;
        _restoringLoadedItems = false;
        _scheduleHomePositionRestore();
      });
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final maxOffset = _scrollController.position.maxScrollExtent;
      _scrollController.jumpTo(position.offset.clamp(0, maxOffset).toDouble());
      _restorePending = false;
    });
  }

  void _resetHomePosition() {
    _resetPositionOnNextLoad = true;
    _restorePending = false;
    _positionSession.remove(_homeLocationKey);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> _runQueryChange(Future<void> Function() action) async {
    _resetHomePosition();
    await action();
  }
}
