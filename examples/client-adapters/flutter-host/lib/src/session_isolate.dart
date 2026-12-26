import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'geometry.dart';
import 'tile_frame.dart';

/// Raw tile output produced inside the background session isolate before being
/// wrapped in [TransferableTypedData].
class RawRenderedTile {
  const RawRenderedTile({
    required this.tileId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.stride,
    required this.rgba,
  });

  final int tileId;
  final int x;
  final int y;
  final int width;
  final int height;
  final int stride;
  final Uint8List rgba;
}

/// Abstract document session hosted strictly inside the background [Isolate].
///
/// Production code implements this using `package:wasmoffice/wasmoffice.dart`
/// (`WasmofficeEngine` / `WasmofficeSession` from `bindings/dart`). Tests can
/// supply an in-memory implementation to verify the isolate protocol,
/// `TransferableTypedData` disposal, and stale-request cancellation offline.
abstract class IsolateSessionBackend {
  int get revision;

  Future<Map<String, Object?>> openDocument(
    String format,
    Uint8List bytes,
  );

  Future<List<RawRenderedTile>> renderPageTiles({
    required int page,
    required double scale,
    required int tileSize,
    required bool Function() isCancelled,
  });

  Future<PageGeometrySnapshot> queryPageGeometry(int page);

  Future<Map<String, Object?>> callJson(Map<String, Object?> request);

  Future<Uint8List> saveBytes(int revision);

  void dispose();
}

/// Top-level or static factory function sendable to [Isolate.spawn].
typedef IsolateSessionFactory = IsolateSessionBackend Function();

/// Result of a tile render request received by the UI isolate.
class RenderBatchResult {
  const RenderBatchResult({
    required this.requestId,
    required this.generation,
    required this.cancelled,
    required this.tiles,
  });

  final int requestId;
  final int generation;
  final bool cancelled;
  final List<TileFrame> tiles;
}

/// Shared mutable cancellation token owned strictly inside the worker isolate.
class _WorkerCancelState {
  int latestRequestId = 0;
  int minActiveGeneration = 0;
  bool shuttingDown = false;

  bool isStale(int requestId, int generation) =>
      shuttingDown ||
      generation < minActiveGeneration ||
      requestId < latestRequestId;
}

class _WorkerBootstrap {
  const _WorkerBootstrap({
    required this.replyPort,
    required this.factory,
  });

  final SendPort replyPort;
  final IsolateSessionFactory factory;
}

/// Dedicated background [Isolate] host owning the native document session.
///
/// The UI isolate never touches native pointers; it exchanges JSON control
/// commands, immutable [PageGeometrySnapshot] objects, and releasable
/// [TileFrame] buffers delivered via [TransferableTypedData].
class SessionIsolateHost {
  SessionIsolateHost._({
    required Isolate isolate,
    required SendPort commandPort,
    required ReceivePort responsePort,
    required this.tiles,
  })  : _isolate = isolate,
        _commandPort = commandPort,
        _responsePort = responsePort {
    _responseSub = _responsePort.listen(_handleMessage);
  }

  final Isolate _isolate;
  final SendPort _commandPort;
  final ReceivePort _responsePort;
  final TileFrameRegistry tiles;
  late final StreamSubscription<Object?> _responseSub;

  final Map<int, Completer<Object?>> _pending = <int, Completer<Object?>>{};
  int _nextRequestId = 1;
  int _latestRenderRequestId = 0;
  int _generation = 0;
  int _cancelledCount = 0;
  bool _disposed = false;

  int get currentGeneration => _generation;
  int get cancelledCount => _cancelledCount;
  bool get isDisposed => _disposed;

  /// Spawn a dedicated session isolate running [factory].
  static Future<SessionIsolateHost> spawn({
    required IsolateSessionFactory factory,
    TileFrameRegistry? tileRegistry,
  }) async {
    final readyPort = ReceivePort();
    final isolate = await Isolate.spawn<_WorkerBootstrap>(
      _workerEntry,
      _WorkerBootstrap(replyPort: readyPort.sendPort, factory: factory),
      debugName: 'wasmoffice-session-isolate',
    );
    final commandPort = await readyPort.first as SendPort;
    readyPort.close();
    return SessionIsolateHost._(
      isolate: isolate,
      commandPort: commandPort,
      responsePort: ReceivePort(),
      tiles: tileRegistry ?? TileFrameRegistry(),
    );
  }

