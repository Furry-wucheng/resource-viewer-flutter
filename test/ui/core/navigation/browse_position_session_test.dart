import 'package:flutter_test/flutter_test.dart';
import 'package:resource_viewer/ui/core/navigation/browse_position_session.dart';

void main() {
  test('stores independent transient positions for browsing locations', () {
    final session = BrowsePositionSession();

    session.save(
      'source|one|parent',
      const BrowsePosition(
        offset: 480,
        loadedItemCount: 300,
        anchorId: 'parent/chapter-20',
      ),
    );
    session.save(
      'source|one|parent/child',
      const BrowsePosition(offset: 120, loadedItemCount: 20),
    );

    expect(session.positionFor('source|one|parent')?.offset, 480);
    expect(session.positionFor('source|one|parent/child')?.offset, 120);
    expect(
      session.positionFor('source|one|parent')?.anchorId,
      'parent/chapter-20',
    );
  });

  test('removes a completed subtree without affecting its parent', () {
    final session = BrowsePositionSession();
    session.save(
      'parent',
      const BrowsePosition(offset: 300, loadedItemCount: 150),
    );
    session.save(
      'parent/child',
      const BrowsePosition(offset: 200, loadedItemCount: 150),
    );
    session.save(
      'parent/child/grandchild',
      const BrowsePosition(offset: 100, loadedItemCount: 150),
    );

    session.removeWhere((key) => key.startsWith('parent/child'));

    expect(session.positionFor('parent'), isNotNull);
    expect(session.positionFor('parent/child'), isNull);
    expect(session.positionFor('parent/child/grandchild'), isNull);
  });

  test('clear ends the browsing session', () {
    final session = BrowsePositionSession();
    session.save('home', const BrowsePosition(offset: 900));

    session.clear();

    expect(session.positionFor('home'), isNull);
  });
}
