import 'dart:convert';
import 'dart:math' show sqrt1_2;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../theme.dart';
import '../wall_time.dart';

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

/// Dekodiert ein gespeichertes Bild, je Eintrag nur einmal: Sonst flackert es.
Uint8List? _photoOf(Entity e, String? photo) =>
    photo == null ? null : _photos[e] ??= base64Decode(photo);

/// Bild eines Rezepts, ohne Bild ein Symbol.
class RecipePhoto extends StatelessWidget {
  const RecipePhoto(this.recipe,
      {super.key, required this.width, required this.height});

  final Recipe? recipe;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = recipe == null ? null : _photoOf(recipe!, recipe!.photo);
    return ClipRRect(
      borderRadius: cardRadius,
      child: Container(
        width: width,
        height: height,
        color: scheme.secondaryContainer,
        child: bytes != null
            ? Image.memory(bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true)
            : Icon(Icons.restaurant, color: scheme.onSecondaryContainer),
      ),
    );
  }
}

/// Zahl der Portionen mit Knöpfen für weniger und mehr.
class ServingsStepper extends StatelessWidget {
  const ServingsStepper(
      {super.key, required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Weniger Portionen',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: value > 1 ? () => onChanged(value - 1) : null,
          ),
          Flexible(
              child: Text(value == 1 ? '1 Portion' : '$value Portionen')),
          IconButton(
            tooltip: 'Mehr Portionen',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: value < 99 ? () => onChanged(value + 1) : null,
          ),
        ],
      );
}

/// Bild einer Person, ohne Bild der Anfangsbuchstabe auf ihrer Farbe. Ein mit
/// einem Kind verknüpftes Konto sieht aus wie das Kind. Ist es groß genug, steht
/// unten rechts im Kreis das Alter, wenn der Geburtstag bekannt ist. Mit
/// [showOpen] zeigt oben rechts ein grüner Kreis, dass sie die App offen hat.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar(this.person,
      {super.key, this.radius = 20, this.showOpen = false});

  final Person person;
  final double radius;
  final bool showOpen;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final data = state.data;
    final shown = switch (person) {
      Member(:final childId) => data.child(childId) ?? person,
      Child() => person,
    };
    final color = personColor(context, data, shown);
    final bytes = _photoOf(shown, shown.photo);
    final picture = Container(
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
          : _Initial(shown.name, color: color, size: radius),
    );
    final age = switch (shown.birthday) {
      final born? when state.showAge && radius >= _minForAge => ageInMonths(born, today()),
      _ => -1,
    };
    final open = showOpen && state.isOpenFor(shown);
    if (age < 0 && !open) return picture;
    final dot = radius * .3 + 6;
    // Mitte des Kreises auf dem Rand des Bildes.
    final inset = radius * (1 - sqrt1_2) - dot / 2;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        picture,
        if (age >= 0)
          Positioned(right: -2, bottom: -2, child: _Age(age, size: radius * .5 + 12)),
        if (open) Positioned(right: inset, top: inset, child: _OpenDot(size: dot)),
      ],
    );
  }

  /// Auf kleineren Bildern wäre das Alter nicht zu lesen.
  static const _minForAge = 28;
}

/// Grüner Kreis: Die Person hat die App gerade offen.
class _OpenDot extends StatelessWidget {
  const _OpenDot({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Hat die App gerade offen',
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF2EAD4B),
            border: Border.all(
                color: Theme.of(context).colorScheme.surfaceContainerLow, width: 2),
          ),
        ),
      );
}

/// Alter in einem Kreis: „5J“, bei Babys „7M“.
class _Age extends StatelessWidget {
  const _Age(this.months, {required this.size});

