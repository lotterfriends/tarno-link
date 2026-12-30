import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../ingredients.dart';
import '../models.dart';
import '../search.dart';
import '../photo.dart';
import '../recipe_import/recipe_import.dart';
import '../recipe_import/recipe_page.dart';
import '../sync/sync_service.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import 'list_editors.dart';

/// Fragt nach einem Link und öffnet das Rezept daraus zum Prüfen.
Future<void> startRecipeImport(BuildContext context) async {
  final draft = await showDialog<Recipe>(
      context: context, builder: (_) => const _ImportDialog());
  if (draft != null && context.mounted) {
    await showEditor(context, RecipeEditor(draft: draft));
  }
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog();

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final _link = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    final url = webUrl(_link.text);
    if (url == null) {
      setState(() => _error = 'Bitte den Link zu einem Rezept einfügen');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final recipe = await importRecipe(context.read<AppState>(), url);
      if (mounted) Navigator.pop(context, recipe);
    } on ImportException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Von einer Webseite'),
        content: TextField(
          controller: _link,
          autofocus: true,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
              labelText: 'Link zum Rezept',
              hintText: 'https://…',
              errorText: _error,
              errorMaxLines: 4),
          onSubmitted: (_) => _load(),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: _loading ? null : _load,
              child: Text(_loading ? 'Wird geladen …' : 'Übernehmen')),
        ],
      );
}

/// Rezept anlegen oder ändern.
class RecipeEditor extends StatefulWidget {
  const RecipeEditor({super.key, this.recipe, this.draft});

  final Recipe? recipe;

  /// Vorlage für ein neues Rezept, z. B. von einer Webseite.
  final Recipe? draft;

  @override
  State<RecipeEditor> createState() => _RecipeEditorState();
}

class _RecipeEditorState extends State<RecipeEditor> {
  late final _old = widget.recipe;
  late final _from = widget.recipe ?? widget.draft;
  late final _name = TextEditingController(text: _from?.name);
  late final _minutes =
      TextEditingController(text: _from?.minutes?.toString());
  late final _ingredients =
      TextEditingController(text: _from?.ingredients.join('\n'));
  late final _steps = TextEditingController(text: _from?.steps);
  late final _note = TextEditingController(text: _from?.note);
  final _category = TextEditingController();
  late final _categories = [...?_from?.categories];

  /// Zum Einstieg, bis es eigene Kategorien gibt.
  static const _starters = ['Backen', 'Schnell', 'Suppen'];
  late int _servings = _from?.servings ?? Recipe.defaultServings;
  late String? _photo = _from?.photo;
  bool _loading = false;
  String? _nameError;
  String? _minutesError;
  String? _photoError;
  String? _sizeError;

  @override
  void dispose() {
    for (final c in [_name, _minutes, _ingredients, _steps, _note, _category]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Vorschläge und gewählte Kategorien, jede einmal. Neue stehen hinten,
  /// damit beim Antippen nichts unter dem Finger wegrutscht.
  List<String> _choices(AppData data) {
    final seen = <String>{};
    return [
      for (final c in [
        ...data.recipeCategories,
        ..._starters,
        ..._categories,
      ])
        if (seen.add(c.toLowerCase()))
          // Hier gewählt: in der Schreibweise, die gespeichert wird.
          _categories
                  .where((x) => x.toLowerCase() == c.toLowerCase())
                  .firstOrNull ??
              c,
    ];
  }

  /// Wählt die eingetippte Kategorie, in der Schreibweise der anderen
  /// Rezepte. Hat sie nur dieses, lässt sich die Schreibweise so ändern.
  void _addCategory() {
    final text = _category.text.trim();
    if (text.isEmpty) return;
    bool same(String c) => c.toLowerCase() == text.toLowerCase();
    final others = context
        .read<AppState>()
        .data
        .recipes
        .where((r) => r.id != _old?.id)
        .expand((r) => r.categories);
    final name = others.followedBy(_starters).where(same).firstOrNull ?? text;
    final at = _categories.indexWhere(same);
    at < 0 ? _categories.add(name) : _categories[at] = name;
    _category.clear();
  }

  Future<void> _pickPhoto() async {
    if (_loading) return;
    setState(() => _photoError = null);
    String? photo;
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (file == null || !mounted) return;
      setState(() => _loading = true);
      photo = await preparePhoto(await file.readAsBytes(), recipePhoto);
    } catch (e) {
      debugPrint('Bild nicht lesbar: $e');
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (photo == null) {
        _photoError = 'Das Bild konnte nicht gelesen werden. '
            'Bitte ein JPEG oder PNG wählen.';
      } else {
        _photo = photo;
      }
    });
  }

