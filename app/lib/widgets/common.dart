import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../icons.dart';
import '../models.dart';
import '../theme.dart';

/// Ab dieser Breite stehen Bereiche nebeneinander.
const wideLayout = 840.0;

/// Begrenzt Inhalte auf eine gut lesbare Breite.
class Narrow extends StatelessWidget {
  const Narrow({super.key, required this.child, this.width = 720});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: child,
        ),
      );
}

final _photos = Expando<Uint8List>();

/// Bild des Kindes, ohne Bild der Anfangsbuchstabe auf seiner Farbe.
class ChildAvatar extends StatelessWidget {
  const ChildAvatar(this.kid, {super.key, this.radius = 20});

  final Child kid;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final color = childColor(context, kid.color);
    final photo = kid.photo;
    // Je Kind-Objekt nur einmal dekodieren, sonst flackert das Bild.
    final bytes = photo == null ? null : _photos[kid] ??= base64Decode(photo);
    final onColor = ThemeData.estimateBrightnessForColor(color);
    return Container(
      width: radius * 2,
      height: radius * 2,
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: bytes != null
          ? Image.memory(bytes,
              width: radius * 2,
              height: radius * 2,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              excludeFromSemantics: true)
          : ExcludeSemantics(
              child: Text(
                kid.name.isEmpty
                    ? '?'
                    : kid.name.characters.first.toUpperCase(),
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: radius,
                  fontWeight: FontWeight.w600,
                  color: onColor == Brightness.dark
                      ? Colors.white
                      : Colors.black87,
                ),
              ),
            ),
    );
  }
}

/// Bild eines Mitglieds: das des verknüpften Kindes, sonst der Anfangsbuchstabe.
class MemberAvatar extends StatelessWidget {
  const MemberAvatar({super.key, required this.name, this.kid});

  final String name;
  final Child? kid;

  @override
  Widget build(BuildContext context) => kid != null
      ? ChildAvatar(kid!)
      : CircleAvatar(child: Text(name.characters.first.toUpperCase()));
}

/// Runder Haken zum Erledigen.
class DoneCheckbox extends StatelessWidget {
  const DoneCheckbox(
      {super.key, required this.value, required this.onChanged, this.label});

  final bool value;
  final ValueChanged<bool> onChanged;
  final String? label;

  @override
  Widget build(BuildContext context) => Transform.scale(
        scale: 1.3,
        child: Checkbox(
          semanticLabel: label,
          value: value,
          onChanged: (v) => onChanged(v!),
        ),
      );
}

/// Runder Knopf zum Anlegen.
class AddButton extends StatelessWidget {
  const AddButton(
      {super.key,
      required this.tooltip,
      required this.onPressed,
      this.icon = Icons.add});

  final String tooltip;
  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) => FloatingActionButton(
        heroTag: null,
        tooltip: tooltip,
        onPressed: onPressed,
        child: Icon(icon, size: 28),
      );
}

/// Auswahl eines Kindes oder keines.
class ChildDropdown extends StatelessWidget {
  const ChildDropdown({
    super.key,
    required this.label,
    required this.none,
    required this.kids,
    required this.value,
    required this.onChanged,
  });

  final String label;

  /// Text für „kein Kind“.
  final String none;
  final List<Child> kids;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String?>(
        isExpanded: true,
        initialValue: kids.any((c) => c.id == value) ? value : null,
        decoration: InputDecoration(labelText: label),
        items: [
          DropdownMenuItem(child: Text(none)),
          for (final c in kids)
            DropdownMenuItem(value: c.id, child: Text(c.name)),
        ],
        onChanged: onChanged,
      );
}

/// Leerer Bereich mit Erklärung und optionalem nächsten Schritt.
class EmptyHint extends StatelessWidget {
  const EmptyHint(
      {super.key, required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: scheme.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(text,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant)),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.leading, this.trailing});

  final String text;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 0, 8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              if (leading != null) ...[
                IconTheme.merge(
                  data: IconThemeData(
                      color: Theme.of(context).colorScheme.primary),
                  child: leading!,
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(text,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary)),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      );
}

