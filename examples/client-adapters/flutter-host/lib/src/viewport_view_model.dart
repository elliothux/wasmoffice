import 'geometry.dart';
import 'lifecycle.dart';
import 'tile_frame.dart';
import 'touch_controller.dart';

/// Pure-Dart declarative snapshot consumed by a Flutter `CustomPainter` /
/// `Widget` shell (`InteractiveViewer` replacement + `Stack` overlays).
///
/// Keeping view projection free of `package:flutter` imports lets unit tests
/// inspect layout, handle placement, keyboard avoidance, and dirty guards in
/// headless Dart without a mobile device or display server.
class ViewportRenderModel {
  const ViewportRenderModel({
    required this.tiles,
    required this.zoom,
    required this.panX,
    required this.panY,
    required this.caretRectScreen,
    required this.handles,
    required this.composingText,
    required this.panelState,
    required this.panelHeightFraction,
    required this.keyboardInsetPx,
    required this.hasUnsavedChanges,
    required this.appState,
  });

  final List<TileFrame> tiles;
  final double zoom;
  final double panX;
  final double panY;
  final GeoRect? caretRectScreen;
  final Map<SelectionHandleKind, GeoPoint> handles;
  final String composingText;
  final BottomPanelState panelState;
  final double panelHeightFraction;
  final double keyboardInsetPx;
  final bool hasUnsavedChanges;
  final HostAppState appState;

  static double panelFractionFor(BottomPanelState state) {
    switch (state) {
      case BottomPanelState.hidden:
        return 0.0;
      case BottomPanelState.collapsed:
        return 0.10;
      case BottomPanelState.half:
        return 0.45;
      case BottomPanelState.expanded:
        return 0.85;
      case BottomPanelState.keyboardAvoided:
        return 0.0;
    }
  }

  factory ViewportRenderModel.project({
    required TouchViewportController touch,
    required HostLifecycleManager lifecycle,
  }) =>
      ViewportRenderModel(
        tiles: lifecycle.tiles.activeFrames,
        zoom: touch.zoom,
        panX: touch.panX,
        panY: touch.panY,
        caretRectScreen: touch.activeCaretScreenRect,
        handles: touch.selectionHandlePositions,
        composingText: touch.imeComposingText,
        panelState: touch.panelState,
        panelHeightFraction: panelFractionFor(touch.panelState),
        keyboardInsetPx: touch.keyboardInsetPx,
        hasUnsavedChanges: lifecycle.hasUnsavedChanges,
        appState: lifecycle.appState,
      );
}
