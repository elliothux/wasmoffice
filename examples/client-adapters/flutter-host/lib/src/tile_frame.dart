import 'dart:isolate';
import 'dart:typed_data';

/// Global/per-host allocation tracker verifying releasable tile buffer disposal.
class TileFrameTracker {
  int _allocatedCount = 0;
  int _disposedCount = 0;
  int _liveCount = 0;
  int _liveBytes = 0;
  int _peakBytes = 0;

  int get allocatedCount => _allocatedCount;
  int get disposedCount => _disposedCount;
  int get liveCount => _liveCount;
  int get liveBytes => _liveBytes;
  int get peakBytes => _peakBytes;

  void _recordAlloc(int byteLength) {
    _allocatedCount += 1;
    _liveCount += 1;
    _liveBytes += byteLength;
    if (_liveBytes > _peakBytes) {
      _peakBytes = _liveBytes;
    }
  }

  void _recordDispose(int byteLength) {
    _disposedCount += 1;
    _liveCount -= 1;
    _liveBytes -= byteLength;
  }

  Map<String, int> snapshot() => {
        'allocatedCount': _allocatedCount,
        'disposedCount': _disposedCount,
        'liveCount': _liveCount,
        'liveBytes': _liveBytes,
        'peakBytes': _peakBytes,
      };
}

/// Wire payload sent across the isolate boundary using [TransferableTypedData]
/// to avoid redundant deep copies of RGBA tile bytes.
class TransferableTilePayload {
  TransferableTilePayload({
    required this.tileId,
    required this.requestId,
    required this.generation,
    required this.revision,
    required this.page,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.stride,
    required this.scale,
    required this.byteLength,
    required this.data,
  });

  final int tileId;
  final int requestId;
  final int generation;
  final int revision;
  final int page;
  final int x;
  final int y;
  final int width;
  final int height;
  final int stride;
  final double scale;
  final int byteLength;
  final TransferableTypedData data;

  /// Materialize this isolate transfer payload into a releasable [TileFrame].
  TileFrame materialize(TileFrameTracker tracker) {
    final bytes = data.materialize().asUint8List();
    if (bytes.length != byteLength) {
      throw StateError(
        'Tile $tileId byte mismatch: expected $byteLength, got ${bytes.length}',
      );
    }
    return TileFrame._(
      tileId: tileId,
      requestId: requestId,
      generation: generation,
      revision: revision,
      page: page,
      x: x,
      y: y,
      width: width,
      height: height,
      stride: stride,
      scale: scale,
      pixels: bytes,
      tracker: tracker,
    );
  }
}

/// Immutable, explicitly releasable RGBA8888 tile frame held by the UI isolate.
///
/// The UI isolate never touches the native session directly; it receives only
/// [TileFrame] instances and must call [dispose] once superseded or backgrounded.
class TileFrame {
  TileFrame._({
    required this.tileId,
    required this.requestId,
    required this.generation,
    required this.revision,
    required this.page,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.stride,
    required this.scale,
    required Uint8List pixels,
    required TileFrameTracker tracker,
  })  : _pixels = pixels,
        _byteLength = pixels.length,
        _tracker = tracker {
    if (stride < width * 4) {
      throw ArgumentError('Tile stride $stride is smaller than ${width * 4}');
    }
    if (pixels.length != stride * height) {
      throw ArgumentError(
        'Tile pixel length ${pixels.length} != stride * height (${stride * height})',
      );
    }
    _tracker._recordAlloc(_byteLength);
  }

  final int tileId;
  final int requestId;
  final int generation;
  final int revision;
  final int page;
  final int x;
  final int y;
  final int width;
  final int height;
  final int stride;
  final double scale;

  final int _byteLength;
  final TileFrameTracker _tracker;
  Uint8List? _pixels;
  bool _disposed = false;

  int get byteLength => _byteLength;
  bool get isDisposed => _disposed;

  /// Read-only view of the RGBA8888 bytes. Throws [StateError] after [dispose].
  Uint8List get pixels {
    final buf = _pixels;
    if (_disposed || buf == null) {
      throw StateError('TileFrame $tileId accessed after dispose()');
    }
    return buf.asUnmodifiableView();
  }

  /// Idempotently drop the backing pixel reference and update tracker metrics.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pixels = null;
    _tracker._recordDispose(_byteLength);
  }
}

/// Tracks active UI-isolate [TileFrame] batches and guarantees deterministic cleanup.
class TileFrameRegistry {
  TileFrameRegistry({TileFrameTracker? tracker})
      : tracker = tracker ?? TileFrameTracker();

  final TileFrameTracker tracker;
  final Map<int, TileFrame> _active = <int, TileFrame>{};

  int get activeCount => _active.length;

  /// Replace active frames with [nextFrames], disposing every superseded frame.
  void replaceBatch(List<TileFrame> nextFrames) {
    final keepIds = nextFrames.map((f) => f.tileId).toSet();
    final staleIds = _active.keys.where((id) => !keepIds.contains(id)).toList();
    for (final id in staleIds) {
      _active.remove(id)?.dispose();
    }
    for (final frame in nextFrames) {
      final prev = _active[frame.tileId];
      if (!identical(prev, frame)) {
        prev?.dispose();
        _active[frame.tileId] = frame;
      }
    }
  }

  List<TileFrame> get activeFrames =>
      List<TileFrame>.unmodifiable(_active.values);

  /// Release all active frames (e.g. when entering background or disposing).
  void releaseAll() {
    final frames = _active.values.toList();
    _active.clear();
    for (final frame in frames) {
      frame.dispose();
    }
  }
}