  Future<bool> _save() async {
    // Auch, was noch ohne Tipp auf das Plus im Feld steht.
    setState(_addCategory);
    final name = _name.text.trim();
    final minutes = int.tryParse(_minutes.text.trim());
    final recipe = Recipe(
      id: _from?.id ?? newId(),
      sort: _from?.sort ?? newSort(),
      name: name,
      servings: _servings,
      minutes: minutes,
      ingredients: [
        for (final line in _ingredients.text.split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ],
      steps: _steps.text.trim(),
      note: _note.text.trim(),
      categories: [..._categories],
      source: _from?.source,
      photo: _photo,
    );
    // Etwas Luft für Namen, Zeitstempel und Verschlüsselung.
    final tooLong = utf8.encode(jsonEncode(recipe.toJson())).length >
        SyncService.maxRecordBytes - 512;
    setState(() {
      _nameError = name.isEmpty ? 'Bitte einen Namen eingeben' : null;
      _minutesError = _minutes.text.trim().isNotEmpty &&
              (minutes == null || minutes < 1 || minutes > 9999)
          ? 'z. B. 45'
          : null;
      _sizeError = tooLong
          ? 'Das Rezept ist zu lang. Bitte Zubereitung oder Notizen kürzen '
              'oder das Bild entfernen.'
          : null;
    });
    if (_nameError != null || _minutesError != null || tooLong) return false;
    await context.read<AppState>().put(recipe);
    return true;
  }

  Future<bool> _delete() async {
    final state = context.read<AppState>();
    if (!await confirmDelete(context,
        title: 'Rezept löschen?',
        text: '„${_old!.name}“ wird bei allen gelöscht. Im Kochplan bleibt '
            'der Name stehen.')) {
      return false;
    }
    await state.delete(_old);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final error = TextStyle(color: Theme.of(context).colorScheme.error);
    return EditorFrame(
      title: _old == null ? 'Neues Rezept' : 'Rezept',
      onSave: _save,
      onDelete: _old == null ? null : _delete,
      children: [
        if (_sizeError != null) Text(_sizeError!, style: error),
        TextField(
          controller: _name,
          autofocus: _from == null,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: 'Name', errorText: _nameError),
        ),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_photo != null)
          Center(
            child: RecipePhoto(
                // Gleiches Objekt, solange das Bild gleich bleibt.
                _preview?.photo == _photo
                    ? _preview
                    : _preview =
                        Recipe(id: '', sort: 0, name: '', photo: _photo),
                width: 240,
                height: 160),
          ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.photo_outlined),
              label: Text(_photo == null ? 'Bild wählen' : 'Bild ändern'),
              onPressed: _loading ? null : _pickPhoto,
            ),
            if (_photo != null)
              TextButton(
                  onPressed: () => setState(() => _photo = null),
                  child: const Text('Bild entfernen')),
          ],
        ),
        if (_photoError != null) Text(_photoError!, style: error),
        TextField(
          controller: _minutes,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
              labelText: 'Dauer', suffixText: 'min', errorText: _minutesError),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: ServingsStepper(
              value: _servings,
              onChanged: (v) => setState(() => _servings = v)),
        ),
        const Text('Kategorien'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in _choices(context.watch<AppState>().data))
              FilterChip(
                label: Text(c),
                selected: _categories
                    .any((x) => x.toLowerCase() == c.toLowerCase()),
                onSelected: (on) => setState(() => on
                    ? _categories.add(c)
                    : _categories.removeWhere(
                        (x) => x.toLowerCase() == c.toLowerCase())),
              ),
          ],
        ),
        TextField(
          controller: _category,
          maxLength: 40,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: 'Neue Kategorie',
            counterText: '',
            suffixIcon: IconButton(
              tooltip: 'Kategorie hinzufügen',
              icon: const Icon(Icons.add),
              onPressed: () => setState(_addCategory),
            ),
          ),
          onSubmitted: (_) => setState(_addCategory),
        ),
        TextField(
          controller: _ingredients,
          minLines: 5,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
              labelText: 'Zutaten, eine je Zeile',
              hintText: '500 g Mehl\n2 Eier\nSalz',
              alignLabelWithHint: true),
        ),
        TextField(
          controller: _steps,
          minLines: 5,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
              labelText: 'Zubereitung, ein Schritt je Zeile',
              alignLabelWithHint: true),
        ),
        TextField(
          controller: _note,
          minLines: 2,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
              labelText: 'Notizen',
              hintText: 'z. B. weniger Salz nehmen',
              alignLabelWithHint: true),
        ),
      ],
    );
  }

  Recipe? _preview;
}

