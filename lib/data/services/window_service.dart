import 'package:window_manager/window_manager.dart';

/// 桌面窗口的底层平台调用。
///
/// Service 层不捕获异常，由 [WindowRepository] 统一转换为 Result。
abstract interface class AppWindowService {
  Future<bool> isFullScreen();

  Future<void> setFullScreen(bool value);
}

class WindowManagerService implements AppWindowService {
  const WindowManagerService();

  @override
  Future<bool> isFullScreen() => windowManager.isFullScreen();

  @override
  Future<void> setFullScreen(bool value) => windowManager.setFullScreen(value);
}
