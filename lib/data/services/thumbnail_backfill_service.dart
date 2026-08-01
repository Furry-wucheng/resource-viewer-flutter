import '../../domain/core/result.dart';
import '../../domain/models/resource.dart';
import '../../domain/models/source.dart';
import '../../shared/file_source/file_source_factory.dart';
import '../repositories/resource_repository.dart';
import '../repositories/source_repository.dart';
import '../repositories/thumbnail_repository.dart';
import 'thumbnail_scheduler_service.dart';

/// 启动时补生成缩略图服务。
///
/// 应用启动后扫描 DB 中 `thumbnailPath` 为 null 的资源，
/// 按数据源分批提交给 [ThumbnailSchedulerService] 后台生成。
///
/// 调用 [run] 即可，内部处理所有错误，不会抛出异常。
class ThumbnailBackfillService {
  ThumbnailBackfillService({
    required this.resourceRepository,
    required this.sourceRepository,
    required this.thumbnailRepository,
    required this.fileSourceFactory,
    required this.scheduler,
  });

  final ResourceRepository resourceRepository;
  final SourceRepository sourceRepository;
  final ThumbnailRepository thumbnailRepository;
  final FileSourceFactory fileSourceFactory;
  final ThumbnailSchedulerService scheduler;

  bool _running = false;

  /// 是否正在补生成
  bool get isRunning => _running;

  /// 扫描缺失缩略图的资源并提交后台生成。
  ///
  /// 幂等：如果正在运行则直接返回。
  Future<void> run() async {
    if (_running) return;
    _running = true;
    try {
      await _doRun();
    } catch (_) {
      // 启动阶段不应因缩略图补生成失败而崩溃
    } finally {
      _running = false;
    }
  }

  Future<void> _doRun() async {
    // 1. 加载所有启用的数据源，预创建 FileSource 缓存
    final sourcesResult = await sourceRepository.getAllSources();
    final List<Source> sources;
    switch (sourcesResult) {
      case Ok(:final value):
        sources = value.where((s) => s.enabled).toList();
      case Err():
        return;
    }

    for (final source in sources) {
      try {
        await fileSourceFactory.createAsync(source);
      } catch (_) {
        // 某个源连接失败不影响其他源
      }
    }

    // 2. 查询缺失缩略图的资源
    final resourcesResult = await resourceRepository
        .getResourcesWithoutThumbnails(limit: 500);
    final List<Resource> pending;
    switch (resourcesResult) {
      case Ok(:final value):
        pending = value;
      case Err():
        return;
    }

    if (pending.isEmpty) return;

    // 3. 按 sourceId 分组，通过调度器提交
    final grouped = <String, List<Resource>>{};
    for (final r in pending) {
      grouped.putIfAbsent(r.sourceId, () => []).add(r);
    }

    for (final entry in grouped.entries) {
      final sourceId = entry.key;
      final resources = entry.value;
      final fileSource = fileSourceFactory.get(sourceId);
      if (fileSource == null) continue; // 源不可用，跳过

      final tasks = resources
          .map((r) => ThumbnailTask(r.id, r.relativePath, r.type))
          .toList();

      scheduler.enqueue(
        tasks: tasks,
        contextTag: 'backfill:$sourceId',
        generator: (resourceId, path, type) async {
          await thumbnailRepository.generate(
            resourceId,
            fileSource,
            path,
            type,
          );
        },
      );
    }
  }
}