/// Mahlzeit im Kochplan anlegen oder ändern: ein Rezept oder nur ein Name.
class MealEditor extends StatefulWidget {
  const MealEditor(
      {super.key, this.meal, required this.day, this.recipe, this.servings});

  final Meal? meal;

  /// Vorgewählter Tag, `null` = ohne Tag.
  final DateTime? day;

  /// Vorgaben für neue Mahlzeiten; [servings] geht auch [meal] vor.
  final Recipe? recipe;
  final int? servings;

  @override
  State<MealEditor> createState() => _MealEditorState();
}

class _MealEditorState extends State<MealEditor> {
  late final _old = widget.meal;
  late DateTime? _day = widget.day;
  late MealTime? _time = _old?.time;
  late String? _recipeId = _old?.recipeId ?? widget.recipe?.id;
  late int? _servings = widget.servings ?? _old?.servings;
  late final _name = TextEditingController(text: _old?.name);

  /// Zutaten sind da. Ein neues Gericht ohne Tag kommt aus dem Vorrat; andere
  /// Mengen als bisher sind dagegen womöglich nicht da.
  late bool _stocked = _old == null
      ? widget.day == null
      : _old.stocked &&
          (widget.servings == null ||
              widget.servings == (_old.servings ?? widget.recipe?.servings));
  String? _error;

  /// Nach der Wahl eines anderen Rezepts oder anderer Portionen.
  void _ingredientsChanged() {
    if (_old != null) _stocked = false;
  }

  /// So viele Rezepte schlägt das Formular höchstens vor.
  static const _suggestions = 30;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<bool> _save() async {
    final state = context.read<AppState>();
    final text = _name.text.trim();
    final recipe = state.data.recipe(_recipeId) ??
        // Name eines Rezepts ausgeschrieben, statt es anzutippen.
        state.data.recipes
            .where((r) => r.name.toLowerCase() == text.toLowerCase())
            .firstOrNull;
    if (recipe == null && text.isEmpty) {
      setState(() => _error = 'Bitte ein Rezept wählen oder etwas eingeben');
      return false;
    }
    final servings = _servings == recipe?.servings ? null : _servings;
    // Andere Zutaten oder Mengen müssen neu auf die Liste.
    final same = _old != null &&
        _old.recipeId == recipe?.id &&
        _old.servings == (recipe == null ? null : servings);
    final shopped = same && _old.shopped;
    await state.put(Meal(
      id: _old?.id ?? newId(),
      sort: _old?.sort ?? newSort(),
      day: _day,
      name: recipe?.name ?? text,
      recipeId: recipe?.id,
      time: _day == null ? null : _time,
      servings: recipe == null ? null : servings,
      shopped: shopped,
      // Ein ausgeschriebenes Rezept hatte noch keinen Schalter.
      stocked: _stocked && (_old == null || recipe?.id == _recipeId),
    ));
    return true;
  }

