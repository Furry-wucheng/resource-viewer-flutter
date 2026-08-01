import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:resource_viewer/data/repositories/window_repository.dart';
import 'package:resource_viewer/data/services/window_service.dart';
import 'package:resource_viewer/ui/core/view_models/window_view_model.dart';
import 'package:resource_viewer/ui/core/widgets/app_shell.dart';

void main() {
  testWidgets('窄屏应用外壳提供全屏按钮并切换窗口状态', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final service = _FakeWindowService();
    final viewModel = WindowViewModel(
      windowRepository: WindowRepository(service),
    );
    await viewModel.initialize();

    final router = _buildRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: viewModel,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final button = find.byKey(const ValueKey('app-fullscreen-toggle'));
    expect(button, findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);

    await tester.tap(button);
    await tester.pump();

    expect(viewModel.isFullScreen, isTrue);
    expect(service.fullScreen, isTrue);
    expect(find.byIcon(Icons.fullscreen_exit), findsOneWidget);
  });
}

GoRouter _buildRouter() => GoRouter(
  initialLocation: '/',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) =>
          AppShell(navigationShell: navigationShell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(path: '/', builder: (context, state) => const Text('首页')),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/sources',
              builder: (context, state) => const Text('数据源'),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/settings',
              builder: (context, state) => const Text('设置'),
            ),
          ],
        ),
      ],
    ),
  ],
);

class _FakeWindowService implements AppWindowService {
  bool fullScreen = false;

  @override
  Future<bool> isFullScreen() async => fullScreen;

  @override
  Future<void> setFullScreen(bool value) async {
    fullScreen = value;
  }
}
