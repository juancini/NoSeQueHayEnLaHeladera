import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../data/drawing_image_storage.dart';
import '../../data/sticker_svg.dart';
import '../../domain/entities/product.dart';
import '../../domain/entities/sticker_drawing.dart';
import '../../domain/repositories/grocery_repository.dart';
import '../../domain/sticker_board_layout.dart';
import '../pages/draw_product_image_page.dart';
import '../providers/grocery_providers.dart';
import 'lifted_sticker.dart';
import 'sticker_shine.dart';
import 'sticker_view.dart';

/// A product's sticker with its name below, filling the sticker's bounds.
class ProductTile extends ConsumerWidget {
  const ProductTile({
    required this.product,
    required this.sticker,
    required this.unit,
    required this.labelStyle,
    required this.textScaler,
    required this.onArrange,
    this.held = false,
    this.carried = false,
    this.scroll,
    super.key,
  });

  final Product product;
  final PlacedSticker sticker;

  /// Whether the user is holding it to arrange it.
  final bool held;

  /// Whether it is being moved, rather than turned or resized.
  final bool carried;

  /// The scroll of the board, which makes the glitter twinkle.
  final ScrollController? scroll;

  /// Logical pixels per board unit.
  final double unit;
  final TextStyle labelStyle;
  final TextScaler textScaler;
  final VoidCallback onArrange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.read(groceryRepositoryProvider);
    final imageStorage = ref.read(drawingImageStorageProvider);
    final imageSrc = product.imageSrc;
    final effects = imageSrc == null
        ? StickerEffects.none
        : ref.watch(stickerArtworkProvider(imageSrc)).when(
              data: (artwork) => artwork?.effects ?? StickerEffects.none,
              loading: () => StickerEffects.none,
              error: (_, __) => StickerEffects.none,
            );
    final surface = imageSrc == null || effects.isEmpty
        ? null
        : ref.watch(stickerSurfaceProvider(imageSrc)).when(
              data: (surface) => surface,
              loading: () => null,
              error: (_, __) => null,
            );
    final shineProgram = surface == null
        ? null
        : ref.watch(stickerShineProgramProvider).when(
              data: (program) => program,
              loading: () => null,
              error: (_, __) => null,
            );
    final origin = sticker.bounds.topLeft;
    final placement = sticker.placement;
    final side = StickerBoardLayout.stickerSize * placement.scale * unit;
    // The drawing may be off the center of its box, but turns around its own.
    final center = sticker.body.center;
    final alignment = Alignment(center.dx * 2, center.dy * 2);
    final boxCenter = (placement.position - origin) * unit - center * side;
    final label = sticker.label.shift(-origin);
    return _StickerHitArea(
      contains: (position) => sticker.contains(position / unit + origin),
      child: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _toggleStatus(context, repository),
          onLongPressStart: (details) => _showActions(
            context,
            repository,
            imageStorage,
            details.globalPosition,
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fromRect(
                rect: Rect.fromCircle(center: boxCenter, radius: side / 2),
                child: LiftedSticker(
                  held: held,
                  shakes: carried,
                  position: placement.position,
                  unit: unit,
                  rotation: placement.rotation,
                  alignment: alignment,
                  buildShine: surface == null || shineProgram == null
                      ? null
                      : (angle, lift) => StickerShine(
                            program: shineProgram,
                            surface: surface,
                            // Silver keeps the ones to buy in grayscale.
                            effects: product.needsBuying &&
                                    effects.glitter != null
                                ? StickerEffects(
                                    glitter: GlitterColor.silver,
                                    shine: effects.shine,
                                  )
                                : effects,
                            angle: angle,
                            position: placement.position,
                            unit: unit,
                            glare: lift,
                            seed: product.id.hashCode,
                            scroll: MediaQuery.disableAnimationsOf(context)
                                ? null
                                : scroll,
                          ),
                  child: StickerView(
                    imageSrc: product.imageSrc,
                    grayscale: product.needsBuying,
                    placeholder: _placeholder(Theme.of(context), side),
                  ),
                ),
              ),
              Positioned(
                left: label.left * unit,
                top: label.top * unit,
                width: label.width * unit,
                height: label.height * unit,
                child: Text(
                  product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  textScaler: textScaler,
                  style: labelStyle.apply(fontSizeFactor: unit),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleStatus(
    BuildContext context,
    GroceryRepository repository,
  ) async {
    try {
      if (product.needsBuying) {
        await repository.markBought(product.id);
      } else {
        await repository.markEmpty(product.id);
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo actualizar: $error')),
        );
      }
    }
  }

  Future<void> _showActions(
    BuildContext context,
    GroceryRepository repository,
    DrawingImageStorage imageStorage,
    Offset position,
  ) async {
    final screenSize = MediaQuery.sizeOf(context);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        screenSize.width - position.dx,
        screenSize.height - position.dy,
      ),
      items: [
        const PopupMenuItem(
          value: 'rename',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.edit_outlined),
            title: Text('Cambiar nombre'),
          ),
        ),
        if (product.restocks)
          const PopupMenuItem(
            value: 'editDays',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.edit_calendar_outlined),
              title: Text('Cambiar duración'),
            ),
          ),
        const PopupMenuItem(
          value: 'editSticker',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.draw_outlined),
            title: Text('Cambiar dibujo'),
          ),
        ),
        const PopupMenuItem(
          value: 'arrange',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.open_with),
            title: Text('Mover o girar'),
          ),
        ),
        const PopupMenuItem(
          value: 'delete',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.delete_outline),
            title: Text('Eliminar'),
          ),
        ),
      ],
    );

    if (action == null || !context.mounted) return;

    try {
      switch (action) {
        case 'rename':
          await showDialog<void>(
            context: context,
            builder: (_) => _RenameProductDialog(
              product: product,
              onSave: (name) =>
                  repository.updateProduct(product.id, name: name),
            ),
          );
          break;
        case 'editDays':
          await showDialog<void>(
            context: context,
            builder: (_) => _EditDaysDialog(
              product: product,
              onSave: (days) =>
                  repository.updateProduct(product.id, lastsDays: days),
            ),
          );
          break;
        case 'editSticker':
          final drawing = await _editableDrawing(imageStorage);
          if (!context.mounted) return;
          final sticker = await Navigator.of(context).push<Uint8List>(
            MaterialPageRoute(
              builder: (_) => DrawProductImagePage(initialDrawing: drawing),
            ),
          );
          if (sticker != null) {
            await repository.updateSticker(product.id, sticker);
          }
          break;
        case 'arrange':
          onArrange();
          break;
        case 'delete':
          await repository.deleteProduct(product.id);
          break;
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo actualizar: $error')),
        );
      }
    }
  }

  /// The current sticker's shapes, or a blank drawing when there is none that
  /// can be edited, as with old PNG drawings.
  Future<StickerDrawing> _editableDrawing(DrawingImageStorage storage) async {
    final bytes = await storage.read(product.imageSrc);
    if (bytes == null || !DrawingStore.isSvg(bytes)) {
      return StickerDrawing.empty;
    }
    try {
      return StickerSvg.decode(bytes);
    } on FormatException {
      return StickerDrawing.empty;
    }
  }

  Widget _placeholder(ThemeData theme, double side) => Icon(
        product.needsBuying
            ? Icons.shopping_basket_outlined
            : product.restocks
                ? Icons.kitchen
                : Icons.card_giftcard,
        color: product.needsBuying
            ? theme.colorScheme.onSurfaceVariant
            : theme.colorScheme.primary,
        size: side * 0.5,
      );
}

