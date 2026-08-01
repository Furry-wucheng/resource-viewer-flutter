import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

/// 视频进度条组件
///
/// 显示播放进度、缓冲进度，支持拖动跳转。
class VideoProgressBar extends StatelessWidget {
  const VideoProgressBar({
    super.key,
    required this.player,
    this.positionOverride,
    this.durationOverride,
    this.onScrubStart,
    this.onScrubUpdate,
    this.onScrubEnd,
  });

  final Player player;
  final Duration? positionOverride;
  final Duration? durationOverride;
  final ValueChanged<Duration>? onScrubStart;
  final ValueChanged<Duration>? onScrubUpdate;
  final ValueChanged<Duration>? onScrubEnd;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: player.stream.position,
      builder: (context, positionSnapshot) {
        return StreamBuilder<Duration?>(
          stream: player.stream.duration,
          builder: (context, durationSnapshot) {
            final position =
                positionOverride ??
                positionSnapshot.data ??
                player.state.position;
            final snapshotDuration = durationSnapshot.data;
            final stateDuration = player.state.duration;
            final duration =
                snapshotDuration != null && snapshotDuration > Duration.zero
                ? snapshotDuration
                : durationOverride != null && durationOverride! > Duration.zero
                ? durationOverride!
                : stateDuration;

            return Container(
              key: const ValueKey('video-progress-controls'),
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).padding.bottom + 8,
                top: 8,
              ),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.7),
                    Colors.transparent,
                  ],
                ),
              ),
              child: Row(
                children: [
                  StreamBuilder<bool>(
                    stream: player.stream.playing,
                    builder: (context, snapshot) {
                      final playing = snapshot.data ?? false;
                      return IconButton(
                        tooltip: playing ? '暂停' : '播放',
                        onPressed: player.playOrPause,
                        icon: Icon(
                          playing ? Icons.pause : Icons.play_arrow,
                          color: Colors.white,
                        ),
                      );
                    },
                  ),
                  // 当前时间
                  Text(
                    _formatDuration(position),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  // 进度条
                  Expanded(
                    child: VideoSeekBar(
                      position: position,
                      duration: duration,
                      onChangeStart: onScrubStart,
                      onChanged: (target) {
                        if (onScrubUpdate != null) {
                          onScrubUpdate!(target);
                        } else {
                          player.seek(target);
                        }
                      },
                      onChangeEnd: onScrubEnd,
                    ),
                  ),
                  // 总时长
                  Text(
                    _formatDuration(duration),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// 不依赖 Material [Slider] / OverlayPortal 的视频进度拖动条。
///
/// Flutter 3.44.x 在 Windows 上会将推入路由中 [Slider] 的语义节点
/// 序列化为孤立节点，导致 AXTree 停止更新。该组件保留拖动、
/// 点击、方向键与读屏增减操作，但不创建 OverlayPortal。
class VideoSeekBar extends StatefulWidget {
  const VideoSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
  });

  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onChanged;
  final ValueChanged<Duration>? onChangeStart;
  final ValueChanged<Duration>? onChangeEnd;

  @override
  State<VideoSeekBar> createState() => _VideoSeekBarState();
}

class _VideoSeekBarState extends State<VideoSeekBar> {
  final _focusNode = FocusNode();
  Duration? _dragPosition;
  bool _focused = false;

  bool get _enabled => widget.duration > Duration.zero;

  Duration get _effectivePosition =>
      _clampPosition(_dragPosition ?? widget.position, widget.duration);

  double get _fraction {
    if (!_enabled) return 0;
    return (_effectivePosition.inMilliseconds / widget.duration.inMilliseconds)
        .clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final position = _effectivePosition;
    final fraction = _fraction;
    return Semantics(
      key: const ValueKey('video-seek-bar-semantics'),
      container: true,
      slider: true,
      enabled: _enabled,
      focusable: _enabled,
      focused: _focused,
      label: '播放进度',
      value:
          '${_formatDuration(position)} / ${_formatDuration(widget.duration)}',
      increasedValue: _enabled
          ? '${_formatDuration(_steppedPosition(const Duration(seconds: 5)))} / '
                '${_formatDuration(widget.duration)}'
          : null,
      decreasedValue: _enabled
          ? '${_formatDuration(_steppedPosition(const Duration(seconds: -5)))} / '
                '${_formatDuration(widget.duration)}'
          : null,
      onIncrease: _enabled ? () => _step(const Duration(seconds: 5)) : null,
      onDecrease: _enabled ? () => _step(const Duration(seconds: -5)) : null,
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: _enabled,
        onFocusChange: (focused) => setState(() => _focused = focused),
        onKeyEvent: _handleKeyEvent,
        child: LayoutBuilder(
          builder: (context, constraints) {
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: _enabled
                  ? (details) => _handleTap(details.localPosition, constraints)
                  : null,
              onHorizontalDragStart: _enabled
                  ? (details) =>
                        _handleDragStart(details.localPosition, constraints)
                  : null,
              onHorizontalDragUpdate: _enabled
                  ? (details) => _updateDrag(details.localPosition, constraints)
                  : null,
              onHorizontalDragEnd: _enabled ? (_) => _finishDrag() : null,
              onHorizontalDragCancel: _enabled ? _finishDrag : null,
              child: SizedBox(
                height: 40,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Stack(
                    children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 18,
                        height: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white30,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: fraction,
                            child: Container(
                              height: 4,
                              decoration: BoxDecoration(
                                color: _enabled ? Colors.white : Colors.white38,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: Align(
                          alignment: Alignment(fraction * 2 - 1, 0),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 100),
                            width: _focused ? 16 : 12,
                            height: _focused ? 16 : 12,
                            decoration: BoxDecoration(
                              color: _enabled ? Colors.white : Colors.white54,
                              shape: BoxShape.circle,
                              boxShadow: const [
                                BoxShadow(color: Colors.black38, blurRadius: 2),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!_enabled || event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _step(const Duration(seconds: -5));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _step(const Duration(seconds: 5));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.home) {
      _commit(Duration.zero);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.end) {
      _commit(widget.duration);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleTap(Offset localPosition, BoxConstraints constraints) {
    _focusNode.requestFocus();
    final target = _positionFromOffset(localPosition.dx, constraints.maxWidth);
    widget.onChangeStart?.call(widget.position);
    widget.onChanged(target);
    widget.onChangeEnd?.call(target);
  }

  void _handleDragStart(Offset localPosition, BoxConstraints constraints) {
    _focusNode.requestFocus();
    widget.onChangeStart?.call(widget.position);
    _updateDrag(localPosition, constraints);
  }

  void _updateDrag(Offset localPosition, BoxConstraints constraints) {
    final target = _positionFromOffset(localPosition.dx, constraints.maxWidth);
    setState(() => _dragPosition = target);
    widget.onChanged(target);
  }

  void _finishDrag() {
    final target = _effectivePosition;
    setState(() => _dragPosition = null);
    widget.onChangeEnd?.call(target);
  }

  void _step(Duration delta) {
    _commit(_steppedPosition(delta));
  }

  Duration _steppedPosition(Duration delta) =>
      _clampPosition(_effectivePosition + delta, widget.duration);

  void _commit(Duration target) {
    final clamped = _clampPosition(target, widget.duration);
    widget.onChangeStart?.call(_effectivePosition);
    widget.onChanged(clamped);
    widget.onChangeEnd?.call(clamped);
  }

  Duration _positionFromOffset(double dx, double width) {
    final trackWidth = (width - 16).clamp(1.0, double.infinity);
    final fraction = ((dx - 8) / trackWidth).clamp(0.0, 1.0);
    return Duration(
      milliseconds: (fraction * widget.duration.inMilliseconds).round(),
    );
  }
}

Duration _clampPosition(Duration position, Duration duration) {
  if (position < Duration.zero) return Duration.zero;
  if (position > duration) return duration;
  return position;
}

/// 格式化时长
String _formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);

  if (hours > 0) {
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}';
}
