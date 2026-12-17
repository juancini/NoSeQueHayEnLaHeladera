import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../data/drawing_image_storage.dart';
import '../../data/sticker_svg.dart';
import '../../domain/entities/sticker_drawing.dart';
import '../widgets/sticker_effect_picker.dart';
import '../widgets/sticker_effects_overlay.dart';
import '../widgets/sticker_painter.dart';

enum _Tool { fill, line, eraser }

/// Opens the page to draw a sticker. Returns its SVG, or null if it was left as it
/// was.
Future<Uint8List?> showStickerEditor(
  BuildContext context, {
  required String title,
  required StickerDrawing drawing,
}) =>
    Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        builder: (_) =>
            DrawProductImagePage(title: title, initialDrawing: drawing),
      ),
    );

/// The shapes of the sticker saved as [imageSrc], or a blank drawing when there is
/// none that can be edited, as with old PNG drawings.
Future<StickerDrawing> loadEditableDrawing(
  DrawingImageStorage storage,
  String? imageSrc,
) async {
  final bytes = await storage.read(imageSrc);
  if (bytes == null || !DrawingStore.isSvg(bytes)) return StickerDrawing.empty;
  try {
    return StickerSvg.decode(bytes);
  } on FormatException {
    return StickerDrawing.empty;
  }
}

/// Lets the user draw a sticker and pops with its SVG, or null if skipped.
class DrawProductImagePage extends StatefulWidget {
  const DrawProductImagePage({
    this.title = 'Dibujar producto',
    this.initialDrawing,
    super.key,
  });

  final String title;

  /// Sticker to keep working on. When null the canvas starts blank.
  final StickerDrawing? initialDrawing;

  @override
  State<DrawProductImagePage> createState() => _DrawProductImagePageState();
}

class _DrawProductImagePageState extends State<DrawProductImagePage> {
  static const _maxCanvasSize = 420.0;

  /// The page scrolls rather than making the canvas smaller than this.
  static const _minCanvasSize = 270.0;

  /// Height of everything that scrolls with the canvas.
  static const _aroundCanvas = 192.0;
  static const _strokeWidth = 6.0;
  static const _eraserTolerance = 8.0;
  static const _colors = [
    Color(0xFF202124),
    Color(0xFFE53935),
    Color(0xFFFB8C00),
    Color(0xFFFDD835),
    Color(0xFF43A047),
    Color(0xFF00ACC1),
    Color(0xFF1E88E5),
    Color(0xFF3949AB),
    Color(0xFF8E24AA),
    Color(0xFFD81B60),
    Color(0xFF795548),
    Color(0xFFFFFFFF),
  ];

  /// Every state of the drawing, so undo also covers erasing and clearing.
  late final List<StickerDrawing> _history = [
    widget.initialDrawing ?? StickerDrawing.empty,
  ];
  int _historyIndex = 0;

  /// Chosen apart from the drawing, so undoing a stroke doesn't change them.
  late StickerEffects _effects = _history.first.effects;

  Color _color = _colors.first;
  _Tool _tool = _Tool.fill;
  _Tool _lastPen = _Tool.fill;
  int? _activePointer;
  List<Offset> _points = const [];

  StickerDrawing get _drawing => _history[_historyIndex];
  bool get _canUndo => _historyIndex > 0;
  bool get _canRedo => _historyIndex < _history.length - 1;
  bool get _isEditing => widget.initialDrawing != null;

  StickerShape? get _activeShape => _points.isEmpty
      ? null
      : StickerShape.fromPoints(
          _points,
          color: _color,
          strokeWidth: _strokeWidth,
          filled: _tool == _Tool.fill,
        );

  void _commit(StickerDrawing drawing) {
    if (identical(drawing, _drawing)) return;
    _history
      ..removeRange(_historyIndex + 1, _history.length)
      ..add(drawing);
    _historyIndex++;
  }

  /// Ends the stroke in progress, so that switching tools or undoing with
  /// another finger can't change it halfway.
  void _finishStroke() {
    final shape = _activeShape;
    if (shape != null) _commit(_drawing.add(shape));
    _points = const [];
    _activePointer = null;
  }

  void _selectTool(_Tool tool) => setState(() {
        _finishStroke();
        _tool = tool;
        if (tool != _Tool.eraser) _lastPen = tool;
      });

  void _selectColor(Color color) => setState(() {
        _finishStroke();
        _color = color;
        _tool = _lastPen;
      });

  void _moveInHistory(int steps) => setState(() {
        _finishStroke();
        _historyIndex = (_historyIndex + steps).clamp(0, _history.length - 1);
      });

  void _clear() => setState(() {
        _finishStroke();
        _commit(StickerDrawing.empty);
      });

