import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasmoffice/wasmoffice.dart';
import 'package:wasmoffice_flutter_host/wasmoffice_flutter_host.dart';

/// Deterministic in-memory isolate backend used strictly to verify the
/// cross-isolate protocol, `TransferableTypedData` disposal, stale request
/// cancellation, and dirty-edit preservation without a compiled `.so`.
class _FakeIsolateBackend implements IsolateSessionBackend {
  int _revision = 0;
  int _rotation = 0;
  final List<int> _undoStack = <int>[];
  bool disposed = false;

  @override
  int get revision => _revision;

  @override
  Future<Map<String, Object?>> openDocument(
    String format,
    Uint8List bytes,
  ) async {
    final decoded = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
    _revision = (decoded['revision'] as int?) ?? 0;
    _rotation = (decoded['rotation'] as int?) ?? 0;
    _undoStack.clear();
    return <String, Object?>{
      'format': format,
      'revision': _revision,
      'rotation': _rotation,
    };
  }

  @override
  Future<List<RawRenderedTile>> renderPageTiles({
    required int page,
    required double scale,
    required int tileSize,
    required bool Function() isCancelled,
  }) async {
    final tiles = <RawRenderedTile>[];
    for (var i = 0; i < 4; i++) {
      if (isCancelled()) return const <RawRenderedTile>[];
      final w = tileSize;
      final h = tileSize;
      final stride = w * 4;
      final rgba = Uint8List(stride * h);
      rgba.fillRange(0, rgba.length, (i * 40 + _rotation) & 0xFF);
      tiles.add(
        RawRenderedTile(
          tileId: page * 100 + i,
          x: (i % 2) * tileSize,
          y: (i ~/ 2) * tileSize,
          width: w,
          height: h,
          stride: stride,
          rgba: rgba,
        ),
      );
    }
    return tiles;
  }

  @override
  Future<PageGeometrySnapshot> queryPageGeometry(int page) async =>
      PageGeometrySnapshot(
        revision: _revision,
        layoutId: 1,
        page: page,
        width: 612,
        height: 792,
        carets: const <GeometryCaretStop>[
          GeometryCaretStop(paragraph: 0, offset: 0, x: 50, y: 80, height: 16),
          GeometryCaretStop(paragraph: 0, offset: 1, x: 64, y: 80, height: 16),
          GeometryCaretStop(paragraph: 0, offset: 2, x: 78, y: 80, height: 16),
          GeometryCaretStop(paragraph: 0, offset: 3, x: 92, y: 80, height: 16),
        ],
        objects: const <GeometryHitObject>[
          GeometryHitObject(
            id: 'card',
            width: 100,
            height: 40,
            transform: <double>[0, 1, -1, 0, 200, 100],
            zIndex: 2,
          ),
        ],
      );

  @override
  Future<Map<String, Object?>> callJson(Map<String, Object?> request) async {
    final op = request['operation'] as String?;
    if (op == 'rotatePage') {
      _undoStack.add(_rotation);
      final deg = (request['degrees'] as int?) ?? 0;
      _rotation = (_rotation + deg) % 360;
      _revision += 1;
      return <String, Object?>{'revision': _revision, 'rotation': _rotation};
    }
    if (op == 'undo') {
      if (_undoStack.isNotEmpty) {
        _rotation = _undoStack.removeLast();
        _revision += 1;
      }
      return <String, Object?>{'revision': _revision, 'rotation': _rotation};
    }
    if (op == 'query') {
      return <String, Object?>{'revision': _revision, 'rotation': _rotation};
    }
    throw StateError('Unsupported fake op: $op');
  }

  @override
  Future<Uint8List> saveBytes(int revision) async => Uint8List.fromList(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'revision': revision,
            'rotation': _rotation,
          }),
        ),
      );

  @override
  void dispose() {
    disposed = true;
  }
}

IsolateSessionBackend _createFakeBackend() => _FakeIsolateBackend();

const String _nativeLibRelativePath =
    '../../../modules/ffi-native/_build/native/release/libwasmoffice_native.so';

