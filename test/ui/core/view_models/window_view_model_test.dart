import 'package:flutter_test/flutter_test.dart';

import 'package:resource_viewer/data/repositories/window_repository.dart';
import 'package:resource_viewer/data/services/window_service.dart';
import 'package:resource_viewer/ui/core/view_models/base_view_model.dart';
import 'package:resource_viewer/ui/core/view_models/window_view_model.dart';

void main() {
  test('初始化并切换全屏时同步状态且通知监听者', () async {
    final service = _FakeWindowService();
    final viewModel = WindowViewModel(
      windowRepository: WindowRepository(service),
    );
    var notifications = 0;
    viewModel.addListener(() => notifications++);

    await viewModel.initialize();
    expect(viewModel.state, UiState.success);
    expect(viewModel.isFullScreen, isFalse);

    final beforeToggle = notifications;
    await viewModel.toggleFullScreen();

    expect(viewModel.isFullScreen, isTrue);
    expect(service.fullScreen, isTrue);
    expect(notifications, greaterThan(beforeToggle));

    await viewModel.toggleFullScreen();
    expect(viewModel.isFullScreen, isFalse);
  });
}

class _FakeWindowService implements AppWindowService {
  bool fullScreen = false;

  @override
  Future<bool> isFullScreen() async => fullScreen;

  @override
  Future<void> setFullScreen(bool value) async {
    fullScreen = value;
  }
}
