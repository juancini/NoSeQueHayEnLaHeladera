import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_sign.dart';
import '../../../household/presentation/pages/household_page.dart';
import '../../../household/presentation/providers/household_providers.dart';
import '../../../lists/domain/entities/shopping_list.dart';
import '../../../lists/presentation/providers/list_providers.dart';
import '../../../lists/presentation/widgets/list_color_picker.dart';
import '../../../lists/presentation/widgets/list_dialogs.dart';
import '../../../lists/presentation/widgets/notebook_tabs.dart';
import '../../../vault/presentation/providers/vault_providers.dart';
import '../../domain/entities/product.dart';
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

  /// The list chosen since the page opened. Before that it is the last one
  /// that was open.
  String? _chosenListId;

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

  Future<void> _openHousehold() => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const HouseholdPage()),
      );

  Future<void> _addProduct(
    ShoppingList? list, {
    required bool hasHousehold,
  }) async {
    if (list == null) {
      // Every household comes with a list.
      await (hasHousehold ? _addList(canShare: true) : _openHousehold());
      return;
    }
    // Flutter asks for the sheet again on every frame while the keyboard opens.
    // Giving it the same one, nothing inside is rebuilt.
    final sheet = AddProductSheet(list: list);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => sheet,
    );
  }

  void _openList(ShoppingList list) {
    setState(() {
      _chosenListId = list.id;
      _arranging = false;
    });
    unawaited(ref.read(listRepositoryProvider).saveOpenListId(list.id));
  }

  Future<void> _addList({required bool canShare}) async {
    final lists = ref.read(listsProvider).when(
          data: (lists) => lists,
          loading: () => const <ShoppingList>[],
          error: (_, __) => const <ShoppingList>[],
        );
    final choice = await askForNewList(
      context,
      suggestedColor: ListColor.leastUsedIn(lists),
      canShare: canShare,
    );
    if (choice == null || !mounted) return;
    await _changeList(() async {
      final list = await ref.read(listRepositoryProvider).createList(
            choice.name,
            color: choice.color,
            shared: choice.shared,
            restocks: choice.restocks,
          );
      if (mounted) _openList(list);
    });
  }

  Future<void> _showListOptions(
    ShoppingList list,
    Rect tab, {
    required String? householdName,
  }) async {
    final screen = MediaQuery.sizeOf(context);
    final action = await showMenu<_ListAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        tab.left,
        tab.bottom,
        screen.width - tab.right,
        0,
      ),
      items: [
        const PopupMenuItem(
          value: _ListAction.rename,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.edit_outlined),
            title: Text('Cambiar nombre'),
          ),
        ),
        const PopupMenuItem(
          value: _ListAction.changeColor,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.palette_outlined),
            title: Text('Cambiar color'),
          ),
        ),
        if (list.isPrivate && householdName != null)
          const PopupMenuItem(
            value: _ListAction.share,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.group_outlined),
              title: Text('Compartir con mi hogar'),
            ),
          ),
        const PopupMenuItem(
          value: _ListAction.delete,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.delete_outline),
            title: Text('Eliminar lista'),
          ),
        ),
      ],
    );
    if (action == null || !mounted) return;
    final repository = ref.read(listRepositoryProvider);
    switch (action) {
      case _ListAction.rename:
        final name = await askForListName(context, list.name);
        if (name == null) return;
        await _changeList(() => repository.renameList(list.id, name));
      case _ListAction.changeColor:
        final color = await askForListColor(context, list.color);
        if (color == null || color == list.color) return;
        await _changeList(() => repository.changeColor(list.id, color));
      case _ListAction.share:
        final confirmed = await confirmListChange(
          context,
          title: '¿Compartir ${list.name}?',
          explanation: 'Todas las personas de $householdName van a ver esta '
              'lista y lo que tiene. Después no se puede volver a hacer '
              'privada.',
          action: 'Compartir',
        );
        if (!confirmed) return;
        await _changeList(() async {
          final shared = await repository.shareList(list.id);
          if (mounted) _openList(shared);
        });
      case _ListAction.delete:
        final confirmed = await confirmListChange(
          context,
          title: '¿Eliminar ${list.name}?',
          explanation: list.isPrivate
              ? ref.read(vaultSyncProvider)?.isOn ?? false
                  ? 'Se borra con todo lo que tiene, también de tu cuenta y de '
                      'tus otros teléfonos.'
                  : 'Se borra con todo lo que tiene. No hay otra copia.'
              : 'Se borra con todo lo que tiene, para todas las personas del '
                  'hogar.',
          action: 'Eliminar',
        );
        if (!confirmed) return;
        await _changeList(() => repository.deleteList(list.id));
    }
  }

  Future<void> _changeList(Future<void> Function() change) async {
    try {
      await change();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo cambiar la lista: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final household = ref.watch(currentHouseholdProvider).when(
          data: (household) => household,
          loading: () => null,
          error: (_, __) => null,
        );
    final lists = ref.watch(listsProvider);
    final lastOpenId = ref.watch(lastOpenListIdProvider);
    final open = lists.when(
      data: (lists) => _openAmong(
        lists,
        lastOpenId.when(
          data: (id) => id,
          loading: () => null,
          error: (_, __) => null,
        ),
      ),
      loading: () => null,
      error: (_, __) => null,
    );
    final products =
        open == null ? null : ref.watch(productsProvider(open.id));
    final hasProducts = products?.when(
          data: (products) => products.isNotEmpty,
          loading: () => false,
          error: (_, __) => false,
        ) ??
        false;
    return PopScope(
      canPop: !_arranging,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopArranging();
      },
      // There is no app bar to choose it. The background is always light.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Scaffold(
          // Nothing is typed on this page. Without this, it would be laid out and
          // drawn again on every frame while a keyboard opens over it.
          resizeToAvoidBottomInset: false,
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                  child: CafeSign(
                    title: _title,
                    tag: open != null && open.isPrivate
                        ? 'Solo la ves vos'
                        : household?.name,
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
                  child: lists.when(
                    loading: () => const SizedBox.shrink(),
                    error: (error, _) => Center(
                      child: Text('No se pudieron cargar las listas: $error'),
                    ),
                    data: (lists) => NotebookTabs(
                      lists: lists,
                      openId: open?.id,
                      onOpen: _openList,
                      onOptions: (list, tab) => _showListOptions(
                        list,
                        tab,
                        householdName: household?.name,
                      ),
                      onAdd: () => _addList(canShare: household != null),
                      page: open == null || products == null
                          ? NotebookPage(
                              paper: ListColor.pink.paper,
                              child: _EmptyState(
                                icon: Icons.menu_book,
                                title: 'Todavía no hay listas',
                                text: household == null
                                    ? 'Creá o unite a un hogar para compartir '
                                        'una, o tocá + para hacer una solo '
                                        'para vos.'
                                    : 'Tocá + para hacer una.',
                              ),
                            )
                          : _buildPage(open, products),
                    ),
                  ),
                ),
                CafeCounter(
                  child: SizedBox(
                    height: _counterHeight,
                    child: _arranging
                        ? _buildArrangingCounter(context)
                        : _buildCounter(
                            open,
                            hasProducts: hasProducts,
                            hasHousehold: household != null,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  ShoppingList? _openAmong(List<ShoppingList> lists, String? lastOpenId) {
    for (final id in [_chosenListId, lastOpenId]) {
      for (final list in lists) {
        if (list.id == id) return list;
      }
    }
    return lists.isEmpty ? null : lists.first;
  }

  Widget _buildPage(ShoppingList list, AsyncValue<List<Product>> products) {
    final paper = list.color.paper;
    return products.when(
      loading: () =>
          NotebookPage(paper: paper, child: const SizedBox.expand()),
      error: (error, _) => NotebookPage(
        paper: paper,
        child: Center(child: Text('No se pudo cargar la lista: $error')),
      ),
      data: (products) {
        final isEmpty = _shoppingOnly
            ? !products.any((product) => product.needsBuying)
            : products.isEmpty;
        if (isEmpty) {
          return NotebookPage(
            paper: paper,
            child: _shoppingOnly
                ? const _EmptyState(
                    icon: Icons.check_circle_outline,
                    title: 'No falta nada por comprar',
                  )
                : _EmptyState(
                    icon: list.restocks
                        ? Icons.kitchen_outlined
                        : Icons.card_giftcard,
                    title: 'Todavía no agregaste productos',
                    text: list.restocks
                        ? 'Agregá lo que usás en casa y te ayudamos a '
                            'recordarlo.'
                        : null,
                  ),
          );
        }
        return StickerBoard(
          // Each list has its own scroll and selection.
          key: ValueKey(list.id),
          products: products,
          paper: paper,
          shoppingOnly: _shoppingOnly,
          arranging: _arranging,
          onArrange: _startArranging,
        );
      },
    );
  }

  Widget _buildCounter(
    ShoppingList? open, {
    required bool hasProducts,
    required bool hasHousehold,
  }) =>
      Row(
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
              onPressed: () => _addProduct(open, hasHousehold: hasHousehold),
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

enum _ListAction { rename, changeColor, share, delete }

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.title, this.text});

  final IconData icon;
  final String title;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final text = this.text;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (text != null) ...[
              const SizedBox(height: 8),
              Text(text, textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    );
  }
}