void main() {
  test('isolate renders transferable tiles, cancels stale bursts, and releases all buffers', () async {
    final host = await SessionIsolateHost.spawn(factory: _createFakeBackend);
    final payload = Uint8List.fromList(
      utf8.encode(jsonEncode(<String, Object?>{'revision': 0, 'rotation': 0})),
    );
    final opened = await host.openDocument('pdf', payload);
    expect(opened['format'], equals('pdf'));

    // Burst 3 renders; the first 2 should be cancelled as stale.
    final f1 = host.renderPageTiles(page: 1, scale: 0.5, tileSize: 32);
    final f2 = host.renderPageTiles(page: 1, scale: 0.75, tileSize: 32);
    final f3 = host.renderPageTiles(page: 1, scale: 1.0, tileSize: 32);
    final results = await Future.wait(<Future<RenderBatchResult>>[f1, f2, f3]);

    expect(results[0].cancelled, isTrue);
    expect(results[1].cancelled, isTrue);
    expect(results[2].cancelled, isFalse);
    expect(results[2].tiles.length, equals(4));
    expect(host.cancelledCount, equals(2));

    final expectedBytes = 4 * 32 * 32 * 4;
    expect(host.tiles.tracker.liveCount, equals(4));
    expect(host.tiles.tracker.liveBytes, equals(expectedBytes));

    final firstTile = results[2].tiles.first;
    expect(firstTile.pixels.length, equals(32 * 32 * 4));

    // Double-dispose is idempotent and use-after-dispose throws.
    host.tiles.releaseAll();
    firstTile.dispose();
    expect(() => firstTile.pixels, throwsStateError);
    expect(host.tiles.tracker.liveCount, equals(0));
    expect(host.tiles.tracker.liveBytes, equals(0));
    expect(host.tiles.tracker.allocatedCount, equals(4));
    expect(host.tiles.tracker.disposedCount, equals(4));

    await host.dispose();
    expect(host.isDisposed, isTrue);
  });

  test('pinch-zoom clamps cleanly and keeps focal point and caret accurate', () {
    final touch = TouchViewportController(
      minZoom: 0.25,
      maxZoom: 4.0,
      initialZoom: 1.0,
      dpr: 2.0,
    );
    touch.setGeometry(
      const PageGeometrySnapshot(
        revision: 1,
        layoutId: 1,
        page: 1,
        width: 612,
        height: 792,
        carets: <GeometryCaretStop>[
          GeometryCaretStop(paragraph: 0, offset: 0, x: 50, y: 80, height: 16),
          GeometryCaretStop(paragraph: 0, offset: 1, x: 70, y: 80, height: 16),
        ],
      ),
    );

    const focal = GeoPoint(200, 300);
    final beforePage = touch.screenToPage(focal.x, focal.y);
    touch.pinchZoom(10.0, focal);
    expect(touch.zoom, equals(4.0));
    final afterMaxPage = touch.screenToPage(focal.x, focal.y);
    expect((afterMaxPage.x - beforePage.x).abs(), lessThan(1e-6));
    expect((afterMaxPage.y - beforePage.y).abs(), lessThan(1e-6));

    touch.pinchZoom(0.01, focal);
    expect(touch.zoom, equals(0.25));
    final afterMinPage = touch.screenToPage(focal.x, focal.y);
    expect((afterMinPage.x - beforePage.x).abs(), lessThan(1e-6));
    expect((afterMinPage.y - beforePage.y).abs(), lessThan(1e-6));

    touch.setPan(10, 20);
    touch.beginLongPress(touch.pageToScreen(70, 88));
    expect(touch.triggerLongPress(), isTrue);
    final caretRect = touch.activeCaretScreenRect!;
    final roundtrip = touch.screenToPage(caretRect.x, caretRect.y);
    expect((roundtrip.x - 70.0).abs(), lessThan(1e-6));
    expect((roundtrip.y - 80.0).abs(), lessThan(1e-6));
  });

  test('long-press, selection handles, IME deltas, and bottom panel work offline', () async {
    final host = await SessionIsolateHost.spawn(factory: _createFakeBackend);
    final geo = await host.queryPageGeometry(1);
    final touch = TouchViewportController(dpr: 1.0);
    touch.setGeometry(geo);

    // Rotated object hit check inside isolate-delivered geometry snapshot.
    expect(geo.hitTestObject(180, 150)?.id, equals('card'));
    expect(geo.hitTestObject(10, 10), isNull);

    // Long-press selects span [1, 2]; dragging end handle emits one commit on release.
    touch.beginLongPress(const GeoPoint(64, 88));
    expect(touch.triggerLongPress(), isTrue);
    expect(touch.selectionAnchorOffset, equals(1));
    expect(touch.selectionFocusOffset, equals(2));

    expect(touch.beginHandleDrag(SelectionHandleKind.end), isTrue);
    touch.updateHandleDrag(const GeoPoint(78, 88));
    touch.updateHandleDrag(const GeoPoint(92, 88));
    expect(touch.handleDragMoveCount, equals(2));
    final commit = touch.endHandleDrag()!;
    expect(commit.anchorOffset, equals(1));
    expect(commit.focusOffset, equals(3));
    expect(touch.selectionHandlePositions.keys,
        containsAll(<SelectionHandleKind>[
          SelectionHandleKind.start,
          SelectionHandleKind.end,
        ]));

    // Soft-keyboard IME delta including surrogate-pair emoji safety.
    touch.syncLineText('Hi 😀!');
    final delta = touch.applySoftKeyboardText('Hi 🚀!');
    expect(delta, isNotNull);
    expect(delta!.replacement, equals('🚀'));
    // Ensure high/low surrogate pair was never split.
    expect(delta.replaceStartUtf16, equals(3));
    expect(delta.replaceEndUtf16, equals(5));

    touch.updateImeComposing('zhong', 0, 5);
    expect(touch.isComposing, isTrue);
    expect(touch.cancelImeComposing(), isTrue);
    expect(touch.isComposing, isFalse);

    touch.updateImeComposing('nihao', 0, 5);
    final imeCommit = touch.commitImeComposing('你好')!;
    expect(imeCommit.replacement, equals('你好'));
    expect(touch.isComposing, isFalse);

    // Bottom panel yields to soft keyboard and restores when dismissed.
    touch.setPanelState(BottomPanelState.half);
    expect(touch.panelState, equals(BottomPanelState.half));
    touch.setKeyboardInset(300);
    expect(touch.panelState, equals(BottomPanelState.keyboardAvoided));
    touch.setKeyboardInset(0);
    expect(touch.panelState, equals(BottomPanelState.half));

    await host.dispose();
  });

  test('background lifecycle cancels stale work, trims tiles, and protects unsaved edits', () async {
    final host = await SessionIsolateHost.spawn(factory: _createFakeBackend);
    final lifecycle = HostLifecycleManager(
      tiles: host.tiles,
      onCancelStaleWork: host.cancelGeneration,
      onDisposeHost: host.dispose,
    );
    final touch = TouchViewportController();

    await host.openDocument(
      'pdf',
      Uint8List.fromList(
        utf8.encode(jsonEncode(<String, Object?>{'revision': 0, 'rotation': 0})),
      ),
    );
    await host.renderPageTiles(page: 1, scale: 1.0, tileSize: 32);
    expect(host.tiles.tracker.liveCount, equals(4));

    final edited = await host.callJson(<String, Object?>{
      'operation': 'rotatePage',
      'degrees': 90,
    });
    lifecycle.recordCommittedEdit(edited['revision']! as int, 'rotate +90');
    expect(lifecycle.hasUnsavedChanges, isTrue);
    expect(lifecycle.canClose(), isFalse);
    await expectLater(lifecycle.dispose(), throwsStateError);

    // Entering inactive cancels in-flight generation; paused frees live tiles
    // while keeping unsaved document state intact in the isolate.
    final prevGen = lifecycle.renderGeneration;
    lifecycle.transitionTo(HostAppState.inactive);
    expect(lifecycle.renderGeneration, equals(prevGen + 1));
    lifecycle.transitionTo(HostAppState.paused);
    expect(host.tiles.tracker.liveCount, equals(0));
    expect(lifecycle.hasUnsavedChanges, isTrue);

    final model = ViewportRenderModel.project(touch: touch, lifecycle: lifecycle);
    expect(model.hasUnsavedChanges, isTrue);
    expect(model.tiles, isEmpty);

    // Confirm edit survives pause -> resume, undo restores state, and save clears dirty flag.
    lifecycle.transitionTo(HostAppState.resumed);
    final stillEdited = await host.callJson(<String, Object?>{'operation': 'query'});
    expect(stillEdited['rotation'], equals(90));
    final undone = await host.callJson(<String, Object?>{'operation': 'undo'});
    expect(undone['rotation'], equals(0));
    final saved = await host.saveBytes(undone['revision']! as int);
    lifecycle.markSaved(undone['revision']! as int);
    expect(saved, isNotEmpty);
    expect(lifecycle.canClose(), isTrue);

    await lifecycle.dispose();
    expect(host.isDisposed, isTrue);
    expect(host.tiles.tracker.liveCount, equals(0));
    expect(host.tiles.tracker.liveBytes, equals(0));
  });

  final hasNativeLib = File(_nativeLibRelativePath).existsSync();
  test(
    'native edit -> undo -> save -> reopen parity via bindings/dart and libwasmoffice_native.so',
    () async {
      final libPath = File(_nativeLibRelativePath).resolveSymbolicLinksSync();
      // Create a valid empty PDF via bindings/dart directly.
      final seedEngine = WasmofficeEngine.open(libraryPath: libPath);
      final seedSession = seedEngine.openSession(WasmofficeFormat.pdf);
      final Uint8List seedPdf;
      try {
        final budget = seedSession.callJson(const <String, Object?>{
          'operation': 'defaultPdfBudget',
        });
        seedSession.callJson(<String, Object?>{
          'operation': 'createPdf',
          'width': 612,
          'height': 792,
          'budget': budget,
        });
        final saved = seedSession.callJson(const <String, Object?>{
          'operation': 'savePdf',
          'revision': 0,
        })! as Map<String, Object?>;
        seedPdf = seedSession.takeOutput(saved['bytes']! as int)!;
      } finally {
        seedSession.dispose();
      }

      final host = await SessionIsolateHost.spawn(
        factory: () => WasmofficeNativeBackend(libraryPath: libPath),
      );
      try {
        final opened = await host.openDocument('pdf', seedPdf);
        final pages = opened['pages']! as List<Object?>;
        final pageId = (pages.first! as Map<Object?, Object?>)['id']! as String;

        final rotated = await host.callJson(<String, Object?>{
          'operation': 'rotatePdfPages',
          'revision': 0,
          'pages': <String>[pageId],
          'degrees': 90,
        });
        final revAfterEdit = (rotated['revision'] as int?) ?? 1;
        final qEdited = await host.callJson(const <String, Object?>{
          'operation': 'queryPdf',
        });
        final rotEdited =
            ((qEdited['pages']! as List<Object?>).first! as Map<Object?, Object?>)['rotate'];
        expect(rotEdited, equals(90));

        final undone = await host.callJson(<String, Object?>{
          'operation': 'undoPdf',
          'revision': revAfterEdit,
        });
        final revAfterUndo = (undone['revision'] as int?) ?? (revAfterEdit + 1);
        final qUndone = await host.callJson(const <String, Object?>{
          'operation': 'queryPdf',
        });
        final rotUndone =
            ((qUndone['pages']! as List<Object?>).first! as Map<Object?, Object?>)['rotate'];
        expect(rotUndone, equals(0));

        final roundtripBytes = await host.saveBytes(revAfterUndo);
        final reopened = await host.openDocument('pdf', roundtripBytes);
        final rotReopened =
            ((reopened['pages']! as List<Object?>).first! as Map<Object?, Object?>)['rotate'];
        expect(rotReopened, equals(0));
      } finally {
        await host.dispose();
      }
    },
    skip: !hasNativeLib
        ? 'Requires built libwasmoffice_native.so (Wave 4 integration)'
        : false,
  );
}
