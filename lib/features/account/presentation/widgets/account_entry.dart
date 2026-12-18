import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../sync/data/account_sync.dart';
import '../../../sync/presentation/providers/sync_providers.dart';
import '../../../sync/presentation/server_messages.dart';
import '../pages/account_page.dart';
import '../plan_messages.dart';
import 'my_avatar.dart';

/// Opens the page of the account. It also says if there is something wrong with it,
/// so that nobody has to go in to find out.
class AccountEntry extends ConsumerWidget {
  const AccountEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(accountStateProvider).when(
          data: (state) => state,
          loading: () => const AccountState(),
          error: (_, __) => const AccountState(),
        );
    final problem = switch (state) {
      AccountState(:final reason?) => serverRefusalMessage(reason),
      AccountState(:final plan?) when plan.state != ServerPlanState.active =>
        planSummary(plan),
      _ => null,
    };
    return Material(
      color: CafeColors.paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: CafeColors.coffee, width: 2.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const AccountPage()),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const MyAvatar(size: 52),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Mi cuenta', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      problem ?? state.email ?? 'Tu dibujo y tu cuenta',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: problem == null ? null : theme.colorScheme.error,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}
