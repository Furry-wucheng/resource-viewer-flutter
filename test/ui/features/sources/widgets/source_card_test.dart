import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resource_viewer/domain/models/source.dart';
import 'package:resource_viewer/ui/features/sources/widgets/source_card.dart';

void main() {
  testWidgets('禁用状态在列表项内不创建第二个 Tooltip', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              SourceCard(
                source: _source(enabled: false),
                resourceCount: 0,
                onToggle: (_) {},
                onRename: () {},
                onDelete: () {},
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    );

    // PopupMenuButton 会内建一个 Tooltip；状态图标不应再添加第二个。
    expect(find.byType(Tooltip), findsOneWidget);
    final semantics = tester.widget<Semantics>(
      find.byKey(const ValueKey('source-status-disabled')),
    );
    expect(semantics.properties.label, '已禁用');
  });

  testWidgets('不可用状态保留语义标签', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              SourceCard(
                source: _source(isAvailable: false),
                resourceCount: 0,
                onToggle: (_) {},
                onRename: () {},
                onDelete: () {},
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(Tooltip), findsOneWidget);
    final semantics = tester.widget<Semantics>(
      find.byKey(const ValueKey('source-status-unavailable')),
    );
    expect(semantics.properties.label, '不可用');
  });
}

Source _source({bool enabled = true, bool isAvailable = true}) {
  return Source(
    id: 'source',
    name: '测试源',
    type: SourceType.local,
    rootPath: 'C:/media',
    enabled: enabled,
    isAvailable: isAvailable,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
}
