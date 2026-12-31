import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../item_step.dart';
import '../models.dart';
import '../wall_time.dart';

/// Was beim Abhaken einer Unteraufgabe von [item] geschieht; `null`, wenn sich
/// dort gerade nichts abhaken lässt.
void Function(ItemStep step, bool done)? stepChanger(
    BuildContext context, ListItem item) {
  final state = context.read<AppState>();
  if (item.done ||
      item.pausedOn(today()) ||
      (state.data.list(item.listId)?.memo ?? true)) {
    return null;
  }
  return (step, done) => state.setStepDone(item, step.id, done);
}

/// Mit Unteraufgaben bleibt der Haken oben neben dem Text.
ListTileTitleAlignment? stepsAlignment(ListItem item) =>
    item.steps.isEmpty ? null : ListTileTitleAlignment.top;

/// [details] mit den Unteraufgaben von [item] darunter, nur zum Ansehen.
Widget? withSteps(ListItem item, Widget? details) => item.steps.isEmpty
    ? details
    : Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [?details, StepsView(item)],
      );

/// Unteraufgaben in einer Liste: „1 von 3“, zum Aufklappen.
class StepsView extends StatefulWidget {
  const StepsView(this.item, {super.key, this.onChanged});

  final ListItem item;

  /// `null` = nur ansehen.
  final void Function(ItemStep step, bool done)? onChanged;

  @override
  State<StepsView> createState() => _StepsViewState();
}

class _StepsViewState extends State<StepsView> {
  /// Aufgeklappte Einträge, damit sie es beim Scrollen und nach dem Abhaken
  /// eines wiederholten bleiben.
  static final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final steps = item.steps;
    final scheme = Theme.of(context).colorScheme;
    final open = _open.contains(item.series);
    final done = steps.where((s) => s.done).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: open,
          label: 'Unteraufgaben von ${item.text}',
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => open
                ? _open.remove(item.series)
                : _open.add(item.series)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(Icons.checklist,
                      size: 16, color: scheme.onSurfaceVariant),
                  Text('$done von ${steps.length}'),
                  Icon(open ? Icons.expand_less : Icons.expand_more,
                      size: 20, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
        if (open)
          for (final s in steps)
            _StepRow(s,
                onChanged: widget.onChanged == null
                    ? null
                    : (v) => widget.onChanged!(s, v)),
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow(this.step, {this.onChanged});

  final ItemStep step;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Icon(step.done ? Icons.check_circle : Icons.circle_outlined,
            size: 20,
            color: step.done && onChanged != null
                ? scheme.primary
                : scheme.onSurfaceVariant),
        Expanded(
          child: Text(step.text,
              style: step.done
                  ? const TextStyle(decoration: TextDecoration.lineThrough)
                  : TextStyle(color: scheme.onSurface)),
        ),
      ],
    );
    return MergeSemantics(
      child: Semantics(
        checked: step.done,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onChanged == null ? null : () => onChanged!(!step.done),
          child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10), child: row),
        ),
      ),
    );
  }
}

class _Draft {
  _Draft(this.id, String text, this.done)
      : text = TextEditingController(text: text);

  final String id;
  final TextEditingController text;
  bool done;
}

/// Unteraufgaben, während sie bearbeitet werden.
class StepsController extends ChangeNotifier {
  StepsController(List<ItemStep> steps)
      : _drafts = [for (final s in steps) _Draft(s.id, s.text, s.done)];

  final List<_Draft> _drafts;

  /// Noch nicht hinzugefügt, zählt beim Speichern aber mit.
  final _new = TextEditingController();
  late final _newId = newId();

  /// Ohne leere.
  List<ItemStep> get steps => [
        for (final d in _drafts)
          if (d.text.text.trim() case final text when text.isNotEmpty)
            ItemStep(id: d.id, text: text, done: d.done),
        if (_new.text.trim() case final text when text.isNotEmpty)
          ItemStep(id: _newId, text: text),
      ];

  bool get full => _drafts.length >= ItemStep.maxCount;

  void _add() {
    final text = _new.text.trim();
    if (text.isEmpty || full) return;
    _new.clear();
    _drafts.add(_Draft(newId(), text, false));
    notifyListeners();
  }

  void _remove(_Draft d) {
    _drafts.remove(d);
    notifyListeners();
    // Das Feld verwendet ihn noch bis zum nächsten Bild.
    WidgetsBinding.instance.addPostFrameCallback((_) => d.text.dispose());
  }

  void _move(int from, int to) {
    _drafts.insert(to, _drafts.removeAt(from));
    notifyListeners();
  }

  void _toggle(_Draft d) {
    d.done = !d.done;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final d in _drafts) {
      d.text.dispose();
    }
    _new.dispose();
    super.dispose();
  }
}

/// Die Unteraufgaben zum Ändern, Entfernen und Umordnen.
class StepsSliver extends StatelessWidget {
  const StepsSliver(this.controller, {super.key, required this.checkable});

  final StepsController controller;
  final bool checkable;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => SliverReorderableList(
          itemCount: controller._drafts.length,
          onReorderStart: (_) => FocusScope.of(context).unfocus(),
          onReorderItem: controller._move,
          itemBuilder: (context, i) {
            final d = controller._drafts[i];
            return Material(
              key: ValueKey(d.id),
              type: MaterialType.transparency,
              child: Row(
                children: [
                  if (checkable)
                    Checkbox(
                      semanticLabel: '${d.text.text} erledigt',
                      value: d.done,
                      onChanged: (_) => controller._toggle(d),
                    ),
                  Expanded(
                    child: TextField(
                      controller: d.text,
                      maxLength: ItemStep.maxText,
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.done,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                          hintText: 'Unteraufgabe',
                          isDense: true,
                          contentPadding: EdgeInsets.all(12),
                          counterText: ''),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Unteraufgabe entfernen',
                    icon: const Icon(Icons.close),
                    onPressed: () => controller._remove(d),
                  ),
                  if (controller._drafts.length > 1)
                    ReorderableDragStartListener(
                      index: i,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Icon(Icons.drag_handle,
                            semanticLabel: 'Verschieben'),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      );
}

/// Eingabe für eine weitere Unteraufgabe; bleibt nach dem Hinzufügen offen.
class NewStepField extends StatelessWidget {
  const NewStepField(this.controller, {super.key});

  final StepsController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => controller.full
            ? Text('Mehr als ${ItemStep.maxCount} Unteraufgaben gehen nicht.',
                style: Theme.of(context).textTheme.bodySmall)
            : TextField(
                controller: controller._new,
                maxLength: ItemStep.maxText,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                // Tastatur für die nächste offen lassen.
                onEditingComplete: () {},
                onSubmitted: (_) => controller._add(),
                decoration: InputDecoration(
                  hintText: 'Unteraufgabe hinzufügen',
                  counterText: '',
                  suffixIcon: IconButton(
                    tooltip: 'Unteraufgabe hinzufügen',
                    icon: const Icon(Icons.add),
                    onPressed: controller._add,
                  ),
                ),
              ),
      );
}
