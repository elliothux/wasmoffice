import 'geometry.dart';

/// Bottom sheet detent state machine for mobile formatting/inspector panels.
enum BottomPanelState {
  hidden,
  collapsed,
  half,
  expanded,
  keyboardAvoided,
}

/// Which mobile selection handle is currently being dragged.
enum SelectionHandleKind {
  start,
  end,
}

/// Minimal UTF-16 replacement delta emitted by the soft-keyboard IME controller.
class ImeTextDelta {
  const ImeTextDelta({
    required this.replaceStartUtf16,
    required this.replaceEndUtf16,
    required this.replacement,
    required this.newSelectionUtf16,
  });

  final int replaceStartUtf16;
  final int replaceEndUtf16;
  final String replacement;
  final int newSelectionUtf16;
}

/// Pending selection commit emitted once when a touch selection handle drag ends.
class SelectionCommit {
  const SelectionCommit({
    required this.anchorOffset,
    required this.focusOffset,
  });

  final int anchorOffset;
  final int focusOffset;
}

/// Pure-Dart mobile touch, pinch-zoom, handle, soft-keyboard IME, and bottom
/// panel state machine shared between headless tests and Flutter widgets.
class TouchViewportController {
  TouchViewportController({
    this.minZoom = 0.25,
    this.maxZoom = 4.0,
    double initialZoom = 1.0,
    this.dpr = 1.0,
    this.longPressDuration = const Duration(milliseconds: 450),
  }) : _zoom = initialZoom.clamp(minZoom, maxZoom);

  final double minZoom;
  final double maxZoom;
  final double dpr;
  final Duration longPressDuration;

  double _zoom;
  double _panX = 0.0;
  double _panY = 0.0;
  double _keyboardInsetPx = 0.0;

  PageGeometrySnapshot? _geometry;
  GeometryCaretStop? _activeCaret;
  int? _selectionAnchorOffset;
  int? _selectionFocusOffset;
  SelectionHandleKind? _draggingHandle;
  int _handleDragMoveCount = 0;

  bool _longPressPending = false;
  GeoPoint? _longPressStartScreen;

  String _imeComposingText = '';
  int _imeComposingStartUtf16 = 0;
  int _imeComposingEndUtf16 = 0;
  String _lastKnownLineText = '';

  BottomPanelState _panelState = BottomPanelState.hidden;
  BottomPanelState _panelStateBeforeKeyboard = BottomPanelState.hidden;

  double get zoom => _zoom;
  double get panX => _panX;
  double get panY => _panY;
  double get keyboardInsetPx => _keyboardInsetPx;
  PageGeometrySnapshot? get geometry => _geometry;
  GeometryCaretStop? get activeCaret => _activeCaret;
  int? get selectionAnchorOffset => _selectionAnchorOffset;
  int? get selectionFocusOffset => _selectionFocusOffset;
  SelectionHandleKind? get draggingHandle => _draggingHandle;
  int get handleDragMoveCount => _handleDragMoveCount;
  bool get longPressPending => _longPressPending;
  bool get isComposing => _imeComposingText.isNotEmpty;
  String get imeComposingText => _imeComposingText;
  BottomPanelState get panelState => _panelState;

  void setGeometry(PageGeometrySnapshot snapshot) {
    _geometry = snapshot;
  }

  /// Convert screen point to page point using active zoom, DPR, and pan.
  GeoPoint screenToPage(double screenX, double screenY) {
    final s = _zoom * dpr;
    return GeoPoint((screenX - _panX) / s, (screenY - _panY) / s);
  }

  /// Convert page point to screen point using active zoom, DPR, and pan.
  GeoPoint pageToScreen(double pageX, double pageY) {
    final s = _zoom * dpr;
    return GeoPoint(_panX + pageX * s, _panY + pageY * s);
  }

  /// Apply pinch-zoom around [focalScreen], clamping zoom to `[minZoom, maxZoom]`
  /// while keeping the document point beneath [focalScreen] visually pinned.
  void pinchZoom(double scaleFactor, GeoPoint focalScreen) {
    if (!scaleFactor.isFinite || scaleFactor <= 0) {
      throw ArgumentError.value(scaleFactor, 'scaleFactor', 'must be > 0');
    }
    final pageUnderFocal = screenToPage(focalScreen.x, focalScreen.y);
    _zoom = (_zoom * scaleFactor).clamp(minZoom, maxZoom);
    final s = _zoom * dpr;
    _panX = focalScreen.x - pageUnderFocal.x * s;
    _panY = focalScreen.y - pageUnderFocal.y * s;
  }

