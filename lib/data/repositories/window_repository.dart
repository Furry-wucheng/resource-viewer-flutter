import '../../domain/core/result.dart';
import '../services/window_service.dart';

class WindowRepository {
  const WindowRepository(this._service);

  final AppWindowService _service;

  Future<Result<bool>> isFullScreen() async {
    try {
      return Ok(await _service.isFullScreen());
    } catch (error) {
      return Err(WindowOperationError('无法读取窗口全屏状态', cause: error));
    }
  }

  Future<Result<bool>> setFullScreen(bool value) async {
    try {
      await _service.setFullScreen(value);
      return Ok(value);
    } catch (error) {
      return Err(
        WindowOperationError(value ? '无法进入全屏模式' : '无法退出全屏模式', cause: error),
      );
    }
  }
}
