import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_sign.dart';
import '../../../household/presentation/pages/household_page.dart';
import '../../../household/presentation/providers/household_providers.dart';
import '../providers/grocery_providers.dart';
import '../widgets/add_product_sheet.dart';
import '../widgets/cafe_counter.dart';
import '../widgets/notebook_page.dart';
import '../widgets/sticker_board.dart';

class GroceryPage extends ConsumerStatefulWidget {
  const GroceryPage({super.key});

  @override
  ConsumerState<GroceryPage> createState() => _GroceryPageState();
}

class _GroceryPageState extends ConsumerState<GroceryPage> {
  static const _title = 'No se que hay en la heladerApp';
  static const _counterHeight = 60.0;

  bool _shoppingOnly = false;
  bool _arranging = false;

  /// Shows every sticker, since hidden ones would still be in the way.
  void _startArranging() => setState(() {
        _arranging = true;
        _shoppingOnly = false;
      });

  void _stopArranging() => setState(() => _arranging = false);

  void _filter({required bool shoppingOnly}) => setState(() {
        _shoppingOnly = shoppingOnly;
        _arranging = false;
      });

  void _openHousehold() => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const HouseholdPage()),
      );

  Future<void> _addProduct() async {
    try {
      final household = await ref.read(currentHouseholdProvider.future);
      if (!mounted) return;
      if (household == null) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const HouseholdPage()),
        );
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => const AddProductSheet(),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo comprobar el hogar: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider);
    final household = ref.watch(currentHouseholdProvider);
    final hasProducts = products.when(
      data: (products) => products.isNotEmpty,
      loading: () => false,
      error: (_, __) => false,
    );
    return PopScope(
      canPop: !_arranging,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopArranging();
      },
      // There is no app bar to choose it. The background is always light.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                  child: household.when(
                    data: (value) => Column(
                      children: [
                        CafeSign(title: _title, tag: value?.name),
                        if (value == null) const _HouseholdHint(),
                      ],
                    ),
                    loading: () => const CafeSign(title: _title),
                    error: (_, __) => const CafeSign(title: _title),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: Row(
                    children: [
                      for (final (shoppingOnly, icon, label) in const [
                        (false, Icons.kitchen, 'Todo'),
                        (true, Icons.shopping_basket, 'Para comprar'),
                      ]) ...[
                        if (shoppingOnly) const SizedBox(width: 8),
                        Expanded(
                          child: CafeButton(
                            icon: icon,
                            label: label,
                            selected: _shoppingOnly == shoppingOnly,
                            color: _shoppingOnly == shoppingOnly
                                ? CafeButtonColor.caramel
                                : CafeButtonColor.cream,
                            onPressed: () =>
                                _filter(shoppingOnly: shoppingOnly),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: products.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (error, _) => Center(
                      child: Text('No se pudo cargar la lista: $error'),
                    ),
                    data: (allProducts) {
                      final isEmpty = _shoppingOnly
                          ? !allProducts.any((product) => product.needsBuying)
                          : allProducts.isEmpty;
                      if (isEmpty) {
                        return NotebookPage(
                          child: _EmptyState(shoppingOnly: _shoppingOnly),
                        );
                      }
                      return StickerBoard(
                        products: allProducts,
                        shoppingOnly: _shoppingOnly,
                        arranging: _arranging,
                        onArrange: _startArranging,
                      );
                    },
                  ),
                ),
                CafeCounter(
                  child: SizedBox(
                    height: _counterHeight,
                    child: _arranging
                        ? _buildArrangingCounter(context)
                        : _buildCounter(hasProducts: hasProducts),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCounter({required bool hasProducts}) => Row(
        children: [
          Expanded(
            flex: 3,
            child: CafeButton(
              icon: Icons.open_with,
              label: 'Acomodar',
              height: _counterHeight,
              fontSize: 12,
              stacked: true,
              onPressed: hasProducts ? _startArranging : null,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 5,
            child: CafeButton(
              icon: Icons.add_circle,
              label: 'Agregar',
              height: _counterHeight,
              fontSize: 18,
              color: CafeButtonColor.leaf,
              onPressed: _addProduct,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: CafeButton(
              icon: Icons.home_rounded,
              label: 'Hogar',
              height: _counterHeight,
              fontSize: 12,
              stacked: true,
              onPressed: _openHousehold,
            ),
          ),
        ],
      );

  Widget _buildArrangingCounter(BuildContext context) => Row(
        children: [
          Expanded(
            flex: 3,
            child: Text(
              'Arrastrá para mover. Con las flechas, girá o cambiá el tamaño.',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: CafeButton(
              icon: Icons.check_circle,
              label: 'Listo',
              height: _counterHeight,
              fontSize: 18,
              color: CafeButtonColor.leaf,
              onPressed: _stopArranging,
            ),
          ),
        ],
      );
}

class _HouseholdHint extends StatelessWidget {
  const _HouseholdHint();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Text(
          'Creá o unite a un hogar para agregar productos.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.shoppingOnly});

  final bool shoppingOnly;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                shoppingOnly
                    ? Icons.check_circle_outline
                    : Icons.kitchen_outlined,
                size: 56,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                shoppingOnly
                    ? 'No falta nada por comprar'
                    : 'Todavía no agregaste productos',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              const Text(
                'Agregá lo que usás en casa y te ayudamos a recordarlo.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
}
