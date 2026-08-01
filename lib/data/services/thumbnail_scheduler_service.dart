import 'dart:async';

import '../../domain/models/resource.dart';

/// 后台缩略图生成调度器（全局单例）。
///
/// 职责：
/// 1. 管理并发任务池（可配置并发数）
/// 2. 支持暂停/恢复（查看器打开时释放网络带宽）
/// 3. 按 context 标签批量取消（切目录时丢弃旧目录的排队任务）
/// 4. 通过 [progressStream] 广播进度，UI 可监听
class ThumbnailSchedulerService {
  ThumbnailSchedulerService({int concurrency = 4})
      : _pool = _TaskPool(concurrency);

  final _TaskPool _pool;

  int _completed = 0;
  int _total = 0;

  final _progressController =
      StreamController<({int completed, int total})>.broadcast();

  /// 进度变化流。值为 (completed, total)；全部完成时发射 (0, 0) 表示重置。
  Stream<({int completed, int total})> get progressStream =>
      _progressController.stream;

  /// 当前进度快照（null = 无任务）。
  ({int completed, int total})? get progress =>
      _total == 0 ? null : (completed: _completed, total: _total);

  bool get isPaused => _pool.isPaused;

  // ──────────────── 任务入队 ────────────────

  /// 提交一批缩略图生成任务。
  ///
  /// [contextTag] 用于批量取消（如目录路径）；为 null 表示不可取消。
  /// [tasks] 中每个元素携带资源 ID、路径、类型。
  /// [generator] 实际执行缩略图生成的回调。
  void enqueue({
    required List<ThumbnailTask> tasks,
    required Future<void> Function(String resourceId, String path, ResourceType type) generator,
    String? contextTag,
  }) {
    if (tasks.isEmpty) return;

    _total += tasks.length;
    _emitProgress();

    for (final task in tasks) {
      _pool.schedule(
        contextTag: contextTag,
        task: () async {
          await generator(task.resourceId, task.path, task.type);
        },
        onComplete: () {
          _completed++;
          _emitProgress();
        },
        onCancel: () {
          // 被取消的任务也算"完成"，否则计数器永远归零不了
          _completed++;
          _emitProgress();
        },
      );
    }
  }

  // ──────────────── 暂停 / 恢复 ────────────────

  /// 暂停调度（查看器打开时调用）。
  void pause() => _pool.pause();

  /// 恢复调度（查看器关闭时调用）。
  void resume() => _pool.resume();

  // ──────────────── 按标签取消 ────────────────

  /// 取消所有带 [contextTag] 的排队任务（正在执行的不受影响）。
  void cancelByContext(String contextTag) {
    _pool.cancelByContext(contextTag);
  }

  // ──────────────── 内部 ────────────────

  void _emitProgress() {
    if (!_progressController.isClosed) {
      _progressController.add((completed: _completed, total: _total));
    }
    // 全部完成 → 重置计数器
    if (_total > 0 && _completed >= _total) {
      _total = 0;
      _completed = 0;
    }
  }

  void dispose() {
    _progressController.close();
    _pool.dispose();
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// 内部实现
// ═══════════════════════════════════════════════════════════════════════════════

/// 任务数据
class ThumbnailTask {
  const ThumbnailTask(this.resourceId, this.path, this.type);

  final String resourceId;
  final String path;
  final ResourceType type;
}

class _QueuedTask {
  _QueuedTask({
    required this.contextTag,
    required this.task,
    required this.onComplete,
    required this.onCancel,
  });

  final String? contextTag;
  final Future<void> Function() task;
  final VoidCallback onComplete;
  final VoidCallback onCancel;
  final completer = Completer<void>.sync();
  bool cancelled = false;
}

typedef VoidCallback = void Function();

/// 带暂停、并发限制和按标签取消能力的任务池。
class _TaskPool {
  _TaskPool(this.maxConcurrent);

  final int maxConcurrent;
  int _running = 0;
  final List<_QueuedTask> _queue = [];
  Completer<void>? _pauseCompleter;

  bool get isPaused => _pauseCompleter != null;

  void schedule({
    required String? contextTag,
    required Future<void> Function() task,
    required VoidCallback onComplete,
    required VoidCallback onCancel,
  }) {
    final queued = _QueuedTask(
      contextTag: contextTag,
      task: task,
      onComplete: onComplete,
      onCancel: onCancel,
    );
    _queue.add(queued);
    _drain();
  }

  void pause() {
    if (_pauseCompleter != null) return;
    _pauseCompleter = Completer<void>();
  }

  void resume() {
    final c = _pauseCompleter;
    if (c == null) return;
    _pauseCompleter = null;
    c.complete();
    _drain();
  }

  void cancelByContext(String contextTag) {
    for (final t in _queue) {
      if (!t.cancelled && t.contextTag == contextTag) {
        t.cancelled = true;
        t.onCancel();
        t.completer.complete();
      }
    }
    _queue.removeWhere((t) => t.cancelled);
  }

  void _drain() {
    if (_pauseCompleter != null) return;
    while (_running < maxConcurrent && _queue.isNotEmpty) {
      final next = _queue.removeAt(0);
      if (next.cancelled) continue;
      _run(next);
    }
  }

  Future<void> _run(_QueuedTask queued) async {
    _running++;
    try {
      // 暂停时在此阻塞
      await _pauseCompleter?.future;
      if (queued.cancelled) return;
      await queued.task();
      queued.onComplete();
      queued.completer.complete();
    } catch (e) {
      queued.onComplete(); // 出错也算完成
      if (!queued.completer.isCompleted) {
        queued.completer.completeError(e);
      }
    } finally {
      _running--;
      _drain();
    }
  }

  void dispose() {
    for (final t in _queue) {
      if (!t.cancelled) {
        t.cancelled = true;
        t.onCancel();
        t.completer.complete();
      }
    }
    _queue.clear();
  }
}
