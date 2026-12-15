import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_panel.dart';
import '../../domain/entities/reminder_schedule.dart';
import '../providers/reminder_providers.dart';

class ReminderSettingsSection extends ConsumerWidget {
  const ReminderSettingsSection({super.key});

  static const _weekdays = [
    'Lunes',
    'Martes',
    'Miércoles',
    'Jueves',
    'Viernes',
    'Sábado',
    'Domingo',
  ];

  Future<void> _editReminder(
    BuildContext context,
    WidgetRef ref, [
    ReminderSchedule? existing,
  ]) async {
    final result = await showDialog<ReminderSchedule>(
      context: context,
      builder: (_) => _ReminderEditorDialog(
        existing: existing,
        weekdayNames: _weekdays,
      ),
    );
    if (result == null || !context.mounted) return;

    try {
      final notifications =
          ref.read(reminderNotificationSchedulerProvider);
      if (!await notifications.requestPermission()) {
        throw StateError(
          'Activá las notificaciones para recibir recordatorios.',
        );
      }
      await ref.read(reminderRepositoryProvider).saveReminder(result);
      await notifications.refreshNow();
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo guardar el recordatorio: $error')),
        );
      }
    }
  }

  Future<void> _deleteReminder(
    BuildContext context,
    WidgetRef ref,
    String id,
  ) async {
    try {
      await ref.read(reminderRepositoryProvider).deleteReminder(id);
      await ref.read(reminderNotificationSchedulerProvider).refreshNow();
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('No se pudo borrar el recordatorio: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reminders = ref.watch(remindersProvider);
    return CafePanel(
      icon: Icons.notifications,
      title: 'Recordatorios de compras',
      children: [
        const Text(
          'Elegí los días y la hora. Se avisa solo si hay productos para comprar.',
        ),
        const SizedBox(height: 12),
        reminders.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) =>
              Text('No se pudieron cargar los recordatorios: $error'),
          data: (items) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final reminder in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: CafeColors.cream,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      side: const BorderSide(
                        color: CafeColors.creamEdge,
                        width: 2,
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.only(left: 12, right: 4),
                      title: Text(
                        reminder.timeLabel,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      subtitle: Text(
                        _weekdaySummary(reminder.weekdays),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => _editReminder(context, ref, reminder),
                      trailing: IconButton(
                        tooltip: 'Borrar recordatorio',
                        onPressed: () =>
                            _deleteReminder(context, ref, reminder.id),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                  ),
                ),
              CafeButton(
                icon: Icons.add_alarm,
                label: 'Agregar recordatorio',
                onPressed: () => _editReminder(context, ref),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Abrí la app de vez en cuando para actualizar los próximos avisos.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  String _weekdaySummary(int weekdays) {
    final selected = [
      for (var index = 0; index < _weekdays.length; index++)
        if (weekdays & (1 << index) != 0) _weekdays[index],
    ];
    return selected.join(', ');
  }
}

class _ReminderEditorDialog extends StatefulWidget {
  const _ReminderEditorDialog({
    required this.existing,
    required this.weekdayNames,
  });

  final ReminderSchedule? existing;
  final List<String> weekdayNames;

  @override
  State<_ReminderEditorDialog> createState() => _ReminderEditorDialogState();
}

class _ReminderEditorDialogState extends State<_ReminderEditorDialog> {
  late int _weekdays;
  late TimeOfDay _time;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _weekdays = existing?.weekdays ?? 31;
    _time = existing == null
        ? const TimeOfDay(hour: 19, minute: 0)
        : TimeOfDay(hour: existing.hour, minute: existing.minute);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(
          widget.existing == null
              ? 'Nuevo recordatorio'
              : 'Editar recordatorio',
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Días'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (var index = 0;
                      index < widget.weekdayNames.length;
                      index++)
                    FilterChip(
                      label: Text(widget.weekdayNames[index]),
                      selected: _weekdays & (1 << index) != 0,
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _weekdays |= 1 << index;
                          } else {
                            _weekdays &= ~(1 << index);
                          }
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _chooseTime,
                icon: const Icon(Icons.schedule),
                label: Text(_time.format(context)),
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
            onPressed: _weekdays == 0 ? null : _save,
            child: const Text('Guardar'),
          ),
        ],
      );

  Future<void> _chooseTime() async {
    final selected = await showTimePicker(context: context, initialTime: _time);
    if (selected != null && mounted) setState(() => _time = selected);
  }

  void _save() {
    final existing = widget.existing;
    Navigator.of(context).pop(
      ReminderSchedule(
        id: existing?.id ?? const Uuid().v4(),
        weekdays: _weekdays,
        hour: _time.hour,
        minute: _time.minute,
      ),
    );
  }
}