  final int months;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Alter: ${formatAge(months)}',
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * .1),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.primary,
          border: Border.all(color: scheme.surface, width: 2),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            formatAgeShort(months),
            textScaler: TextScaler.noScaling,
            maxLines: 1,
            style: TextStyle(
              fontSize: size * .42,
              height: 1,
              fontWeight: FontWeight.w700,
              color: scheme.onPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Kleine Bilder von [people] nebeneinander, ab dem vierten nur die Anzahl der
/// übrigen.
class PeopleAvatars extends StatelessWidget {
  const PeopleAvatars(this.people, {super.key});

  final Iterable<Person> people;

  static const _shown = 3;

  @override
  Widget build(BuildContext context) {
    // Eine Person mehr nähme so viel Platz weg wie „+1“.
    final shown = people.length > _shown + 1 ? _shown : people.length;
    return Tooltip(
      message: 'Für ${people.map((p) => p.name).join(', ')}',
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final p in people.take(shown))
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: PersonAvatar(p, radius: 12),
            ),
          if (people.length > shown)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text('+${people.length - shown}',
                  style: Theme.of(context).textTheme.labelMedium),
            ),
        ],
      ),
    );
  }
}

/// Anfangsbuchstabe von [name], lesbar auf [color].
class _Initial extends StatelessWidget {
  const _Initial(this.name, {required this.color, required this.size});

  final String name;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Text(
          name.isEmpty ? '?' : name.characters.first.toUpperCase(),
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w600,
            color: ThemeData.estimateBrightnessForColor(color) ==
                    Brightness.dark
                ? Colors.white
                : Colors.black87,
          ),
        ),
      );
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

/// Steht in Merklisten anstelle des Hakens, genauso breit. [done]: abgehakt,
/// bevor die Liste zur Merkliste wurde.
class PointMark extends StatelessWidget {
  const PointMark({super.key, this.done = false});

  final bool done;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: kMinInteractiveDimension,
        child: Icon(done ? Icons.check_circle : Icons.circle,
            size: done ? null : 8,
            semanticLabel: done ? 'Erledigt' : null,
            color: Theme.of(context).colorScheme.primary),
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

/// Auswahl einer Person oder keiner.
class PersonDropdown extends StatelessWidget {
  const PersonDropdown({
    super.key,
    required this.label,
    required this.none,
    required this.people,
    required this.value,
    required this.onChanged,
    this.helper,
  });

  final String label;
  final String? helper;

  /// Text für „niemand“.
  final String none;
  final List<Person> people;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String?>(
        isExpanded: true,
        initialValue: people.any((p) => p.id == value) ? value : null,
        decoration: InputDecoration(
            labelText: label, helperText: helper, helperMaxLines: 3),
        items: [
          DropdownMenuItem(child: Text(none)),
          for (final p in people)
            DropdownMenuItem(value: p.id, child: Text(p.name)),
        ],
        onChanged: onChanged,
      );
}

/// Leerer Bereich mit Erklärung und optionalem nächsten Schritt.
class EmptyHint extends StatelessWidget {
  const EmptyHint(
      {super.key, this.icon, this.leading, required this.text, this.action})
      : assert((icon == null) != (leading == null));

  final IconData? icon;

  /// Statt [icon], etwa ein [ListIcon].
  final Widget? leading;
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
          IconTheme.merge(
            data: IconThemeData(size: 40, color: scheme.onSurfaceVariant),
            child: leading ?? Icon(icon),
          ),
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

/// Überschrift über den [count] erledigten Einträgen einer Liste; Antippen
/// klappt sie auf und zu. Ohne [onToggle] stehen sie immer da.
class DoneTitle extends StatelessWidget {
  const DoneTitle(
      {super.key,
      required this.count,
      required this.expanded,
      required this.onToggle,
      this.trailing});

