import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/product.dart';
import '../../domain/entities/sticker_placement.dart';
import '../../domain/sticker_board_layout.dart';
import '../providers/grocery_providers.dart';
import 'lifted_sticker.dart';
import 'notebook_page.dart';
import 'product_tile.dart';
import 'sticker_handle.dart';
import 'sticker_outline.dart';
import 'sticker_view.dart';

/// Products as stickers placed freely, without overlapping each other.
///
/// While [arranging], stickers are dragged, resized and rotated. Otherwise they
/// respond to the usual product taps and the board scrolls.
class StickerBoard extends ConsumerStatefulWidget {
  const StickerBoard({
    required this.products,
    required this.paper,
    required this.shoppingOnly,
    required this.arranging,
    required this.onArrange,
    super.key,
  });

  final List<Product> products;
  final Color paper;

  /// Shows only what needs buying, closing the empty space between stickers.
  final bool shoppingOnly;
  final bool arranging;

  /// Called when the user asks to arrange from a product's menu.
  final VoidCallback onArrange;

  @override
  ConsumerState<StickerBoard> createState() => _StickerBoardState();
}

class _StickerBoardState extends ConsumerState<StickerBoard> {
  /// Space below the last sticker.
  static const _bottomPadding = 24.0;
  static const _scrollbarWidth = 8.0;

  /// Leaves the holes of the page and the scrollbar their own strips, where they
  /// can't be mixed with a sticker.
  static const _sideMargins =
      EdgeInsets.only(left: NotebookPage.margin, right: 11);
  static const _handleSize = 36.0;
  static const _handleReach = 26.0;
  static const _autoScrollEdge = 56.0;
  static const _autoScrollStep = 9.0;
  static const _snapAngle = 4 * pi / 180;

  final _scrollController = ScrollController();
  final _viewportKey = GlobalKey();

  /// Null until the saved arrangement is loaded.
  Map<String, StickerPlacement>? _placements;
  Map<String, PlacedSticker> _stickers = const {};
  Map<String, StickerBody> _bodies = const {};

  /// What each body was built from, to rebuild only the ones that change.
  Map<String, Object> _bodySources = const {};

  String? _selectedId;

  /// Fingers on the selected sticker, in viewport coordinates.
  final Map<int, Offset> _pointers = {};
  _Grab? _grab;
  bool _blocked = false;
  Timer? _autoScroll;

  double _unit = 1;