/// Limits touches to the sticker's shape, since the rectangles around two
/// neighbors can overlap even though the stickers don't.
class _StickerHitArea extends SingleChildRenderObjectWidget {
  const _StickerHitArea({required this.contains, required super.child});

  final bool Function(Offset position) contains;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStickerHitArea(contains);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderStickerHitArea renderObject,
  ) =>
      renderObject.contains = contains;
}

class _RenderStickerHitArea extends RenderProxyBox {
  _RenderStickerHitArea(this.contains);

  bool Function(Offset position) contains;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      contains(position) && super.hitTest(result, position: position);
}

class _RenameProductDialog extends StatefulWidget {
  const _RenameProductDialog({
    required this.product,
    required this.onSave,
  });

  final Product product;
  final Future<void> Function(String name) onSave;

  @override
  State<_RenameProductDialog> createState() => _RenameProductDialogState();
}

class _RenameProductDialogState extends State<_RenameProductDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.product.name);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(_nameController.text.trim());
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo cambiar el nombre: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Cambiar nombre'),
        content: Form(
          key: _formKey,
          child: TextFormField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nombre'),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Escribí un nombre'
                : null,
            onFieldSubmitted: (_) => _save(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Guardando…' : 'Guardar'),
          ),
        ],
      );
}

class _EditDaysDialog extends StatefulWidget {
  const _EditDaysDialog({
    required this.product,
    required this.onSave,
  });

  final Product product;
  final Future<void> Function(int days) onSave;

  @override
  State<_EditDaysDialog> createState() => _EditDaysDialogState();
}

class _EditDaysDialogState extends State<_EditDaysDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _daysController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _daysController =
        TextEditingController(text: widget.product.lastsDays.toString());
  }

  @override
  void dispose() {
    _daysController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final days = int.parse(_daysController.text.trim());
    setState(() => _saving = true);

    try {
      await widget.onSave(days);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('No se pudo cambiar la duración: $error')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Cambiar duración'),
        content: Form(
          key: _formKey,
          child: TextFormField(
            controller: _daysController,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Días'),
            validator: (value) {
              final days = int.tryParse(value?.trim() ?? '');
              return days == null || days < 1 ? 'Ingresá al menos 1 día' : null;
            },
            onFieldSubmitted: (_) => _save(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Guardando…' : 'Guardar'),
          ),
        ],
      );
}
