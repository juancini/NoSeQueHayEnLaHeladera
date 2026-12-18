import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../groceries/presentation/pages/draw_product_image_page.dart';
import '../../groceries/presentation/providers/grocery_providers.dart';
import '../domain/entities/member.dart';
import 'providers/household_providers.dart';

/// Opens the drawing of the person of this phone, to change it.
Future<void> drawMe(BuildContext context, WidgetRef ref, Member me) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final drawing = await loadEditableDrawing(
      ref.read(drawingImageStorageProvider),
      me.imageSrc,
    );
    if (!context.mounted) return;
    final svg =
        await showStickerEditor(context, title: 'Tu dibujo', drawing: drawing);
    if (svg == null) return;
    await ref.read(householdRepositoryProvider).updateMyDrawing(svg);
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text('No se pudo guardar el cambio: $error')),
    );
  }
}
