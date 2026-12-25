import 'tile_frame.dart';

/// Mirrors Flutter `AppLifecycleState` without requiring `package:flutter`.
enum HostAppState {
  resumed,
  inactive,
  paused,
  detached,
}

/// Snapshot of unsaved edit protection state preserved across background transitions.
class UnsavedEditGuard {
  const UnsavedEditGuard({
    required this.revision,
    required this.dirty,
    required this.lastEditSummary,
  });

  final int revision;
  final bool dirty;
  final String lastEditSummary;
}

/// Manages mobile lifecycle transitions: cancels stale in-flight render work,
/// drops live tile memory on backgrounding, protects unsaved edits, and enforces
/// clean idempotent disposal.
class HostLifecycleManager {
  HostLifecycleManager({
    required this.tiles,
    required void Function(int nextGeneration) onCancelStaleWork,
    required Future<void> Function() onDisposeHost,
  })  : _onCancelStaleWork = onCancelStaleWork,
        _onDisposeHost = onDisposeHost;

  final TileFrameRegistry tiles;
  final void Function(int nextGeneration) _onCancelStaleWork;
  final Future<void> Function() _onDisposeHost;

  HostAppState _appState = HostAppState.resumed;
  int _renderGeneration = 0;
  int _cancelledGenerationCount = 0;
  int _currentRevision = 0;
  bool _hasUnsavedChanges = false;
  String _lastEditSummary = '';
  bool _disposed = false;

  HostAppState get appState => _appState;
  int get renderGeneration => _renderGeneration;
  int get cancelledGenerationCount => _cancelledGenerationCount;
  int get currentRevision => _currentRevision;
  bool get hasUnsavedChanges => _hasUnsavedChanges;
  bool get isDisposed => _disposed;

  UnsavedEditGuard get editGuard => UnsavedEditGuard(
        revision: _currentRevision,
        dirty: _hasUnsavedChanges,
        lastEditSummary: _lastEditSummary,
      );

  /// Record a committed document edit so background transitions preserve it.
  void recordCommittedEdit(int revision, String summary) {
    _currentRevision = revision;
    _hasUnsavedChanges = true;
    _lastEditSummary = summary;
  }

  /// Clear dirty status only after save verification succeeds.
  void markSaved(int revision) {
    _currentRevision = revision;
    _hasUnsavedChanges = false;
  }

  /// Advance the render generation to invalidate any in-flight tile requests.
  int cancelStaleWork() {
    _renderGeneration += 1;
    _cancelledGenerationCount += 1;
    _onCancelStaleWork(_renderGeneration);
    return _renderGeneration;
  }

  /// Handle app foreground/background transition without discarding unsaved edits.
  void transitionTo(HostAppState next) {
    if (_disposed) return;
    _appState = next;
    switch (next) {
      case HostAppState.inactive:
        // Cancel speculative in-flight work while keeping currently visible frames.
        cancelStaleWork();
      case HostAppState.paused:
      case HostAppState.detached:
        // Cancel stale work and release live RGBA buffers to trim OS memory pressure.
        // Unsaved document edits remain safely inside the isolate session.
        cancelStaleWork();
        tiles.releaseAll();
      case HostAppState.resumed:
        break;
    }
  }

  /// Refuse accidental close when unsaved edits exist unless [force] is true.
  bool canClose({bool force = false}) => force || !_hasUnsavedChanges;

  /// Deterministically release all tile frames and tear down the isolate host.
  Future<void> dispose({bool force = false}) async {
    if (_disposed) return;
    if (!canClose(force: force)) {
      throw StateError(
        'Cannot dispose host with unsaved changes at revision $_currentRevision',
      );
    }
    _disposed = true;
    cancelStaleWork();
    tiles.releaseAll();
    await _onDisposeHost();
  }
}