/// Fragt vor dem Löschen nach.
Future<bool> confirmDelete(BuildContext context,
    {required String title, String? text, String action = 'Löschen'}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: text == null ? null : Text(text),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c), child: const Text('Abbrechen')),
        FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError),
          onPressed: () => Navigator.pop(c, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Auswahl eines Symbols für Listen und Kategorien.
class IconPicker extends StatelessWidget {
  const IconPicker({super.key, required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      children: [
        for (final MapEntry(key: name, value: (icon, label))
            in listIcons.entries)
          IconButton(
            tooltip: label,
            isSelected: name == value,
            icon: Icon(icon),
            style: name == value
                ? IconButton.styleFrom(
                    backgroundColor: scheme.primaryContainer,
                    foregroundColor: scheme.onPrimaryContainer)
                : null,
            onPressed: () => onChanged(name),
          ),
      ],
    );
  }
}

/// Auswahl beteiligter Kinder; keines = Familie.
class ChildrenPicker extends StatelessWidget {
  const ChildrenPicker(
      {super.key,
      required this.children,
      required this.selected,
      required this.onChanged,
      this.single = false});

  final List<Child> children;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  /// Höchstens ein Kind wählbar.
  final bool single;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilterChip(
            avatar: const Icon(Icons.family_restroom),
            label: const Text('Familie'),
            showCheckmark: false,
            selected: selected.isEmpty,
            onSelected: (_) => onChanged({}),
          ),
          for (final c in children)
            FilterChip(
              avatar: ChildAvatar(c, radius: 12),
              label: Text(c.name),
              showCheckmark: false,
              selected: selected.contains(c.id),
              onSelected: (on) => onChanged({
                if (!single) ...selected.where((id) => id != c.id),
                if (on) c.id,
              }),
            ),
        ],
      );
}

/// Formular als Dialog: auf schmalen Bildschirmen bildschirmfüllend.
Future<void> showEditor(BuildContext context, Widget editor) {
  final narrow = MediaQuery.sizeOf(context).width < 600;
  return showDialog<void>(
    context: context,
    // Ein Tipp daneben soll keine Eingaben verwerfen.
    barrierDismissible: false,
    builder: (_) => narrow
        ? Dialog.fullscreen(child: editor)
        : Dialog(
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 760),
              child: editor,
            ),
          ),
  );
}

/// Rahmen eines Formulars mit Titel, „Speichern“ und optional „Löschen“.
class EditorFrame extends StatefulWidget {
  const EditorFrame({
    super.key,
    required this.title,
    required this.children,
    required this.onSave,
    this.onDelete,
  });

  final String title;
  final List<Widget> children;

  /// Speichert; `false` = Eingaben unvollständig, das Formular bleibt offen.
  final Future<bool> Function() onSave;

  /// Löscht nach eigener Rückfrage; `false` = doch nicht.
  final Future<bool> Function()? onDelete;

  @override
  State<EditorFrame> createState() => _EditorFrameState();
}

class _EditorFrameState extends State<EditorFrame> {
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    var close = false;
    try {
      close = await action();
    } catch (e) {
      debugPrint('Speichern fehlgeschlagen: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Das hat nicht geklappt. Ist der Speicher voll?')));
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (close) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: IconButton(
            tooltip: 'Abbrechen',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
          // Kleiner als sonst: Daneben stehen noch die Knöpfe.
          title: Text(widget.title, style: const TextStyle(fontSize: 20)),
          actions: [
            if (widget.onDelete != null)
              IconButton(
                tooltip: 'Löschen',
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => _run(widget.onDelete!),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: FilledButton(
                onPressed: _busy ? null : () => _run(widget.onSave),
                child: const Text('Speichern'),
              ),
            ),
          ],
        ),
        body: ListView.separated(
          padding: const EdgeInsets.all(20),
          itemCount: widget.children.length,
          separatorBuilder: (_, _) => const SizedBox(height: 16),
          itemBuilder: (_, i) => widget.children[i],
        ),
      );
}

/// Beschriftete Zeile, die eine Auswahl öffnet (Datum, Uhrzeit).
class PickerField extends StatelessWidget {
  const PickerField({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.icon,
    this.onClear,
  });

  final String label;

  /// `null` = noch nichts gewählt.
  final String? value;
  final VoidCallback onTap;
  final IconData? icon;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          borderRadius: cardRadius,
          onTap: onTap,
          child: InputDecorator(
            isEmpty: value == null,
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: icon == null ? null : Icon(icon),
              suffixIcon: value == null || onClear == null
                  ? null
                  : IconButton(
                      tooltip: '$label entfernen',
                      icon: const Icon(Icons.clear),
                      onPressed: onClear),
            ),
            child: value == null ? null : Text(value!),
          ),
        ),
      );
}

Future<DateTime?> pickDay(BuildContext context, DateTime initial,
    {DateTime? first}) async {
  final from = first ?? DateTime.utc(2000);
  final d = await showDatePicker(
    context: context,
    initialDate: DateTime(initial.year, initial.month, initial.day),
    firstDate: DateTime(from.year, from.month, from.day),
    lastDate: DateTime(2100, 12, 31),
  );
  return d == null ? null : DateTime.utc(d.year, d.month, d.day);
}
