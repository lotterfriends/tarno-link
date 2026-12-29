import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../ingredients.dart';
import '../models.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import 'cooking_editors.dart';
import 'recipe_screen.dart';

/// Kochplan der Woche und Rezeptsammlung.
class CookingScreen extends StatefulWidget {
  const CookingScreen({super.key});

  @override
  State<CookingScreen> createState() => _CookingScreenState();
}

class _CookingScreenState extends State<CookingScreen> {
  bool _recipes = false;
  DateTime _monday = mondayOf(today());
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Zutaten aller Gerichte der Woche, die noch bevorstehen und noch auf
  /// keiner Liste sind.
  void _shopWeek(AppData data) {
    final meals = [
      for (var i = 0; i < 7; i++)
        if (addDays(_monday, i) case final day when !day.isBefore(today()))
          ...data.mealsOn(day).where((m) =>
              !m.shopped &&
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

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kochen'),
        actions: [
          if (_recipes)
            IconButton(
              tooltip: 'Rezept von einer Webseite übernehmen',
              icon: const Icon(Icons.add_link),
              onPressed: () => startRecipeImport(context),
            )
          else
            IconButton(
              tooltip: 'Zutaten der Woche auf die Einkaufsliste',
              icon: const Icon(Icons.add_shopping_cart),
              onPressed: () => _shopWeek(data),
            ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: !_recipes
          ? null
          : AddButton(
              tooltip: 'Neues Rezept',
              onPressed: () => showEditor(context, const RecipeEditor()),
            ),
      body: Narrow(
        child: ListView(
          // Beim Wechsel wieder oben anfangen.
          key: ValueKey(_recipes),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Kochplan')),
                ButtonSegment(value: true, label: Text('Rezepte')),
              ],
              selected: {_recipes},
              onSelectionChanged: (v) => setState(() => _recipes = v.single),
            ),
            const SizedBox(height: 8),
            ...(_recipes ? _collection(context, data) : _week(context, data)),
          ],
        ),
      ),
    );
  }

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
    final servings = m.servings ?? recipe?.servings;
    void edit() => showEditor(context, MealEditor(meal: m, day: m.day));
    final details = [
      ?m.time?.label,
      if (recipe != null)
        servings == 1 ? '1 Portion' : '$servings Portionen',
      if (m.shopped) 'auf der Einkaufsliste',
    ].join(' · ');
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        leading: RecipePhoto(recipe, width: 56, height: 44),
        title: Text(recipe?.name ?? m.name),
        subtitle: details.isEmpty ? null : Text(details),
        trailing: recipe == null
            ? null
            : IconButton(
                tooltip: '${recipe.name} umplanen',
                icon: const Icon(Icons.edit_outlined),
                onPressed: edit,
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
    final found = searchRecipes(recipes, _search.text);
    return [
      TextField(
        controller: _search,
        decoration: InputDecoration(
          hintText: 'Name oder Zutat suchen',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Suche leeren',
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(_search.clear)),
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      if (found.isEmpty)
        const EmptyHint(icon: Icons.search_off, text: 'Kein Rezept gefunden.'),
      for (final r in found)
        Padding(
          key: ValueKey(r.id),
          padding: const EdgeInsets.only(bottom: rowGap),
          child: Card(
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              leading: RecipePhoto(r, width: 84, height: 56),
              title: Text(r.name),
              subtitle:
                  r.minutes == null ? null : Text(formatMinutes(r.minutes!)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openRecipe(context, r.id),
            ),
          ),
        ),
    ];
  }
}

/// Rezepte, in denen jedes Wort von [query] vorkommt.
List<Recipe> searchRecipes(List<Recipe> recipes, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+'));
  return recipes.where((r) {
    final text = [r.name, ...r.ingredients].join('\n').toLowerCase();
    return words.every(text.contains);
  }).toList();
}
