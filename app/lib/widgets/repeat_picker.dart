import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../item_repeat.dart';

/// Auswahl der Wiederholung als Menü an der Stelle von [context]. [start] ist
/// der Termin, von dem aus gezählt wird. Liefert `null` bei Abbruch.
Future<ItemRepeat?> pickRepeat(BuildContext context,
    {required ItemRepeat? current, required DateTime start}) async {
  final box = context.findRenderObject()! as RenderBox;
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final at = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  final picked = await showMenu<ItemRepeat? Function()>(
    context: context,
    position: RelativeRect.fromRect(at, Offset.zero & overlay.size),
    items: [
      for (final (icon, label, repeat) in [
        (Icons.today_outlined, 'Täglich', ItemRepeat(RepeatUnit.day)),
        (
          Icons.work_outline,
          'Wochentage',
          ItemRepeat(RepeatUnit.week, weekdays: ItemRepeat.workdays)
        ),
        (
          Icons.view_week_outlined,
          'Wöchentlich',
          ItemRepeat(RepeatUnit.week)
        ),
        (
          Icons.calendar_month_outlined,
          'Monatlich',
          ItemRepeat(RepeatUnit.month)
        ),
        (Icons.celebration_outlined, 'Jährlich', ItemRepeat(RepeatUnit.year)),
        (Icons.tune, 'Benutzerdefiniert', null),
      ])
        PopupMenuItem(
          value: () => repeat,
          child: Row(children: [
            Icon(icon),
            const SizedBox(width: 16),
            Flexible(child: Text(label)),
          ]),
        ),
    ],
  );
  if (picked == null) return null;
  final preset = picked();
  if (preset != null || !context.mounted) return preset;
  return showDialog<ItemRepeat>(
    context: context,
    builder: (_) => _CustomRepeat(
        initial: current ??
            ItemRepeat(RepeatUnit.week, weekdays: [start.weekday]),
        weekday: start.weekday),
  );
}

/// „Wiederholen alle …“: Anzahl, Einheit und bei Wochen die Wochentage.
class _CustomRepeat extends StatefulWidget {
  const _CustomRepeat({required this.initial, required this.weekday});

  final ItemRepeat initial;

  /// Vorgabe, wenn erst hier auf Wochen gewechselt wird.
  final int weekday;

  @override
  State<_CustomRepeat> createState() => _CustomRepeatState();
}

class _CustomRepeatState extends State<_CustomRepeat> {
  late final _every =
      TextEditingController(text: '${widget.initial.every}');
  late RepeatUnit _unit = widget.initial.unit;
  late final _days = widget.initial.weekdays.isEmpty
      ? {widget.weekday}
      : widget.initial.weekdays.toSet();

  @override
  void dispose() {
    _every.dispose();
    super.dispose();
  }

  ItemRepeat? get _value {
    final every = int.tryParse(_every.text) ?? 0;
    if (every < 1 || _unit == RepeatUnit.week && _days.isEmpty) return null;
    return ItemRepeat(_unit, every: every, weekdays: _days);
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    return AlertDialog(
      title: const Text('Wiederholen alle …'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 72,
                child: TextField(
                  controller: _every,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(
                        '${ItemRepeat.maxEvery}'.length),
                  ],
                  decoration:
                      const InputDecoration(labelText: 'Anzahl'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<RepeatUnit>(
                  initialValue: _unit,
                  isExpanded: true,
                  items: [
                    for (final u in RepeatUnit.values)
                      DropdownMenuItem(value: u, child: Text(u.label)),
                  ],
                  onChanged: (u) => setState(() => _unit = u!),
                ),
              ),
            ],
          ),
          if (_unit == RepeatUnit.week) ...[
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, name) in ItemRepeat.dayNames.indexed)
                  _DayButton(
                    label: name,
                    selected: _days.contains(i + 1),
                    onTap: () => setState(() =>
                        _days.remove(i + 1) || _days.add(i + 1)),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen')),
        TextButton(
            onPressed:
                value == null ? null : () => Navigator.pop(context, value),
            child: const Text('Fertig')),
      ],
    );
  }
}

class _DayButton extends StatelessWidget {
  const _DayButton(
      {required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.primary : Colors.transparent,
        shape: CircleBorder(
            side: BorderSide(
                color: selected ? scheme.primary : scheme.outline,
                width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: Text(label,
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.4),
                  style: TextStyle(
                      color: selected
                          ? scheme.onPrimary
                          : scheme.onSurfaceVariant)),
            ),
          ),
        ),
      ),
    );
  }
}
