import '../../../data/repositories/window_repository.dart';
import '../../../domain/core/result.dart';
import 'base_view_model.dart';

class WindowViewModel extends BaseViewModel {
  factory WindowViewModel({required WindowRepository windowRepository}) =>
      WindowViewModel._(windowRepository);

  WindowViewModel._(this._windowRepository);

  final WindowRepository _windowRepository;

  bool _isFullScreen = false;
  bool get isFullScreen => _isFullScreen;

  bool _isChanging = false;
  bool get isChanging => _isChanging;

  Future<void> initialize() async {
    startLoading();
    final result = await _windowRepository.isFullScreen();
    if (result case Ok(value: final isFullScreen)) {
      _isFullScreen = isFullScreen;
    }
    setResult(result);
  }

  Future<void> toggleFullScreen() => setFullScreen(!_isFullScreen);

  Future<void> setFullScreen(bool value) async {
    if (_isChanging || value == _isFullScreen) return;

    _isChanging = true;
    notifyListeners();

    final result = await _windowRepository.setFullScreen(value);
    if (result case Ok(value: final isFullScreen)) {
      _isFullScreen = isFullScreen;
    }

    _isChanging = false;
    setResult(result);
  }

  @override
  Future<void> retry() => initialize();
}