  void _ensureOpen() {
    if (_disposed) {
      throw StateError('SessionIsolateHost has been disposed');
    }
  }

  void _handleMessage(Object? message) {
    if (message is! Map<String, Object?>) return;
    final id = message['id'] as int?;
    if (id == null) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    final error = message['error'] as String?;
    if (error != null) {
      completer.completeError(StateError(error));
      return;
    }
    completer.complete(message['result']);
  }

  Future<Object?> _send(Map<String, Object?> payload) {
    _ensureOpen();
    final id = _nextRequestId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    final msg = Map<String, Object?>.of(payload)
      ..['id'] = id
      ..['replyPort'] = _responsePort.sendPort;
    _commandPort.send(msg);
    return completer.future;
  }

  /// Advance generation on the worker isolate to cancel all stale in-flight work.
  void cancelGeneration(int nextGeneration) {
    if (_disposed) return;
    if (nextGeneration > _generation) {
      _generation = nextGeneration;
    } else {
      _generation += 1;
    }
    _commandPort.send(<String, Object?>{
      'op': 'cancelGeneration',
      'minGeneration': _generation,
    });
  }

  Future<Map<String, Object?>> openDocument(
    String format,
    Uint8List bytes,
  ) async {
    final transferable = TransferableTypedData.fromList(<Uint8List>[bytes]);
    final res = await _send(<String, Object?>{
      'op': 'open',
      'format': format,
      'bytes': transferable,
    });
    return Map<String, Object?>.from(res! as Map<Object?, Object?>);
  }

  /// Request RGBA tiles for [page] at [scale]. Superseded requests resolve with
  /// `cancelled == true` and emit zero live [TileFrame] handles.
  Future<RenderBatchResult> renderPageTiles({
    required int page,
    required double scale,
    required int tileSize,
  }) async {
    _ensureOpen();
    final reqId = _nextRequestId;
    final gen = _generation;
    _latestRenderRequestId = reqId;
    _commandPort.send(<String, Object?>{
      'op': 'latestRenderRequest',
      'requestId': reqId,
    });
    final raw = await _send(<String, Object?>{
      'op': 'renderTiles',
      'generation': gen,
      'page': page,
      'scale': scale,
      'tileSize': tileSize,
    });
    final map = raw! as Map<String, Object?>;
    final cancelled = (map['cancelled'] as bool?) ?? false;
    if (cancelled || gen < _generation || reqId < _latestRenderRequestId) {
      _cancelledCount += 1;
      return RenderBatchResult(
        requestId: reqId,
        generation: gen,
        cancelled: true,
        tiles: const <TileFrame>[],
      );
    }
    final rawTiles = (map['tiles'] as List<Object?>?) ?? const <Object?>[];
    final materialized = <TileFrame>[];
    for (final item in rawTiles) {
      final payload = item! as TransferableTilePayload;
      materialized.add(payload.materialize(tiles.tracker));
    }
    tiles.replaceBatch(materialized);
    return RenderBatchResult(
      requestId: reqId,
      generation: gen,
      cancelled: false,
      tiles: materialized,
    );
  }

  Future<PageGeometrySnapshot> queryPageGeometry(int page) async {
    final res = await _send(<String, Object?>{
      'op': 'geometry',
      'page': page,
    });
    return PageGeometrySnapshot.fromWire(res! as Map<String, Object?>);
  }

  Future<Map<String, Object?>> callJson(Map<String, Object?> request) async {
    final res = await _send(<String, Object?>{
      'op': 'callJson',
      'request': request,
    });
    return Map<String, Object?>.from(res! as Map<Object?, Object?>);
  }

  Future<Uint8List> saveBytes(int revision) async {
    final res = await _send(<String, Object?>{
      'op': 'saveBytes',
      'revision': revision,
    });
    final transferable = res! as TransferableTypedData;
    return transferable.materialize().asUint8List();
  }

  /// Idempotently dispose UI tile buffers, fail pending callers, close ports,
  /// and terminate the worker isolate.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    tiles.releaseAll();
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('SessionIsolateHost disposed'));
      }
    }
    _pending.clear();
    final ackPort = ReceivePort();
    _commandPort.send(<String, Object?>{
      'op': 'dispose',
      'ackPort': ackPort.sendPort,
    });
    try {
      await ackPort.first.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      _isolate.kill(priority: Isolate.immediate);
    } finally {
      ackPort.close();
    }
    await _responseSub.cancel();
    _responsePort.close();
  }
}

