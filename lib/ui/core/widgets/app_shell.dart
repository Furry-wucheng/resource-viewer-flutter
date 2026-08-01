import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../view_models/window_view_model.dart';

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final windowViewModel = context.watch<WindowViewModel>();
    return LayoutBuilder(
      builder: (context, constraints) {
        final useRail = constraints.maxWidth >= 900;

        if (useRail) {
          return _buildWithRail(context, windowViewModel);
        }
        return _buildWithBottomNav(context, windowViewModel);
      },
    );
  }

  Widget _buildWithBottomNav(
    BuildContext context,
    WindowViewModel windowViewModel,
  ) {
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: SizedBox(
        height: 80,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: NavigationBar(
                selectedIndex: navigationShell.currentIndex,
                onDestinationSelected: (index) => _onTap(context, index),
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home),
                    label: '首页库',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.folder_outlined),
                    selectedIcon: Icon(Icons.folder),
                    label: '数据源',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: '设置',
                  ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _buildFullscreenButton(windowViewModel),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWithRail(BuildContext context, WindowViewModel windowViewModel) {
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: navigationShell.currentIndex,
            onDestinationSelected: (index) => _onTap(context, index),
            labelType: NavigationRailLabelType.all,
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: Text('首页库'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.folder_outlined),
                selectedIcon: Icon(Icons.folder),
                label: Text('数据源'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: Text('设置'),
              ),
            ],
            trailing: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _buildFullscreenButton(windowViewModel),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: navigationShell),
        ],
      ),
    );
  }

  Widget _buildFullscreenButton(WindowViewModel windowViewModel) {
    return IconButton(
      key: const ValueKey('app-fullscreen-toggle'),
      tooltip: windowViewModel.isFullScreen ? '退出全屏 (F11)' : '进入全屏 (F11)',
      onPressed: windowViewModel.isChanging
          ? null
          : windowViewModel.toggleFullScreen,
      icon: Icon(
        windowViewModel.isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
      ),
    );
  }

  void _onTap(BuildContext context, int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }
}
