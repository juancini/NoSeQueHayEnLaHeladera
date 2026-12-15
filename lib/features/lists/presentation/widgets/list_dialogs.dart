import 'package:flutter/material.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../domain/entities/shopping_list.dart';
import 'list_color_picker.dart';

/// What the person chose for a new list.
typedef NewList = ({
  String name,
  ListColor color,
  bool shared,
  bool restocks,
});

Future<NewList?> askForNewList(
  BuildContext context, {
  required ListColor suggestedColor,
  required bool canShare,
}) =>
    showDialog<NewList>(
      context: context,
      builder: (_) => _NewListDialog(
        suggestedColor: suggestedColor,
        canShare: canShare,
      ),
    );

Future<ListColor?> askForListColor(BuildContext context, ListColor current) =>
    showDialog<ListColor>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cambiar color'),
        content: SizedBox(
          width: 280,
          child: ListColorPicker(
            selected: current,
            onSelected: (color) => Navigator.of(context).pop(color),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );

Future<String?> askForListName(BuildContext context, String current) =>
    showDialog<String>(
      context: context,
      builder: (_) => _ListNameDialog(current: current),
    );

/// Asks before something that can't be undone.
Future<bool> confirmListChange(
  BuildContext context, {
  required String title,
  required String explanation,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(explanation),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class _NewListDialog extends StatefulWidget {
  const _NewListDialog({
    required this.suggestedColor,
    required this.canShare,
  });

  final ListColor suggestedColor;
  final bool canShare;

  @override
  State<_NewListDialog> createState() => _NewListDialogState();
}

class _NewListDialogState extends State<_NewListDialog> {
  final _nameController = TextEditingController();
  late ListColor _color = widget.suggestedColor;

  // Private first: sharing it later is possible, and the opposite isn't.
  bool _shared = false;
  bool _restocks = true;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _create() {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(
      (name: name, color: _color, shared: _shared, restocks: _restocks),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Nueva lista'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 6),
              TextField(
                controller: _nameController,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Nombre',
                  hintText: 'Regalos, farmacia…',
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 8),
              ListColorPicker(
                selected: _color,
                onSelected: (color) => setState(() => _color = color),
              ),
              const SizedBox(height: 8),
              const Text('¿Quién la ve?'),
              const SizedBox(height: 6),
              _Choice(
                icon: Icons.lock,
                title: 'Solo yo',
                description: 'No sale de este teléfono',
                selected: !_shared,
                onTap: () => setState(() => _shared = false),
              ),
              _Choice(
                icon: Icons.group,
                title: 'Mi hogar',
                description: widget.canShare
                    ? 'Se sincroniza con todos'
                    : 'Primero creá o unite a un hogar',
                selected: _shared,
                onTap: widget.canShare
                    ? () => setState(() => _shared = true)
                    : null,
              ),
              const SizedBox(height: 8),
              const Text('¿Qué pasa después de comprar?'),
              const SizedBox(height: 6),
              _Choice(
                icon: Icons.autorenew,
                title: 'Se vuelve a acabar',
                description: 'Como la leche',
                selected: _restocks,
                onTap: () => setState(() => _restocks = true),
              ),
              _Choice(
                icon: Icons.done_all,
                title: 'Se compra una vez',
                description: 'Como un regalo',
                selected: !_restocks,
                onTap: () => setState(() => _restocks = false),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: _nameController.text.trim().isEmpty ? null : _create,
            child: const Text('Crear'),
          ),
        ],
      );
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Semantics(
          inMutuallyExclusiveGroup: true,
          checked: selected,
          child: Material(
            color: selected
                ? theme.colorScheme.secondaryContainer
                : CafeColors.cream,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: selected ? CafeColors.coffee : CafeColors.creamEdge,
                width: selected ? 2.5 : 2,
              ),
            ),
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Icon(icon),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleSmall),
                          Text(description, style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ListNameDialog extends StatefulWidget {
  const _ListNameDialog({required this.current});

  final String current;

  @override
  State<_ListNameDialog> createState() => _ListNameDialogState();
}

class _ListNameDialogState extends State<_ListNameDialog> {
  late final _controller = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Cambiar nombre'),
        content: TextField(
          controller: _controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nombre de la lista'),
          onSubmitted: (_) => _save(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(onPressed: _save, child: const Text('Guardar')),
        ],
      );
}
