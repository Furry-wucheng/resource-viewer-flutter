/// A transient snapshot of a scrollable browsing location.
///
/// These snapshots deliberately live in the UI layer. They are valid only for
/// the lifetime of the owning page and are never persisted to preferences or
/// the database.
class BrowsePosition {
  const BrowsePosition({
    required this.offset,
    this.loadedItemCount = 0,
    this.anchorId,
  });

  final double offset;
  final int loadedItemCount;
  final String? anchorId;
}

/// Page-scoped storage for temporary browsing positions.
class BrowsePositionSession {
  final Map<String, BrowsePosition> _positions = {};

  BrowsePosition? positionFor(String locationKey) => _positions[locationKey];

  void save(String locationKey, BrowsePosition position) {
    _positions[locationKey] = position;
  }

  void remove(String locationKey) {
    _positions.remove(locationKey);
  }

  void removeWhere(bool Function(String locationKey) predicate) {
    _positions.removeWhere((key, _) => predicate(key));
  }

  void clear() {
    _positions.clear();
  }
}
