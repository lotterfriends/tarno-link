import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../ingredients.dart';
import '../models.dart';
import '../search.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/search_field.dart';
import 'cooking_editors.dart';
import 'recipe_screen.dart';
import 'search_screen.dart';

enum _Page { week, withoutDay, recipes }

/// Kochplan der Woche, Gerichte ohne Tag und Rezeptsammlung.
class CookingScreen extends StatefulWidget {
  const CookingScreen({super.key});

  @override
  State<CookingScreen> createState() => _CookingScreenState();
}

class _CookingScreenState extends State<CookingScreen> {
  var _page = _Page.week;
  bool _favorites = false;

  /// Gewählte Kategorien, klein geschrieben.
  final _categories = <String>{};
  DateTime _monday = mondayOf(today());
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Zutaten aller Gerichte der Woche, die noch bevorstehen, soweit sie
  /// weder zu Hause noch auf einer Liste sind.
  void _shopWeek(AppData data) {
    final meals = [
      for (var i = 0; i < 7; i++)
        if (addDays(_monday, i) case final day when !day.isBefore(today()))
          ...data.mealsOn(day).where((m) =>
              !m.shopped &&
              !m.stocked &&
              (data.recipe(m.recipeId)?.ingredients.isNotEmpty ?? false)),
    ];
    if (meals.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
            content: Text('In dieser Woche ist kein Rezept geplant, für das '
                'noch etwas auf die Liste muss.')));
      return;
    }
    showEditor(
        context,
        ShoppingEditor(
          lines: shoppingLines([
            for (final m in meals)
              if (data.recipe(m.recipeId) case final r?)
                (r, m.servings ?? r.servings),
          ]),
          meals: meals,
        ));
  }

  /// Gibt einem Gericht ohne Tag einen.
  Future<void> _assignDay(Meal meal, String name) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final day = await pickDay(context, today());
    // Womöglich inzwischen woanders geändert oder gelöscht.
    final now = state.data.meal(meal.id);
    if (day == null || now == null) return;
    await state.put(now.onDay(day));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
          SnackBar(content: Text('$name: ${formatDayName(day)}')));
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kochen'),
        actions: [
          const SearchButton(),
          if (_page == _Page.recipes)
            IconButton(
              tooltip: 'Rezept von einer Webseite übernehmen',
              icon: const Icon(Icons.add_link),
              onPressed: () => startRecipeImport(context),
            )
          else if (_page == _Page.week)
            IconButton(
              tooltip: 'Zutaten der Woche auf die Einkaufsliste',
              icon: const Icon(Icons.add_shopping_cart),
              onPressed: () => _shopWeek(data),
            ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: switch (_page) {
        _Page.week => null,
        _Page.withoutDay => AddButton(
            tooltip: 'Gericht ohne Tag hinzufügen',
            onPressed: () => showEditor(context, const MealEditor(day: null)),
          ),
        _Page.recipes => AddButton(
            tooltip: 'Neues Rezept',
            onPressed: () => showEditor(context, const RecipeEditor()),
          ),
      },
      body: Narrow(
        child: ListView(
          // Beim Wechsel wieder oben anfangen.
          key: ValueKey(_page),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
          children: [
            SegmentedButton<_Page>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _Page.week, label: Text('Kochplan')),
                ButtonSegment(value: _Page.withoutDay, label: Text('Ohne Tag')),
                ButtonSegment(value: _Page.recipes, label: Text('Rezepte')),
              ],
              selected: {_page},
              onSelectionChanged: (v) => setState(() => _page = v.single),
            ),
            const SizedBox(height: 8),
            ...switch (_page) {
              _Page.week => _week(context, data),
              _Page.withoutDay => _withoutDay(context, data),
              _Page.recipes => _collection(context, data),
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _withoutDay(BuildContext context, AppData data) => [
        if (data.mealsWithoutDay.isEmpty)
          const EmptyHint(
            icon: Icons.kitchen_outlined,
            text: 'Hier sammelst du Gerichte, für die alles da ist und die '
                'noch keinen Tag haben.',
          ),
        for (final m in data.mealsWithoutDay)
          Padding(
            key: ValueKey(m.id),
            padding: const EdgeInsets.only(bottom: rowGap),
            child: _mealCard(context, m, data),
          ),
      ];

  List<Widget> _week(BuildContext context, AppData data) => [
        Row(
          children: [
            const SizedBox(width: 4),
            Expanded(
              child: Text(formatWeek(_monday),
                  style: Theme.of(context).textTheme.titleLarge),
            ),
            if (_monday != mondayOf(today()))
              TextButton(
                  onPressed: () =>
                      setState(() => _monday = mondayOf(today())),
                  child: const Text('Heute')),
            IconButton(
                tooltip: 'Vorige Woche',
                icon: const Icon(Icons.chevron_left),
                onPressed: () =>
                    setState(() => _monday = addDays(_monday, -7))),
            IconButton(
                tooltip: 'Nächste Woche',
                icon: const Icon(Icons.chevron_right),
                onPressed: () =>
                    setState(() => _monday = addDays(_monday, 7))),
          ],
        ),
        for (var i = 0; i < 7; i++) ..._day(context, addDays(_monday, i), data),
      ];

  List<Widget> _day(BuildContext context, DateTime day, AppData data) {
    final scheme = Theme.of(context).colorScheme;
    return [
      Padding(
        padding: const EdgeInsets.only(left: 4, top: 4),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(formatDayName(day),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: day.isBefore(today())
                            ? scheme.onSurfaceVariant
                            : scheme.primary)),
              ),
            ),
            IconButton(
              tooltip: '${formatDayName(day)} etwas planen',
              icon: const Icon(Icons.add),
              onPressed: () => showEditor(context, MealEditor(day: day)),
            ),
          ],
        ),
      ),
      for (final m in data.mealsOn(day))
        Padding(
          key: ValueKey(m.id),
          padding: const EdgeInsets.only(bottom: rowGap),
          child: _mealCard(context, m, data),
        ),
    ];
  }

  Widget _mealCard(BuildContext context, Meal m, AppData data) {
    final recipe = data.recipe(m.recipeId);
    final name = recipe?.name ?? m.name;
    final servings = m.servings ?? recipe?.servings;
    void edit() => showEditor(context, MealEditor(meal: m, day: m.day));
    final details = [
      ?m.time?.label,
      if (recipe != null)
        servings == 1 ? '1 Portion' : '$servings Portionen',
      if (m.shopped)
        'auf der Einkaufsliste'
      else if (m.stocked && recipe != null)
        'Zutaten sind da',
    ].join(' · ');
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        leading: RecipePhoto(recipe, width: 56, height: 44),
        title: Text(name),
        subtitle: details.isEmpty ? null : Text(details),
        trailing: recipe == null && m.day != null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (m.day == null)
                    IconButton(
                      tooltip: '$name einem Tag zuordnen',
                      icon: const Icon(Icons.event_outlined),
                      onPressed: () => _assignDay(m, name),
                    ),
                  if (recipe != null)
                    IconButton(
                      tooltip: '$name umplanen',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: edit,
                    ),
                ],
              ),
        onTap: recipe == null
            ? edit
            : () => openRecipe(context, recipe.id, mealId: m.id),
      ),
    );
  }

  List<Widget> _collection(BuildContext context, AppData data) {
    final recipes = data.recipes;
    if (recipes.isEmpty) {
      return [
        EmptyHint(
          icon: Icons.menu_book_outlined,
          text: 'Noch keine Rezepte. Schreib eins auf oder übernimm es per '
              'Link von einer Webseite.',
          action: FilledButton.tonalIcon(
            icon: const Icon(Icons.add_link),
            label: const Text('Von einer Webseite übernehmen'),
            onPressed: () => startRecipeImport(context),
          ),
        ),
      ];
    }
    final categories = data.recipeCategories;
    // Eine Kategorie verschwindet mit ihrem letzten Rezept.
    final chosen =
        categories.where((c) => _categories.contains(c.toLowerCase())).toList();
    final found = [
      for (final r in searchRecipes(recipes, _search.text))
        if ((!_favorites || data.isFavorite(r)) &&
            chosen.every(r.inCategory))
          r,
    ];
    return [
      SearchField(
        controller: _search,
        hint: 'Name oder Zutat suchen',
        onChanged: () => setState(() {}),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          FilterChip(
            avatar:
                Icon(_favorites ? Icons.favorite : Icons.favorite_border),
            showCheckmark: false,
            label: const Text('Lieblingsrezepte'),
            selected: _favorites,
            onSelected: (on) => setState(() => _favorites = on),
          ),
          for (final c in categories)
            FilterChip(
              showCheckmark: false,
              label: Text(c),
              selected: chosen.contains(c),
              onSelected: (on) => setState(() => on
                  ? _categories.add(c.toLowerCase())
                  : _categories.remove(c.toLowerCase())),
            ),
        ]),
      ),
      if (found.isEmpty)
        _favorites && !recipes.any(data.isFavorite)
            ? const EmptyHint(
                icon: Icons.favorite_border,
                text: 'Noch keine Lieblingsrezepte. Tippe bei einem Rezept '
                    'auf das Herz.')
            : const EmptyHint(
                icon: Icons.search_off, text: 'Kein Rezept gefunden.'),
      for (final r in found)
        Padding(
          key: ValueKey(r.id),
          padding: const EdgeInsets.only(bottom: rowGap),
          child: Card(
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              leading: RecipePhoto(r, width: 84, height: 56),
              title: Text(r.name),
              subtitle: switch (recipeDetails(r)) {
                '' => null,
                final details => Text(details),
              },
              trailing: FavoriteButton(r),
              onTap: () => openRecipe(context, r.id),
            ),
          ),
        ),
    ];
  }
}
