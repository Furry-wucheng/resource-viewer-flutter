import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resource_viewer/data/repositories/window_repository.dart';
import 'package:resource_viewer/data/services/window_service.dart';
import 'package:resource_viewer/ui/core/view_models/window_view_model.dart';
import 'package:resource_viewer/ui/core/widgets/app_fullscreen_shortcut.dart';

void main() {
  testWidgets('F11 双向切换全屏且不接管 Esc', (tester) async {
    final service = _FakeWindowService();
    final viewModel = WindowViewModel(
      windowRepository: WindowRepository(service),
    );
    await viewModel.initialize();

    await tester.pumpWidget(
      AppFullscreenShortcut(
        viewModel: viewModel,
        child: const MaterialApp(home: Scaffold(body: TextField())),
      ),
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.f11);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f11);
    await tester.pump();
    expect(viewModel.isFullScreen, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.f11);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f11);
    await tester.pump();
    expect(viewModel.isFullScreen, isFalse);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(service.setCalls, 2);
    expect(viewModel.isFullScreen, isFalse);
  });
}

class _FakeWindowService implements AppWindowService {
  bool fullScreen = false;
  int setCalls = 0;

  @override
  Future<bool> isFullScreen() async => fullScreen;

  @override
  Future<void> setFullScreen(bool value) async {
    setCalls++;
    fullScreen = value;
  }
}