  final int count;
  final bool expanded;
  final VoidCallback? onToggle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 4),
      child: Row(
        children: [
          Expanded(
            child: MergeSemantics(
              child: Semantics(
                header: true,
                button: onToggle != null,
                expanded: onToggle == null ? null : expanded,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: onToggle,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      children: [
                        const SizedBox(width: 8),
                        if (onToggle != null) ...[
                          Icon(
                              expanded
                                  ? Icons.keyboard_arrow_down
                                  : Icons.keyboard_arrow_right,
                              color: color),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text('Erledigt',
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(color: color)),
                        ),
                        const SizedBox(width: 10),
                        Text(formatNumber(count),
                            style: theme.textTheme.titleSmall
                                ?.copyWith(color: color)),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Hakt [item] ab oder auf. Bei Wiederholtem steht danach gleich der nächste
/// Termin da, deshalb mit Hinweis und „Rückgängig“.
Future<void> setItemDone(BuildContext context, ListItem item, bool done) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  await state.setDone(item, done);
  if (!done || item.repeat == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text('„${item.text}“ erledigt, der nächste Termin steht an'),
      persist: false,
      action: SnackBarAction(
          label: 'Rückgängig', onPressed: () => state.setDone(item, false)),
    ));
}

/// Fragt vor dem Löschen nach.
Future<bool> confirmDelete(BuildContext context,
        {required String title, String? text, String action = 'Löschen'}) =>
    confirm(context, title: title, text: text, action: action);

/// Wie [Audience] in der Oberfläche heißt.
extension AudienceText on Audience {
  String get label => switch (this) {
        Audience.family => 'Familie',
        Audience.parents => 'Nur Eltern',
        Audience.personal => 'Nur ich',
      };

  /// Was in dem Bereich liegt.
  String get content => switch (this) {
        Audience.family => 'Gemeinsame Listen, Tagebücher und Notizen',
        Audience.parents => 'Listen, Tagebücher und Notizen nur für Eltern',
        Audience.personal => 'Persönliche Listen, Tagebücher und Notizen',
      };

  String get description => switch (this) {
        Audience.family => 'Sichtbar für die ganze Familie.',
        Audience.parents =>
          'Sichtbar nur für Elternteile, nicht für Kinderkonten.',
        Audience.personal => 'Sichtbar nur für dich.',
      };

  IconData get icon => switch (this) {
        Audience.family => Icons.groups_outlined,
        Audience.parents => Icons.supervisor_account_outlined,
        Audience.personal => Icons.lock_outline,
      };
}

/// Auswahl, wer etwas sieht. Ohne Konto gibt es nichts zu wählen.
class AudiencePicker extends StatelessWidget {
  const AudiencePicker(
      {super.key,
      required this.title,
      required this.value,
      required this.onChanged,
      this.old,
      this.hint = ''});

  final String title;
  final Audience value;
  final ValueChanged<Audience> onChanged;

  /// Bisheriger Kreis; bleibt auch dann zur Wahl, wenn das Konto ihn nicht
  /// mehr verwenden darf.
  final Audience? old;

  /// Ergänzt die Erklärung, wenn es nicht alle sehen.
  final String hint;

  static List<Audience> _choices(AppState state, Audience? old) =>
      [for (final a in Audience.values) if (state.canUse(a) || a == old) a];

  static bool offered(AppState state, Audience? old) =>
      _choices(state, old).length > 1;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        Text(title),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final a in _choices(state, old))
              ChoiceChip(
                avatar: Icon(a.icon),
                showCheckmark: false,
                label: Text(a.label),
                selected: value == a,
                onSelected: (_) => onChanged(a),
              ),
          ],
        ),
        Text('${value.description}${value == Audience.family ? '' : hint}',
            style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// Fragt nach, bevor mehr Leute als bisher [what] sehen.
Future<bool> confirmAudience(BuildContext context,
        {required Audience? from,
        required Audience to,
        required String what}) async =>
    from == null ||
    to.index >= from.index ||
    await confirm(context,
        title: to == Audience.family
            ? 'Für alle sichtbar machen?'
            : 'Für Eltern sichtbar machen?',
        text: '${to == Audience.family ? 'Die ganze Familie sieht' : 'Alle Elternteile sehen'} '
            'dann $what.',
        action: 'Sichtbar machen');

/// Zeichen an dem, was nicht die ganze Familie sieht.
class AudienceIcon extends StatelessWidget {
  const AudienceIcon(this.audience, {super.key, this.size = 20});

  final Audience audience;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: audience.description,
        child: Icon(audience.icon,
            size: size,
            color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
}

/// Rückfrage vor etwas, das sich nicht zurücknehmen lässt.
Future<bool> confirm(BuildContext context,
    {required String title, String? text, required String action}) async {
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

/// Fragt nach einem Namen, einzeilig und ohne überflüssige Leerzeichen.
/// `null` = abgebrochen oder leer.
Future<String?> askName(BuildContext context,
    {required String title,
    int? maxLength,
    TextCapitalization capitalization = TextCapitalization.words}) async {
  var text = '';
  final name = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        autofocus: true,
        maxLength: maxLength,
        textCapitalization: capitalization,
        decoration: const InputDecoration(labelText: 'Name', counterText: ''),
        onChanged: (v) => text = v,
        onSubmitted: (v) => Navigator.pop(c, v),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c), child: const Text('Abbrechen')),
        FilledButton(
            onPressed: () => Navigator.pop(c, text),
            child: const Text('Übernehmen')),
      ],
    ),
  );
  final clean = name?.trim().replaceAll(RegExp(r'\s+'), ' ') ?? '';
  return clean.isEmpty ? null : clean;
}

Future<String?> askTag(BuildContext context) => askName(context,
    title: 'Neuer Tag',
    maxLength: ListTag.maxLength,
    capitalization: TextCapitalization.sentences);

/// Auswahl eines Symbols für Listen, Kategorien und Tagebücher.
class IconPicker extends StatelessWidget {
  const IconPicker({super.key, required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = IconButton.styleFrom(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer);
    final emoji = isEmoji(value);
    return Wrap(
      children: [
        IconButton(
          tooltip: 'Emoji wählen',
          isSelected: emoji,
          icon: emoji
              ? ListIcon(value)
              : const Icon(Icons.add_reaction_outlined),
          style: emoji ? selected : null,
          onPressed: () async {
            final picked = await pickEmoji(context);
            if (picked != null) onChanged(picked);
          },
        ),
        for (final MapEntry(key: name, value: (icon, label))
            in listIcons.entries)
          IconButton(
            tooltip: label,
            isSelected: name == value,
            icon: Icon(icon),
            style: name == value ? selected : null,
            onPressed: () => onChanged(name),
          ),
      ],
    );
  }
}

/// Fragt nach dem Icon des Tags [tag]; `null` = abgebrochen, sonst das neue,
/// womöglich keins.
Future<({String? icon})?> pickTagIcon(
        BuildContext context, String tag, String? current) =>
    showDialog<({String? icon})>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Icon für „$tag“'),
        scrollable: true,
        content: IconPicker(
            value: current ?? '',
            onChanged: (icon) => Navigator.pop(c, (icon: icon))),
        actions: [
          if (current != null)
            TextButton(
                onPressed: () => Navigator.pop(c, (icon: null)),
                child: const Text('Ohne Icon')),
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Abbrechen')),
        ],
      ),
    );

/// [ChoiceChip], auf Wunsch mit einem Icon statt des Hakens.
class IconChoiceChip extends StatelessWidget {
  const IconChoiceChip(
      {super.key,
      required this.label,
      this.icon,
      required this.selected,
      required this.onSelected});

