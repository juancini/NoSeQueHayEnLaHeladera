import 'package:flutter/material.dart';
import 'package:heladera_sync/heladera_sync.dart';

/// Asks which of [homes] to bring to this phone, and returns its id.
Future<String?> askWhichHome(BuildContext context, List<ServerHome> homes) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  '¿Qué hogar querés traer?',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                subtitle: const Text(
                  'Vuelven las listas compartidas. Si habías guardado las '
                  'privadas, después las traés en Mi cuenta, con tu código.',
                ),
              ),
              for (final home in homes)
                ListTile(
                  leading: const Icon(Icons.home_rounded),
                  title: Text(home.name),
                  onTap: () => Navigator.of(context).pop(home.id),
                ),
            ],
          ),
        ),
      ),
    );