void _workerEntry(_WorkerBootstrap bootstrap) {
  final commandPort = ReceivePort();
  final backend = bootstrap.factory();
  final cancelState = _WorkerCancelState();
  bootstrap.replyPort.send(commandPort.sendPort);

  commandPort.listen((Object? rawMessage) async {
    if (rawMessage is! Map<String, Object?>) return;
    final op = rawMessage['op'] as String?;
    if (op == 'latestRenderRequest') {
      final latestId = (rawMessage['requestId'] as int?) ?? 0;
      if (latestId > cancelState.latestRequestId) {
        cancelState.latestRequestId = latestId;
      }
      return;
    }
    if (op == 'cancelGeneration') {
      final minGen = (rawMessage['minGeneration'] as int?) ?? 0;
      if (minGen > cancelState.minActiveGeneration) {
        cancelState.minActiveGeneration = minGen;
      }
      return;
    }
    if (op == 'dispose') {
      cancelState.shuttingDown = true;
      backend.dispose();
      final ackPort = rawMessage['ackPort'] as SendPort?;
      ackPort?.send(true);
      commandPort.close();
      return;
    }

    final id = rawMessage['id']! as int;
    final replyPort = rawMessage['replyPort']! as SendPort;
    try {
      switch (op) {
        case 'open':
          final format = rawMessage['format']! as String;
          final transfer = rawMessage['bytes']! as TransferableTypedData;
          final bytes = transfer.materialize().asUint8List();
          final result = await backend.openDocument(format, bytes);
          replyPort.send(<String, Object?>{'id': id, 'result': result});
        case 'renderTiles':
          final gen = (rawMessage['generation'] as int?) ?? 0;
          if (id > cancelState.latestRequestId) {
            cancelState.latestRequestId = id;
          }
          // Yield once so queued superseding requests in the same burst mark this stale.
          await Future<void>.delayed(Duration.zero);
          if (cancelState.isStale(id, gen)) {
            replyPort.send(<String, Object?>{
              'id': id,
              'result': <String, Object?>{'cancelled': true, 'tiles': const []},
            });
            return;
          }
          final page = rawMessage['page']! as int;
          final scale = (rawMessage['scale']! as num).toDouble();
          final tileSize = rawMessage['tileSize']! as int;
          final rawTiles = await backend.renderPageTiles(
            page: page,
            scale: scale,
            tileSize: tileSize,
            isCancelled: () => cancelState.isStale(id, gen),
          );
          if (cancelState.isStale(id, gen)) {
            replyPort.send(<String, Object?>{
              'id': id,
              'result': <String, Object?>{'cancelled': true, 'tiles': const []},
            });
            return;
          }
          final payloads = rawTiles
              .map(
                (t) => TransferableTilePayload(
                  tileId: t.tileId,
                  requestId: id,
                  generation: gen,
                  revision: backend.revision,
                  page: page,
                  x: t.x,
                  y: t.y,
                  width: t.width,
                  height: t.height,
                  stride: t.stride,
                  scale: scale,
                  byteLength: t.rgba.length,
                  data: TransferableTypedData.fromList(<Uint8List>[t.rgba]),
                ),
              )
              .toList();
          replyPort.send(<String, Object?>{
            'id': id,
            'result': <String, Object?>{
              'cancelled': false,
              'tiles': payloads,
            },
          });
        case 'geometry':
          final page = rawMessage['page']! as int;
          final snapshot = await backend.queryPageGeometry(page);
          replyPort.send(<String, Object?>{
            'id': id,
            'result': snapshot.toWire(),
          });
        case 'callJson':
          final req = Map<String, Object?>.from(
            rawMessage['request']! as Map<Object?, Object?>,
          );
          final result = await backend.callJson(req);
          replyPort.send(<String, Object?>{'id': id, 'result': result});
        case 'saveBytes':
          final rev = rawMessage['revision']! as int;
          final bytes = await backend.saveBytes(rev);
          replyPort.send(<String, Object?>{
            'id': id,
            'result': TransferableTypedData.fromList(<Uint8List>[bytes]),
          });
        default:
          replyPort.send(<String, Object?>{
            'id': id,
            'error': 'Unknown isolate op: $op',
          });
      }
    } catch (err) {
      replyPort.send(<String, Object?>{'id': id, 'error': err.toString()});
    }
  });
}