  final String label;
  final String? icon;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
        avatar: icon == null ? null : ListIcon(icon!),
        showCheckmark: icon == null,
        label: Text(label),
        selected: selected,
        onSelected: onSelected,
      );
}

/// Emoji aus den Vorschlägen antippen oder über die Tastatur eingeben.
Future<String?> pickEmoji(BuildContext context) => showDialog<String>(
    context: context, builder: (_) => const _EmojiDialog());

class _EmojiDialog extends StatefulWidget {
  const _EmojiDialog();

  @override
  State<_EmojiDialog> createState() => _EmojiDialogState();
}

class _EmojiDialogState extends State<_EmojiDialog> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _text.text.trim();
    if (isEmoji(text)) {
      Navigator.pop(context, text);
    } else {
      setState(() => _error = 'Bitte genau ein Emoji eingeben');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Emoji wählen'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _text,
              decoration: InputDecoration(
                  labelText: 'Anderes Emoji',
                  hintText: 'Über die Tastatur eingeben',
                  errorText: _error),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            Wrap(
              children: [
                for (final e in suggestedEmojis)
                  IconButton(
                      icon: ListIcon(e),
                      onPressed: () => Navigator.pop(context, e)),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen')),
          FilledButton(onPressed: _submit, child: const Text('Übernehmen')),
        ],
      );
}