  @override
  void didUpdateWidget(StickerBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.arranging && !widget.arranging) {
      if (_grab != null) _finishGrab();
      _selectedId = null;
    }
  }

  @override
  void dispose() {
    _autoScroll?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  // Layout

  /// Rebuilds the arrangement when products, names or drawings change.
  void _updateStickers(TextStyle labelStyle, TextScaler textScaler) {
    final saved = _placements;
    if (saved == null) return;
    final outlines = {
      for (final product in widget.products) product.id: _outlineOf(product),
    };
    // Wait for every drawing, so none takes the place of one still loading.
    if (outlines.containsValue(null)) return;
    final bodies = <String, StickerBody>{};
    final sources = <String, Object>{};
    for (final product in widget.products) {
      final outline = outlines[product.id]!;
      final source = (product.name, outline, labelStyle, textScaler);
      sources[product.id] = source;
      bodies[product.id] = _bodySources[product.id] == source
          ? _bodies[product.id]!
          : StickerBody(
              outline: outline,
              labelSize: _measure(product.name, labelStyle, textScaler),
            );
    }
    if (mapEquals(bodies, _bodies)) return;

    // A sticker being dragged stays under the finger.
    final dragged = _grab == null ? null : _stickers[_selectedId];
    final placements = {
      ...saved,
      if (dragged != null) _selectedId!: dragged.placement,
    };
    // Whatever changed makes room for what didn't.
    bool isUnchanged(String id) => _bodies[id] == bodies[id];
    final order = [
      ...bodies.keys.where(isUnchanged),
      ...bodies.keys.where((id) => !isUnchanged(id)),
    ];
    _stickers = StickerBoardLayout.arrange(
      {for (final id in order) id: bodies[id]!},
      placements,
    );
    _bodies = bodies;
    _bodySources = sources;
    if (!_stickers.containsKey(_selectedId)) _selectedId = null;

    final moved = {
      for (final MapEntry(key: id, value: sticker) in _stickers.entries)
        if (saved[id] != sticker.placement) id: sticker.placement,
    };
    if (moved.isNotEmpty) _save(moved);
  }

  List<Offset>? _outlineOf(Product product) {
    final imageSrc = product.imageSrc;
    if (imageSrc == null) return placeholderOutline;
    return ref.watch(stickerArtworkProvider(imageSrc)).when(
          loading: () => null,
          error: (_, __) => placeholderOutline,
          data: (artwork) => artwork?.outline ?? placeholderOutline,
        );
  }

  Size _measure(String name, TextStyle style, TextScaler textScaler) {
    final painter = TextPainter(
      text: TextSpan(text: name, style: style),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    // Text doesn't scale perfectly, so leave a little room on the sides.
    final size = Size(painter.width + 4, painter.height);
    painter.dispose();
    return size;
  }

  void _save(Map<String, StickerPlacement> placements) {
    _placements!.addAll(placements);
    final messenger = ScaffoldMessenger.maybeOf(context);
    unawaited(
      ref
          .read(stickerPlacementRepositoryProvider)
          .save(placements)
          .catchError((Object error) {
        messenger?.showSnackBar(
          SnackBar(content: Text('No se pudo guardar la posición: $error')),
        );
      }),
    );
  }

  // Arranging

  double get _scrollOffset =>
      _scrollController.hasClients ? _scrollController.offset : 0;

  Offset _toBoard(Offset viewportPosition) =>
      (viewportPosition + Offset(0, _scrollOffset)) / _unit;

  double _handleDirection(StickerHandle handle) {
    final grab = _grab;
    // While turning, the button goes around with the finger.
    if (grab == null || grab.handle != handle || !grab.turns) {
      return handle.direction;
    }
    final center = _stickers[_selectedId]!.placement.position;
    return (_toBoard(_pointers.values.first) - center).direction;
  }

  /// Handles sit just outside the sticker's outline, but stay reachable when it
  /// touches an edge of the board.
  Offset _handlePosition(PlacedSticker sticker, StickerHandle handle) {
    final margin = _handleSize / 2 / _unit;
    final center = sticker.placement.position;
    final direction = Offset.fromDirection(_handleDirection(handle));
    final edge = sticker.outline
        .map((point) => point - center)
        .map((point) => point.dx * direction.dx + point.dy * direction.dy)
        .reduce(max);
    final position = center + direction * (edge + margin);
    return Offset(
      position.dx.clamp(margin, StickerBoardLayout.width - margin),
      max(position.dy, margin),
    );
  }

  StickerHandle? _handleAt(Offset point) {
    final selected = _stickers[_selectedId];
    if (selected == null) return null;
    double distance(StickerHandle handle) =>
        (_handlePosition(selected, handle) - point).distance * _unit;
    final nearest = StickerHandle.values
        .reduce((a, b) => distance(b) < distance(a) ? b : a);
    return distance(nearest) <= _handleReach ? nearest : null;
  }

  String? _stickerAt(Offset point) {
    for (final MapEntry(key: id, value: sticker) in _stickers.entries) {
      if (sticker.contains(point)) return id;
    }
    return null;
  }

  /// Whether a touch is for a sticker. The rest scroll the board.
  bool _claims(Offset viewportPosition) {
    if (!widget.arranging) return false;
    if (_pointers.isNotEmpty) return true;
    final point = _toBoard(viewportPosition);
    return _handleAt(point) != null || _stickerAt(point) != null;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!widget.arranging) return;
    if (_pointers.isNotEmpty) {
      // A second finger anywhere resizes and rotates, as small stickers have
      // no room for two.
      if (_pointers.length > 1 || _grab?.handle != null) return;
      _pointers[event.pointer] = event.localPosition;
      setState(_startGrab);
      return;
    }
    final point = _toBoard(event.localPosition);
    final handle = _handleAt(point);
    final id = handle != null ? _selectedId : _stickerAt(point);
    if (id == null) return;
    _pointers[event.pointer] = event.localPosition;
    setState(() {
      _selectedId = id;
      _startGrab(handle);
    });
    if (handle == null) unawaited(HapticFeedback.mediumImpact());
    _autoScroll = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _scrollNearEdges(),
    );
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    _applyGrab();
  }

  void _onPointerEnd(PointerEvent event) {
    if (_pointers.remove(event.pointer) == null) return;
    if (_pointers.isEmpty) {
      if (_grab?.handle == null) unawaited(HapticFeedback.lightImpact());
      setState(_finishGrab);
    } else {
      setState(_startGrab);
    }
  }

  void _startGrab([StickerHandle? handle]) {
    final selected = _stickers[_selectedId];
    if (selected == null) return;
    _grab = _Grab(
      start: selected.placement,
      handle: handle,
      points: [for (final pointer in _pointers.values) _toBoard(pointer)],
    );
  }

  void _applyGrab() {
    final id = _selectedId;
    final current = _stickers[id];
    final grab = _grab;
    if (id == null || current == null || grab == null) return;
    final target = grab.target(
      [for (final pointer in _pointers.values) _toBoard(pointer)],
      near: current.placement.rotation,
      snapAngle: _snapAngle,
    );
    final moved = StickerBoardLayout.moveToward(
      current,
      target,
      [
        for (final entry in _stickers.entries)
          if (entry.key != id) entry.value,
      ],
    );
    setState(() {
      _stickers = {..._stickers, id: moved};
      _blocked =
          (moved.placement.position - target.position).distance * _unit > 6 ||
              (moved.placement.scale - target.scale).abs() > 0.02 ||
              (moved.placement.rotation - target.rotation).abs() > 0.02;
    });
  }

  void _finishGrab() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _pointers.clear();
    _grab = null;
    _blocked = false;
    final id = _selectedId;
    final placement = _stickers[id]?.placement;
    if (id == null || placement == null || _placements![id] == placement) {
      return;
    }
    _save({id: placement});
  }

  void _scrollNearEdges() {
    final grab = _grab;
    final viewport = _viewportKey.currentContext?.size;
    if (grab == null ||
        !grab.carries ||
        viewport == null ||
        !_scrollController.hasClients) {
      return;
    }
    final y = _pointers.values.single.dy;
    final step = y < _autoScrollEdge
        ? -_autoScrollStep
        : y > viewport.height - _autoScrollEdge
            ? _autoScrollStep
            : 0.0;
    final position = _scrollController.position;
    final offset = (position.pixels + step)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (offset == position.pixels) return;
    position.jumpTo(offset);
    _applyGrab();
  }

  // Widgets

  @override
  Widget build(BuildContext context) {
    if (_placements == null) {
      final error = ref.watch(savedStickerPlacementsProvider).when(
            loading: () => null,
            error: (error, _) => error,
            data: (saved) {
              _placements = {...saved};
              return null;
            },
          );
      if (error != null) {
        return Center(child: Text('No se pudo cargar el tablero: $error'));
      }
    }
    final labelStyle = Theme.of(context).textTheme.labelMedium!;
    final textScaler =
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4);
    _updateStickers(labelStyle, textScaler);

    final products = {
      for (final product in widget.products)
        if (!widget.shoppingOnly || product.needsBuying) product.id: product,
    };
    var stickers = {
      for (final MapEntry(key: id, value: sticker) in _stickers.entries)
        if (products.containsKey(id)) id: sticker,
    };
    if (stickers.isEmpty && products.isNotEmpty) {
      // It takes an instant, too short for a spinner.
      return NotebookPage(paper: widget.paper, child: const SizedBox.expand());
    }
    if (widget.shoppingOnly) {
      stickers = StickerBoardLayout.withoutEmptyBands(stickers);
    }
    final selected = widget.arranging ? stickers[_selectedId] : null;
    // The selected sticker is lifted over the others.
    final painted = [
      ...stickers.keys.where((id) => id != _selectedId),
      if (stickers.containsKey(_selectedId)) _selectedId!,
    ];

    final board = LayoutBuilder(
      builder: (context, constraints) {
        _unit = constraints.maxWidth / StickerBoardLayout.width;
        final bottom = stickers.values
            .fold(0.0, (bottom, item) => max(bottom, item.bounds.bottom));
        return RawGestureDetector(
          gestures: {
            _StickerGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                _StickerGestureRecognizer>(
              () => _StickerGestureRecognizer(_claims),
              (_) {},
            ),
          },
          child: Listener(
            key: _viewportKey,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerEnd,
            onPointerCancel: _onPointerEnd,
            child: ScrollConfiguration(
              // Computers scroll by dragging the background too.
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: PointerDeviceKind.values.toSet(),
                scrollbars: false,
              ),
              child: SingleChildScrollView(
                controller: _scrollController,
                clipBehavior: Clip.none,
                child: SizedBox(
                  width: constraints.maxWidth,
                  height: max(
                    constraints.maxHeight,
                    bottom * _unit +
                        _bottomPadding +
                        // Somewhere to drag stickers down to.
                        (widget.arranging ? constraints.maxHeight / 2 : 0),
                  ),
                  child: Stack(
                    children: [
                      for (final id in painted)
                        Positioned.fromRect(
                          key: ValueKey(id),
                          rect: _scaled(stickers[id]!.bounds),
                          child: IgnorePointer(
                            ignoring: widget.arranging,
                            child: ProductTile(
                              product: products[id]!,
                              sticker: stickers[id]!,
                              held: id == _selectedId && _grab != null,
                              carried: _grab?.carries ?? false,
                              scroll: _scrollController,
                              unit: _unit,
                              labelStyle: labelStyle,
                              textScaler: textScaler,
                              onArrange: () {
                                setState(() => _selectedId = id);
                                widget.onArrange();
                              },
                            ),
                          ),
                        ),
                      if (selected != null) ..._buildSelection(selected),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    return NotebookPage(
      paper: widget.paper,
      scroll: _scrollController,
      child: Scrollbar(
        controller: _scrollController,
        thumbVisibility: true,
        interactive: true,
        thickness: _scrollbarWidth,
        radius: const Radius.circular(_scrollbarWidth / 2),
        child: Padding(padding: _sideMargins, child: board),
      ),
    );
  }

  Rect _scaled(Rect rect) => Rect.fromLTRB(
        rect.left * _unit,
        rect.top * _unit,
        rect.right * _unit,
        rect.bottom * _unit,
      );

  List<Widget> _buildSelection(PlacedSticker selected) {
    final colors = Theme.of(context).colorScheme;
    final color = _blocked ? colors.error : colors.primary;
    final grab = _grab;
    final carried = grab?.carries ?? false;
    return [
      // In the air there is nothing around the sticker unless it is blocked.
      if (!carried || _blocked)
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _SelectionPainter(
                selected,
                unit: _unit,
                color: color,
                lifted: grab != null,
              ),
            ),
          ),
        ),
      for (final handle in StickerHandle.values)
        if (grab == null || grab.handle == handle)
          Positioned.fromRect(
            key: ValueKey(handle),
            rect: Rect.fromCircle(
              center: _handlePosition(selected, handle) * _unit,
              radius: _handleSize / 2,
            ),
            child: IgnorePointer(
              child: StickerHandleButton(
                handle: handle,
                direction: _handleDirection(handle),
                color: color,
              ),
            ),
          ),
    ];
  }
}

/// Where a sticker and the fingers on it were when a gesture started.
class _Grab {
  _Grab({required this.start, required this.handle, required this.points});

  final StickerPlacement start;

  /// The handle being dragged, or null when holding the sticker itself.
  final StickerHandle? handle;
  final List<Offset> points;

  bool get carries => handle == null && points.length == 1;
  bool get turns => !carries && handle != StickerHandle.resize;
  bool get resizes => !carries && handle != StickerHandle.rotate;

  /// Where the fingers, now at [current], want the sticker to be. The rotation
  /// is given as the equivalent angle closest to [near].
  StickerPlacement target(
    List<Offset> current, {
    required double near,
    required double snapAngle,
  }) {
    if (carries) {
      return start.copyWith(
        position: start.position + current.single - points.single,
      );
    }
    final Offset before, after;
    var position = start.position;
    if (handle != null) {
      before = points.single - start.position;
      after = current.single - start.position;
    } else {
      before = points[1] - points[0];
      after = current[1] - current[0];
      position += (current[0] + current[1] - points[0] - points[1]) / 2;
    }
    var scale = start.scale;
    if (resizes) scale *= after.distance / max(before.distance, 1);
    var rotation = start.rotation;
    if (turns) {
      rotation += after.direction - before.direction;
      const quarter = pi / 2;
      final straight = (rotation / quarter).round() * quarter;
      if ((rotation - straight).abs() < snapAngle) rotation = straight;
    }
    return StickerPlacement(
      position: position,
      scale: scale.clamp(
        StickerBoardLayout.minScale,
        StickerBoardLayout.maxScale,
      ),
      rotation: rotation - ((rotation - near) / (2 * pi)).round() * 2 * pi,
    );
  }
}

/// Takes the touches meant for a sticker before the board can scroll.
class _StickerGestureRecognizer extends EagerGestureRecognizer {
  _StickerGestureRecognizer(this._claims);

  final bool Function(Offset localPosition) _claims;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _claims(event.localPosition) && super.isPointerAllowed(event);
}

class _SelectionPainter extends CustomPainter {
  const _SelectionPainter(
    this.sticker, {
    required this.unit,
    required this.color,
    required this.lifted,
  });

  final PlacedSticker sticker;
  final double unit;
  final Color color;

  /// Follows the sticker up while it is held, see [LiftedSticker].
  final bool lifted;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 / unit
      ..strokeJoin = StrokeJoin.round;
    final placement = sticker.placement;
    final side = StickerBoardLayout.stickerSize * placement.scale;
    final scale = lifted ? 1 + LiftedSticker.growth / side : 1.0;
    final center = placement.position;
    final rise = Offset(0, lifted ? LiftedSticker.rise : 0);
    final outline = [
      for (final point in sticker.outline)
        center + (point - center) * scale - rise,
    ];
    canvas
      ..scale(unit)
      ..drawPath(Path()..addPolygon(outline, true), paint)
      ..drawRRect(
        RRect.fromRectAndRadius(sticker.label, const Radius.circular(4)),
        paint..strokeWidth = 1 / unit,
      );
  }

  @override
  bool shouldRepaint(_SelectionPainter oldDelegate) =>
      oldDelegate.sticker != sticker ||
      oldDelegate.unit != unit ||
      oldDelegate.color != color ||
      oldDelegate.lifted != lifted;
}