  Future<bool> _delete() async {
    await context.read<AppState>().delete(_old!);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final recipe = data.recipe(_recipeId);
    return EditorFrame(
      title: _old != null
          ? 'Mahlzeit'
          : _day == null
              ? 'Ohne Tag'
              : 'Mahlzeit planen',
      onSave: _save,
      onDelete: _old == null ? null : _delete,
      children: [
        PickerField(
          label: 'Tag',
          icon: Icons.event_outlined,
          value: _day == null
              ? 'Ohne Tag'
              : formatDayName(_day!),
          onTap: () async {
            final d = await pickDay(context, _day ?? today());
            if (d != null) setState(() => _day = d);
          },
          onClear: _day == null ? null : () => setState(() => _day = null),
        ),
        if (_day != null)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in MealTime.values)
                ChoiceChip(
                  label: Text(t.label),
                  selected: _time == t,
                  onSelected: (on) => setState(() => _time = on ? t : null),
                ),
            ],
          ),
        if (recipe != null) ...[
          Card(
            child: ListTile(
              leading: RecipePhoto(recipe, width: 56, height: 44),
              title: Text(recipe.name),
              trailing: IconButton(
                tooltip: 'Anderes Gericht',
                icon: const Icon(Icons.clear),
                onPressed: () => setState(() {
                  _recipeId = null;
                  _servings = null;
                  _ingredientsChanged();
                  _name.clear();
                }),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: ServingsStepper(
                value: _servings ?? recipe.servings,
                onChanged: (v) => setState(() {
                      _servings = v;
                      _ingredientsChanged();
                    })),
          ),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('Zutaten sind da'),
            subtitle: const Text('Kommt nicht in den Wocheneinkauf'),
            value: _stocked,
            onChanged: (v) => setState(() => _stocked = v),
          ),
        ] else ...[
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
                labelText: 'Gericht',
                hintText: data.recipes.isEmpty
                    ? 'z. B. Reste'
                    : 'Rezept suchen oder z. B. Reste',
                errorText: _error),
            onChanged: (_) => setState(() => _error = null),
          ),
          Column(
            children: [
              for (final r
                  in searchRecipes(data.recipes, _name.text)
                      .take(_suggestions))
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: RecipePhoto(r, width: 56, height: 44),
                  title: Text(r.name),
                  onTap: () => setState(() {
                    _recipeId = r.id;
                    _servings = null;
                    _error = null;
                  }),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Zutaten auswählen und auf eine Einkaufsliste setzen.
class ShoppingEditor extends StatefulWidget {
  const ShoppingEditor({super.key, required this.lines, this.meals = const []});

  final List<ShoppingLine> lines;

  /// Mahlzeiten, für die danach alles eingekauft wird.
  final List<Meal> meals;

  @override
  State<ShoppingEditor> createState() => _ShoppingEditorState();
}

class _ShoppingEditorState extends State<ShoppingEditor> {
  /// Zuletzt gewählte Liste, bis die App neu startet.
  static String? _lastList;

  String? _chosen;
  bool _missing = false;
  late final _on = {...widget.lines};

  /// Vorgabe: die zuletzt gewählte Liste, sonst eine mit Einkaufssymbol. Nur
  /// gemeinsame, sonst sähen nicht alle die Zutaten.
  static PlannerList? _default(List<PlannerList> all) {
    final lists = all.where((l) => l.audience == Audience.family).toList();
    bool shopping(PlannerList l) =>
        const {'basket', 'cart', 'bag', 'store', '🛒', '🛍️', '🏪'}
            .contains(l.icon);
    return lists.where((l) => l.id == _lastList).firstOrNull ??
        lists.where(shopping).firstOrNull ??
        (lists.length == 1 ? lists.single : null);
  }

  static List<PlannerList> _lists(AppData data) =>
      data.taskLists.where((l) => !l.offers).toList();

  PlannerList? _target(AppData data) =>
      _chosen == null
          ? _default(_lists(data))
          : _lists(data).where((l) => l.id == _chosen).firstOrNull;

  Future<bool> _save() async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final list = _target(state.data);
    if (list == null) {
      setState(() => _missing = true);
      return false;
    }
    final lines = widget.lines.where(_on.contains).toList();
    await state.update((d) {
      addToList(d, list.id, lines);
      // Der Kochplan ist gemeinsam: Was nur auf einer persönlichen Liste
      // steht, gilt für die anderen nicht als eingekauft.
      for (final m in list.audience == Audience.personal
          ? const <Meal>[]
          : widget.meals) {
        // Womöglich gerade woanders geändert oder gelöscht: Für ein anderes
        // Gericht ist noch nichts eingekauft.
        if (d.meal(m.id) case final now?
            when now.recipeId == m.recipeId && now.servings == m.servings) {
          d.put(now.withShopped());
        }
      }
    });
    _lastList = list.id;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(lines.length == 1
              ? '1 Zutat steht auf „${list.name}“'
              : '${lines.length} Zutaten stehen auf „${list.name}“')));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final target = _target(data);
    final several = widget.lines.expand((l) => l.recipes).toSet().length > 1;
    return EditorFrame(
      title: 'Einkaufen',
      saveLabel: 'Hinzufügen',
      onSave: _save,
      children: [
        const Text('Liste'),
        ListPicker(
          lists: _lists(data),
          selected: target?.id,
          missing: _missing,
          onChanged: (id) => setState(() => _chosen = id),
        ),
        const Text('Was schon da ist, abwählen:'),
        Column(
          children: [
            for (final l in widget.lines)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(l.text),
                subtitle: several ? Text(l.recipes.join(', ')) : null,
                value: _on.contains(l),
                onChanged: (v) =>
                    setState(() => v! ? _on.add(l) : _on.remove(l)),
              ),
          ],
        ),
      ],
    );
  }
}