  void setPan(double panX, double panY) {
    _panX = panX;
    _panY = panY;
  }

  /// Screen-space rectangle of the active caret after pinch-zoom and pan.
  GeoRect? get activeCaretScreenRect {
    final caret = _activeCaret;
    if (caret == null) return null;
    final s = _zoom * dpr;
    final origin = pageToScreen(caret.x, caret.y);
    return GeoRect(origin.x, origin.y, 2.0 * dpr, caret.height * s);
  }

  /// Screen-space positions for mobile start/end selection handles.
  Map<SelectionHandleKind, GeoPoint> get selectionHandlePositions {
    final geo = _geometry;
    final anchor = _selectionAnchorOffset;
    final focus = _selectionFocusOffset;
    if (geo == null || anchor == null || focus == null) return const {};
    GeometryCaretStop? findOffset(int target) {
      for (final c in geo.carets) {
        if (c.offset == target) return c;
      }
      return null;
    }

    final lowOffset = anchor <= focus ? anchor : focus;
    final highOffset = anchor <= focus ? focus : anchor;
    final startStop = findOffset(lowOffset);
    final endStop = findOffset(highOffset);
    final result = <SelectionHandleKind, GeoPoint>{};
    if (startStop != null) {
      result[SelectionHandleKind.start] =
          pageToScreen(startStop.x, startStop.y + startStop.height);
    }
    if (endStop != null) {
      result[SelectionHandleKind.end] =
          pageToScreen(endStop.x, endStop.y + endStop.height);
    }
    return result;
  }

  /// Record finger-down to initiate a potential long-press selection.
  void beginLongPress(GeoPoint screenPoint) {
    _longPressPending = true;
    _longPressStartScreen = screenPoint;
  }

  /// Cancel long-press if pointer moves past slop or lifts early.
  void cancelLongPress() {
    _longPressPending = false;
    _longPressStartScreen = null;
  }

  /// Confirm long-press after [longPressDuration], selecting the caret word span.
  bool triggerLongPress() {
    final start = _longPressStartScreen;
    final geo = _geometry;
    if (!_longPressPending || start == null || geo == null) return false;
    _longPressPending = false;
    final pagePt = screenToPage(start.x, start.y);
    final hit = geo.hitTestCaret(pagePt.x, pagePt.y);
    if (hit == null) return false;
    _activeCaret = hit;
    final nextOffset = _nextStopOffset(geo, hit.offset);
    _selectionAnchorOffset = hit.offset;
    _selectionFocusOffset = nextOffset;
    return true;
  }

  int _nextStopOffset(PageGeometrySnapshot geo, int current) {
    var best = current;
    for (final c in geo.carets) {
      if (c.offset > current && (best == current || c.offset < best)) {
        best = c.offset;
      }
    }
    return best;
  }

  /// Begin dragging a touch selection handle locally (zero backend commits).
  bool beginHandleDrag(SelectionHandleKind kind) {
    if (_selectionAnchorOffset == null || _selectionFocusOffset == null) {
      return false;
    }
    _draggingHandle = kind;
    _handleDragMoveCount = 0;
    return true;
  }

  /// Update the dragged selection handle locally without emitting core commands.
  void updateHandleDrag(GeoPoint screenPoint) {
    final kind = _draggingHandle;
    final geo = _geometry;
    if (kind == null || geo == null) return;
    final pagePt = screenToPage(screenPoint.x, screenPoint.y);
    final hit = geo.hitTestCaret(pagePt.x, pagePt.y);
    if (hit == null) return;
    _handleDragMoveCount += 1;
    _activeCaret = hit;
    if (kind == SelectionHandleKind.start) {
      _selectionAnchorOffset = hit.offset;
    } else {
      _selectionFocusOffset = hit.offset;
    }
  }

  /// End handle drag and emit a single [SelectionCommit] for the core session.
  SelectionCommit? endHandleDrag() {
    final kind = _draggingHandle;
    _draggingHandle = null;
    final anchor = _selectionAnchorOffset;
    final focus = _selectionFocusOffset;
    if (kind == null || anchor == null || focus == null) return null;
    return SelectionCommit(anchorOffset: anchor, focusOffset: focus);
  }

