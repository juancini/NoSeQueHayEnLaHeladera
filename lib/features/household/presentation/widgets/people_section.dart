import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_panel.dart';
import '../../../groceries/presentation/pages/draw_product_image_page.dart';
import '../../../groceries/presentation/providers/grocery_providers.dart';
import '../../../sync/data/server_sync.dart';
import '../../../sync/presentation/providers/sync_providers.dart';
import '../../../sync/presentation/server_messages.dart';
import '../../domain/entities/member.dart';
import '../providers/household_providers.dart';
import 'member_avatar.dart';

/// Who is in the household, each with their own drawing.
class PeopleSection extends ConsumerWidget {
  const PeopleSection({required this.onInvite, super.key});

  final VoidCallback onInvite;

  Future<void> _drawMe(BuildContext context, WidgetRef ref, Member me) async {
    await _change(ScaffoldMessenger.of(context), () async {
      final drawing = await loadEditableDrawing(
        ref.read(drawingImageStorageProvider),
        me.imageSrc,
      );
      if (!context.mounted) return;
      final svg = await showStickerEditor(
        context,
        title: 'Tu dibujo',
        drawing: drawing,
      );
      if (svg == null) return;
      await ref.read(householdRepositoryProvider).updateMyDrawing(svg);
    });
  }

  /// Only who has the household in their name can disconnect a phone. The others
  /// can only tidy the list.
  Future<void> _offerToRemove(
    BuildContext context,
    WidgetRef ref,
    Member member,
  ) async {
    final account = ref.read(accountSyncProvider);
    final households = ref.read(householdRepositoryProvider);
    final household = account == null ? null : await households.current();
    if (!context.mounted) return;
    final isOwner = household != null &&
        account != null &&
        (account.state.owns(household.id) ?? false);
    final phase = ref.read(serverSyncProvider)?.state.phase;
    final isConnected = phase != null && phase != ServerPhase.disconnected;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isOwner ? '¿Quitar a ${member.name}?' : member.name),
        scrollable: true,
        content: Text(
          isOwner
              ? 'Su teléfono deja de sincronizarse con el hogar, por internet y '
                  'por wifi. Se queda con las listas que ya tiene. Si es un '
                  'teléfono tuyo, también se cierra tu cuenta ahí.\n\n'
                  'Las invitaciones sin usar dejan de servir, y quien solo '
                  'sincroniza por wifi va a necesitar una nueva.'
              : '¿Ya no está en el hogar? Podés quitar a esta persona de la '
                  'lista, para todos.\n\nNo desconecta su teléfono: si sigue en '
                  'el hogar, vuelve a aparecer.'
                  '${isConnected ? ' Para desconectarlo, tiene que entrar a su '
                      'cuenta quien tiene el hogar a su nombre.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cerrar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: isOwner
                ? TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  )
                : null,
            child: Text(isOwner ? 'Quitar del hogar' : 'Quitar de la lista'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (isOwner) {
      final problem = await problemAsking(
        () => account.removeFromHome(household.id, member.id),
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(problem ?? '${member.name} ya no está en el hogar.'),
        ),
      );
      // Off the list too, but only if the phone is really out.
      if (problem != null) return;
    }
    await _change(messenger, () => households.removeMember(member.id));
  }

  Future<void> _change(
    ScaffoldMessengerState messenger,
    Future<void> Function() change,
  ) async {
    try {
      await change();
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('No se pudo guardar el cambio: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ref.watch(membersProvider).when(
          data: (members) => members,
          loading: () => const <Member>[],
          error: (_, __) => const <Member>[],
        );
    final needsDrawing =
        members.any((member) => member.isMe && member.imageSrc == null);
    return CafePanel(
      icon: Icons.group,
      title: 'Personas',
      children: [
        if (members.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 10,
            children: [
              for (final member in members)
                _Person(
                  member: member,
                  onTap: () => member.isMe
                      ? _drawMe(context, ref, member)
                      : _offerToRemove(context, ref, member),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Text(
          needsDrawing
              ? 'Tocá tu nombre para dibujarte. Para sumar a alguien, mostrale '
                  'un código QR.'
              : 'Sumá a alguien mostrándole un código QR.',
        ),
        const SizedBox(height: 12),
        CafeButton(
          icon: Icons.qr_code_2,
          label: 'Invitar a alguien',
          color: CafeButtonColor.leaf,
          onPressed: onInvite,
        ),
      ],
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({required this.member, required this.onTap});

  static const _width = 78.0;

  final Member member;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: member.isMe ? '${member.name}, vos. Cambiar tu dibujo' : null,
      excludeSemantics: member.isMe,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: _width,
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  MemberAvatar(member: member, size: 64),
                  if (member.isMe)
                    Positioned(
                      right: -4,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: CafeColors.caramel,
                          shape: BoxShape.circle,
                          border:
                              Border.all(color: CafeColors.coffee, width: 2),
                        ),
                        child: const Icon(Icons.draw, size: 13),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                member.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium,
              ),
              if (member.isMe) Text('(vos)', style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}
