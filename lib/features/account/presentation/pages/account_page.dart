import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../../core/widgets/cafe_page_header.dart';
import '../../../household/presentation/draw_me.dart';
import '../../../household/presentation/providers/household_providers.dart';
import '../../../sync/presentation/providers/sync_providers.dart';
import '../../../sync/presentation/widgets/account_section.dart';
import '../../../vault/presentation/providers/vault_providers.dart';
import '../../../vault/presentation/widgets/vault_section.dart';
import '../widgets/my_avatar.dart';

/// Who uses this phone: their drawing, and their account if they have one.
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  @override
  void initState() {
    super.initState();
    if (ref.read(accountSyncProvider) case final account?) {
      unawaited(account.refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final household = ref.watch(currentHouseholdProvider).when(
          data: (household) => household,
          loading: () => null,
          error: (_, __) => null,
        );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        // Nothing is typed here, and it shouldn't be redone behind a keyboard.
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const CafePageHeader(title: 'Mi cuenta'),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    6,
                    14,
                    20 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    const _Me(),
                    const SizedBox(height: 18),
                    if (ref.watch(accountSyncProvider) case final account?)
                      AccountSection(
                        account: account,
                        householdId: household?.id,
                      ),
                    if (ref.watch(vaultSyncProvider) case final vault?)
                      VaultSection(vault: vault),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The drawing in the middle, to change it by tapping it, and the name.
class _Me extends ConsumerWidget {
  const _Me();

  static const _size = 136.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = watchMe(ref);
    if (me == null) return const Center(child: MyAvatar(size: _size));
    final theme = Theme.of(context).textTheme;
    return Column(
      children: [
        Semantics(
          button: true,
          label: 'Cambiar tu dibujo',
          excludeSemantics: true,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => drawMe(context, ref, me),
            child: Stack(
              children: [
                const MyAvatar(size: _size),
                Positioned(
                  right: 2,
                  bottom: 2,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: CafeColors.caramel,
                      shape: BoxShape.circle,
                      border: Border.all(color: CafeColors.coffee, width: 2.5),
                    ),
                    child: const Icon(Icons.draw, size: 20),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          me.name,
          style: theme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        if (me.imageSrc == null)
          Text('Tocá el círculo para dibujarte.', style: theme.bodySmall),
      ],
    );
  }
}
