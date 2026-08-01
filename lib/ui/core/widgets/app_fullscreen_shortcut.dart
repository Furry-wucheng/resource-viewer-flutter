import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../view_models/window_view_model.dart';

/// 在整个应用范围内处理 F11 全屏切换。
///
/// 使用 HardwareKeyboard 监听而不是 Focus/Shortcuts，确保焦点位于查看器、
/// 文本框或弹窗时仍能切换。除 F11 外不消费任何按键，尤其保留 Esc 的原有语义。
class AppFullscreenShortcut extends StatefulWidget {
  const AppFullscreenShortcut({
    super.key,
    required this.viewModel,
    required this.child,
  });

  final WindowViewModel viewModel;
  final Widget child;

  @override
  State<AppFullscreenShortcut> createState() => _AppFullscreenShortcutState();
}

class _AppFullscreenShortcutState extends State<AppFullscreenShortcut> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.f11) {
      return false;
    }
    unawaited(widget.viewModel.toggleFullScreen());
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