/// Auswahl beteiligter Personen über ihre IDs; niemand = [none].
class PeoplePicker extends StatelessWidget {
  const PeoplePicker(
      {super.key,
      required this.people,
      required this.selected,
      required this.onChanged,
      this.single = false,
      this.none = 'Familie'});

  final List<Person> people;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  /// Höchstens eine Person wählbar.
  final bool single;
  final String none;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilterChip(
            avatar: Icon(none == 'Familie'
                ? Icons.family_restroom
                : Icons.person_off_outlined),
            label: Text(none),
            showCheckmark: false,
            selected: selected.isEmpty,
            onSelected: (_) => onChanged({}),
          ),
          for (final p in people)
            FilterChip(
              avatar: PersonAvatar(p, radius: 12),
              label: Text(p.name),
              showCheckmark: false,
              selected: selected.contains(p.id),
              onSelected: (on) => onChanged({
                if (!single) ...selected.where((other) => other != p.id),
                if (on) p.id,
              }),
            ),
        ],
      );
}

/// Fragt, wem ein Eintrag zugeordnet sein soll; `null` = abgebrochen.
Future<Set<String>?> pickPeople(
    BuildContext context, List<Person> people, Set<String> selected) {
  var chosen = selected;
  return showDialog<Set<String>>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (_, setState) => AlertDialog(
        title: const Text('Für wen?'),
        content: SingleChildScrollView(
          child: PeoplePicker(
            none: 'Niemand',
            people: people,
            selected: chosen,
            onChanged: (v) => setState(() => chosen = v),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, chosen),
              child: const Text('Übernehmen')),
        ],
      ),
    ),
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
    this.saveLabel = 'Speichern',
    this.onDelete,
    this.footer,
    this.sliver,
    this.after = const [],
  });

  final String title;
  final String saveLabel;
  final List<Widget> children;

  /// Steht zwischen [children] und [after] und rollt mit ihnen zusammen: Nur
  /// so rollt das Formular mit, wenn man darin etwas an den Rand zieht.
  final Widget? sliver;
  final List<Widget> after;

  /// Speichert; `false` = Eingaben unvollständig, das Formular bleibt offen.
  final Future<bool> Function() onSave;

  /// Löscht nach eigener Rückfrage; `false` = doch nicht.
  final Future<bool> Function()? onDelete;

  /// Bleibt unter den Feldern stehen, auch über der Tastatur.
  final Widget? footer;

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

  Widget _list(List<Widget> children) => SliverList.separated(
        itemCount: children.length,
        separatorBuilder: (_, _) => const SizedBox(height: 16),
        itemBuilder: (_, i) => children[i],
      );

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
                child: Text(widget.saveLabel),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.all(20),
                    sliver: SliverMainAxisGroup(slivers: [
                      _list(widget.children),
                      if (widget.sliver != null) ...[
                        const SliverToBoxAdapter(child: SizedBox(height: 16)),
                        widget.sliver!,
                      ],
                      if (widget.after.isNotEmpty) ...[
                        const SliverToBoxAdapter(child: SizedBox(height: 16)),
                        _list(widget.after),
                      ],
                    ]),
                  ),
                ],
              ),
            ),
            ?widget.footer,
          ],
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
    {DateTime? first, DateTime? last, bool yearFirst = false}) async {
  final from = first ?? DateTime.utc(2000);
  final d = await showDatePicker(
    context: context,
    initialDate: DateTime(initial.year, initial.month, initial.day),
    firstDate: DateTime(from.year, from.month, from.day),
    lastDate: last == null
        ? DateTime(2100, 12, 31)
        : DateTime(last.year, last.month, last.day),
    initialDatePickerMode:
        yearFirst ? DatePickerMode.year : DatePickerMode.day,
  );
  return d == null ? null : DateTime.utc(d.year, d.month, d.day);
}

/// Steht bei pausierten Einträgen anstelle des Hakens.
class ResumeButton extends StatelessWidget {
  const ResumeButton(this.item, {super.key});

  final ListItem item;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: '${item.text} fortsetzen',
        icon: const Icon(Icons.play_arrow),
        onPressed: () => context.read<AppState>().resume(item),
      );
}
