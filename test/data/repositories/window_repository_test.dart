import 'package:flutter_test/flutter_test.dart';

import 'package:resource_viewer/data/repositories/window_repository.dart';
import 'package:resource_viewer/data/services/window_service.dart';
import 'package:resource_viewer/domain/core/result.dart';

void main() {
  group('WindowRepository', () {
    test('读写全屏状态成功时返回 Ok', () async {
      final service = _FakeWindowService();
      final repository = WindowRepository(service);

      expect(await repository.isFullScreen(), isA<Ok<bool>>());

      final result = await repository.setFullScreen(true);

      expect(result, isA<Ok<bool>>());
      expect((result as Ok<bool>).value, isTrue);
      expect(service.fullScreen, isTrue);
    });

    test('平台调用失败时转换为 WindowOperationError', () async {
      final repository = WindowRepository(
        _FakeWindowService(shouldThrow: true),
      );

      final result = await repository.setFullScreen(true);

      expect(result, isA<Err<bool>>());
      expect((result as Err<bool>).error, isA<WindowOperationError>());
    });
  });
}

class _FakeWindowService implements AppWindowService {
  _FakeWindowService({this.shouldThrow = false});

  final bool shouldThrow;
  bool fullScreen = false;

  @override
  Future<bool> isFullScreen() async {
    if (shouldThrow) throw StateError('window unavailable');
    return fullScreen;
  }

  @override
  Future<void> setFullScreen(bool value) async {
    if (shouldThrow) throw StateError('window unavailable');
    fullScreen = value;
  }
}
