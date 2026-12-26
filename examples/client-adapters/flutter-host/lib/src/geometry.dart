import 'dart:math' as math;

/// Immutable 2D point in page or screen coordinates.
class GeoPoint {
  const GeoPoint(this.x, this.y);

  final double x;
  final double y;
}

/// Immutable axis-aligned rectangle.
class GeoRect {
  const GeoRect(this.x, this.y, this.width, this.height);

  final double x;
  final double y;
  final double width;
  final double height;

  bool contains(double px, double py, {double tolerance = 0}) =>
      px >= x - tolerance &&
      px <= x + width + tolerance &&
      py >= y - tolerance &&
      py <= y + height + tolerance;
}

/// Immutable caret stop produced by MoonBit P31 `PageGeometryIndex`.
class GeometryCaretStop {
  const GeometryCaretStop({
    required this.paragraph,
    required this.offset,
    required this.x,
    required this.y,
    required this.height,
    this.affinity = 'after',
    this.bidiLevel = 0,
  });

  final int paragraph;
  final int offset;
  final double x;
  final double y;
  final double height;
  final String affinity;
  final int bidiLevel;
}

/// Immutable object hit target produced by MoonBit P31 `PageGeometryIndex`.
class GeometryHitObject {
  const GeometryHitObject({
    required this.id,
    required this.width,
    required this.height,
    required this.transform,
    this.zIndex = 0,
    this.readOnly = false,
  });

  final String id;
  final double width;
  final double height;
  final List<double> transform;
  final int zIndex;
  final bool readOnly;

  bool containsPagePoint(double px, double py, {double tolerance = 0}) {
    if (transform.length != 6) return false;
    final a = transform[0];
    final b = transform[1];
    final c = transform[2];
    final d = transform[3];
    final e = transform[4];
    final f = transform[5];
    final det = a * d - b * c;
    if (det.abs() <= 1e-12) return false;
    final tx = px - e;
    final ty = py - f;
    final lx = (d * tx - c * ty) / det;
    final ly = (-b * tx + a * ty) / det;
    return lx >= -tolerance &&
        lx <= width + tolerance &&
        ly >= -tolerance &&
        ly <= height + tolerance;
  }
}

/// Lightweight immutable hit-geometry snapshot transferred to the UI isolate.
class PageGeometrySnapshot {
  const PageGeometrySnapshot({
    required this.revision,
    required this.layoutId,
    required this.page,
    required this.width,
    required this.height,
    this.carets = const <GeometryCaretStop>[],
    this.objects = const <GeometryHitObject>[],
  });

  final int revision;
  final int layoutId;
  final int page;
  final double width;
  final double height;
  final List<GeometryCaretStop> carets;
  final List<GeometryHitObject> objects;

  GeometryHitObject? hitTestObject(double pageX, double pageY,
      {double tolerance = 0}) {
    final sorted = List<GeometryHitObject>.from(objects)
      ..sort((a, b) => b.zIndex.compareTo(a.zIndex));
    for (final obj in sorted) {
      if (obj.containsPagePoint(pageX, pageY, tolerance: tolerance)) {
        return obj;
      }
    }
    return null;
  }

  GeometryCaretStop? hitTestCaret(double pageX, double pageY) {
    GeometryCaretStop? best;
    var bestDist = double.infinity;
    for (final caret in carets) {
      final dy = pageY < caret.y
          ? caret.y - pageY
          : pageY > caret.y + caret.height
              ? pageY - (caret.y + caret.height)
              : 0.0;
      final dx = (pageX - caret.x).abs();
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist < bestDist) {
        bestDist = dist;
        best = caret;
      }
    }
    return best;
  }

  Map<String, Object?> toWire() => {
        'revision': revision,
        'layoutId': layoutId,
        'page': page,
        'width': width,
        'height': height,
        'carets': carets
            .map((c) => {
                  'paragraph': c.paragraph,
                  'offset': c.offset,
                  'x': c.x,
                  'y': c.y,
                  'height': c.height,
                  'affinity': c.affinity,
                  'bidiLevel': c.bidiLevel,
                })
            .toList(),
        'objects': objects
            .map((o) => {
                  'id': o.id,
                  'width': o.width,
                  'height': o.height,
                  'transform': o.transform,
                  'zIndex': o.zIndex,
                  'readOnly': o.readOnly,
                })
            .toList(),
      };

  factory PageGeometrySnapshot.fromWire(Map<String, Object?> wire) {
    final rawCarets = (wire['carets'] as List<Object?>?) ?? const [];
    final rawObjects = (wire['objects'] as List<Object?>?) ?? const [];
    return PageGeometrySnapshot(
      revision: wire['revision']! as int,
      layoutId: wire['layoutId']! as int,
      page: wire['page']! as int,
      width: (wire['width']! as num).toDouble(),
      height: (wire['height']! as num).toDouble(),
      carets: rawCarets.map((item) {
        final m = item! as Map<String, Object?>;
        return GeometryCaretStop(
          paragraph: m['paragraph']! as int,
          offset: m['offset']! as int,
          x: (m['x']! as num).toDouble(),
          y: (m['y']! as num).toDouble(),
          height: (m['height']! as num).toDouble(),
          affinity: (m['affinity'] as String?) ?? 'after',
          bidiLevel: (m['bidiLevel'] as int?) ?? 0,
        );
      }).toList(),
      objects: rawObjects.map((item) {
        final m = item! as Map<String, Object?>;
        final rawTransform = (m['transform']! as List<Object?>)
            .map((v) => (v! as num).toDouble())
            .toList();
        return GeometryHitObject(
          id: m['id']! as String,
          width: (m['width']! as num).toDouble(),
          height: (m['height']! as num).toDouble(),
          transform: rawTransform,
          zIndex: (m['zIndex'] as int?) ?? 0,
          readOnly: (m['readOnly'] as bool?) ?? false,
        );
      }).toList(),
    );
  }
}