  /// Seed the IME controller's mirrored text for soft-keyboard diff computation.
  void syncLineText(String lineText) {
    _lastKnownLineText = lineText;
  }

  /// Track active soft-keyboard composing text without mutating the document core.
  void updateImeComposing(String composingText, int startUtf16, int endUtf16) {
    _imeComposingText = composingText;
    _imeComposingStartUtf16 = startUtf16;
    _imeComposingEndUtf16 = endUtf16;
  }

  /// Cancel active IME composition cleanly with zero document mutation.
  bool cancelImeComposing() {
    if (_imeComposingText.isEmpty) return false;
    _imeComposingText = '';
    _imeComposingStartUtf16 = 0;
    _imeComposingEndUtf16 = 0;
    return true;
  }

  /// Commit the active IME composition into a single UTF-16 delta.
  ImeTextDelta? commitImeComposing(String committedText) {
    if (_imeComposingText.isEmpty && committedText.isEmpty) return null;
    final start = _imeComposingStartUtf16;
    final end = _imeComposingEndUtf16;
    _imeComposingText = '';
    _imeComposingStartUtf16 = 0;
    _imeComposingEndUtf16 = 0;
    if (start <= end && end <= _lastKnownLineText.length) {
      _lastKnownLineText =
          _lastKnownLineText.replaceRange(start, end, committedText);
    }
    return ImeTextDelta(
      replaceStartUtf16: start,
      replaceEndUtf16: end,
      replacement: committedText,
      newSelectionUtf16: start + committedText.length,
    );
  }

  /// Compute a minimal grapheme/surrogate-safe UTF-16 delta between the
  /// previous mirrored line text and [nextText] from a mobile soft keyboard.
  ImeTextDelta? applySoftKeyboardText(String nextText) {
    final prev = _lastKnownLineText;
    if (prev == nextText) return null;
    var prefix = 0;
    final minLen = prev.length < nextText.length ? prev.length : nextText.length;
    while (prefix < minLen && prev.codeUnitAt(prefix) == nextText.codeUnitAt(prefix)) {
      prefix += 1;
    }
    // Never split a UTF-16 surrogate pair at the prefix boundary.
    if (prefix > 0 &&
        prefix < prev.length &&
        _isHighSurrogate(prev.codeUnitAt(prefix - 1))) {
      prefix -= 1;
    }
    var prevEnd = prev.length;
    var nextEnd = nextText.length;
    while (prevEnd > prefix &&
        nextEnd > prefix &&
        prev.codeUnitAt(prevEnd - 1) == nextText.codeUnitAt(nextEnd - 1)) {
      prevEnd -= 1;
      nextEnd -= 1;
    }
    // Never split a UTF-16 surrogate pair at the suffix boundary.
    if (prevEnd < prev.length && _isLowSurrogate(prev.codeUnitAt(prevEnd))) {
      prevEnd += 1;
      nextEnd += 1;
    }
    final replacement = nextText.substring(prefix, nextEnd);
    _lastKnownLineText = nextText;
    return ImeTextDelta(
      replaceStartUtf16: prefix,
      replaceEndUtf16: prevEnd,
      replacement: replacement,
      newSelectionUtf16: nextEnd,
    );
  }

  bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
  bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

  /// Transition the bottom panel explicitly.
  void setPanelState(BottomPanelState next) {
    if (_keyboardInsetPx > 0 &&
        (next == BottomPanelState.half || next == BottomPanelState.expanded)) {
      _panelStateBeforeKeyboard = next;
      _panelState = BottomPanelState.keyboardAvoided;
      return;
    }
    _panelState = next;
  }

  /// Update soft-keyboard bottom inset, collapsing overlapping panels safely.
  void setKeyboardInset(double insetPx) {
    if (!insetPx.isFinite || insetPx < 0) {
      throw ArgumentError.value(insetPx, 'insetPx', 'must be >= 0');
    }
    final wasOpen = _keyboardInsetPx > 0;
    _keyboardInsetPx = insetPx;
    if (insetPx > 0 && !wasOpen) {
      _panelStateBeforeKeyboard = _panelState;
      if (_panelState == BottomPanelState.half ||
          _panelState == BottomPanelState.expanded) {
        _panelState = BottomPanelState.keyboardAvoided;
      }
    } else if (insetPx == 0 && wasOpen) {
      if (_panelState == BottomPanelState.keyboardAvoided) {
        _panelState = _panelStateBeforeKeyboard;
      }
    }
  }
}
