import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resource_viewer/ui/features/viewer/widgets/video_progress_bar.dart';

void main() {
  testWidgets('拖动进度条会完整回调且不创建 Material Slider', (tester) async {
    final starts = <Duration>[];
    final updates = <Duration>[];
    final ends = <Duration>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: VideoSeekBar(
              position: const Duration(seconds: 15),
              duration: const Duration(minutes: 1),
              onChangeStart: starts.add,
              onChanged: updates.add,
              onChangeEnd: ends.add,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Slider), findsNothing);
    final semantics = tester.widget<Semantics>(
      find.byKey(const ValueKey('video-seek-bar-semantics')),
    );
    expect(semantics.properties.label, '播放进度');
    expect(semantics.properties.value, '00:15 / 01:00');

    final rect = tester.getRect(find.byType(VideoSeekBar));
    final gesture = await tester.startGesture(
      Offset(rect.left + rect.width * 0.25, rect.center.dy),
    );
    await gesture.moveTo(Offset(rect.left + rect.width * 0.75, rect.center.dy));
    await gesture.up();
    await tester.pump();

    expect(starts, [const Duration(seconds: 15)]);
    expect(updates, isNotEmpty);
    expect(updates.last.inSeconds, inInclusiveRange(44, 46));
    expect(ends.single.inSeconds, inInclusiveRange(44, 46));
  });

  testWidgets('方向键与 Home/End 可调整进度', (tester) async {
    final updates = <Duration>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: VideoSeekBar(
              position: const Duration(seconds: 15),
              duration: const Duration(minutes: 1),
              onChanged: updates.add,
            ),
          ),
        ),
      ),
    );

    final rect = tester.getRect(find.byType(VideoSeekBar));
    await tester.tapAt(Offset(rect.left + rect.width * 0.25, rect.center.dy));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);

    expect(updates[updates.length - 3], const Duration(seconds: 20));
    expect(updates[updates.length - 2], Duration.zero);
    expect(updates.last, const Duration(minutes: 1));
  });
}