  void _onPointerDown(PointerDownEvent event, StickerFrame frame) {
    if (_activePointer != null) return;
    final point = frame.toSticker(event.localPosition);
    setState(() {
      if (_tool == _Tool.eraser) {
        _commit(_drawing.eraseAt(point, tolerance: _eraserTolerance));
      } else {
        _activePointer = event.pointer;
        _points = [point];
      }
    });
  }

  void _onPointerMove(PointerMoveEvent event, StickerFrame frame) {
    if (event.pointer != _activePointer) return;
    setState(() => _points.add(frame.toSticker(event.localPosition)));
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer == _activePointer) setState(_finishStroke);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    setState(() {
      _points = const [];
      _activePointer = null;
    });
  }

  void _save() {
    _finishStroke();
    Navigator.of(context).pop<Uint8List?>(
      _drawing.isEmpty
          ? null
          : StickerSvg.encode(_drawing.withEffects(_effects)),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop<Uint8List?>(null),
              child: Text(_isEditing ? 'Cancelar' : 'Omitir'),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildTools(),
                        _buildActions(),
                        const SizedBox(height: 4),
                        _buildPalette(),
                        const SizedBox(height: 8),
                        Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: (constraints.maxHeight - _aroundCanvas)
                                  .clamp(_minCanvasSize, _maxCanvasSize),
                            ),
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: _buildCanvas(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              _buildFooter(),
            ],
          ),
        ),
      );

  Widget _buildFooter() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StickerEffectPicker(
              effects: _effects,
              onGlitterChanged: (glitter) => setState(
                () => _effects =
                    StickerEffects(glitter: glitter, shine: _effects.shine),
              ),
              onShineChanged: (shine) => setState(
                () => _effects =
                    StickerEffects(glitter: _effects.glitter, shine: shine),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              // A sticker can be replaced but not removed.
              onPressed: _isEditing && _drawing.isEmpty && _points.isEmpty
                  ? null
                  : _save,
              icon: const Icon(Icons.check),
              label: const Text('Usar dibujo'),
            ),
          ],
        ),
      );

  Widget _buildTools() => Wrap(
        alignment: WrapAlignment.center,
        spacing: 4,
        children: [
          for (final (tool, icon, label) in const [
            (_Tool.fill, Icons.format_color_fill, 'Relleno'),
            (_Tool.line, Icons.edit, 'Línea'),
            (_Tool.eraser, Icons.auto_fix_normal, 'Borrador'),
          ])
            ChoiceChip(
              avatar: Icon(icon),
              label: Text(label),
              padding: const EdgeInsets.all(4),
              labelPadding: const EdgeInsets.symmetric(horizontal: 4),
              showCheckmark: false,
              selected: _tool == tool,
              onSelected: (_) => _selectTool(tool),
            ),
        ],
      );

  Widget _buildActions() => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Deshacer',
            onPressed: _canUndo ? () => _moveInHistory(-1) : null,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: 'Rehacer',
            onPressed: _canRedo ? () => _moveInHistory(1) : null,
            icon: const Icon(Icons.redo),
          ),
          IconButton(
            tooltip: 'Limpiar',
            onPressed: _drawing.isEmpty ? null : _clear,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      );

  Widget _buildPalette() => Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final color in _colors)
            Semantics(
              label: 'Color ${color.toARGB32().toRadixString(16)}',
              button: true,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _selectColor(color),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: color == _color && _tool != _Tool.eraser
                          ? Theme.of(context).colorScheme.primary
                          : Colors.black26,
                      width: color == _color && _tool != _Tool.eraser ? 3 : 1,
                    ),
                  ),
                ),
              ),
            ),
        ],
      );

  /// Inside the canvas, so that it doesn't take space from it.
  Widget _buildHint() => Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Text(
            switch (_tool) {
              _Tool.fill => 'Al soltar, la forma se cierra y se rellena.',
              _Tool.line => 'Dibujá líneas y detalles sin relleno.',
              _Tool.eraser => 'Tocá una forma para borrarla entera.',
            },
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );

  Widget _buildCanvas() => LayoutBuilder(
        builder: (context, constraints) {
          final frame = StickerFrame(constraints.biggest);
          final activeShape = _activeShape;
          return RawGestureDetector(
            // Claims every touch so the page doesn't scroll while drawing.
            gestures: {
              EagerGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                EagerGestureRecognizer.new,
                (_) {},
              ),
            },
            child: Listener(
              key: const ValueKey('sticker-canvas'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) => _onPointerDown(event, frame),
              onPointerMove: (event) => _onPointerMove(event, frame),
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerCancel,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ColoredBox(
                  color: const Color(0xFFE7E7E7),
                  child: CustomPaint(
                    painter: StickerPainter(
                      activeShape == null
                          ? _drawing
                          : _drawing.add(activeShape),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        StickerEffectsOverlay(
                          drawing: _drawing,
                          effects: _effects,
                        ),
                        if (_drawing.isEmpty && _points.isEmpty ||
                            _tool == _Tool.eraser)
                          _buildHint(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
