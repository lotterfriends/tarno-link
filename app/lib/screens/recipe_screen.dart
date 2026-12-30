import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../ingredients.dart';
import '../models.dart';
import '../recipe_pdf.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/save_pdf.dart';
import 'cooking_editors.dart';

Future<void> openRecipe(BuildContext context, String id, {String? mealId}) =>
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => RecipeScreen(recipeId: id, mealId: mealId)));

/// Ein Rezept zum Kochen, umgerechnet auf die gewünschten Portionen.
class RecipeScreen extends StatefulWidget {
  const RecipeScreen({super.key, required this.recipeId, this.mealId});

  final String recipeId;

  /// Geöffnet aus dem Kochplan: Es gelten dessen Portionen.
  final String? mealId;

  @override
  State<RecipeScreen> createState() => _RecipeScreenState();
}

class _RecipeScreenState extends State<RecipeScreen> {
  int? _servings;
  bool _exporting = false;

  void _copySource(String source) {
    Clipboard.setData(ClipboardData(text: source));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Link kopiert')));
  }

  Future<void> _export(Recipe recipe, int servings) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _exporting = true);
    String? message;
    try {
      final bytes = await recipePdf(recipe, servings: servings);
      if (await savePdf([recipe.name], bytes)) message = 'PDF gespeichert';
    } catch (e) {
      debugPrint('PDF nicht gespeichert: $e');
      message = 'Das PDF konnte nicht gespeichert werden.';
    }
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
    if (mounted) setState(() => _exporting = false);
  }

  Future<void> _shop(Recipe recipe, int servings, Meal? meal) async {
    if (meal != null &&
        meal.shopped &&
        !await confirmDelete(context,
            title: 'Noch einmal hinzufügen?',
            text: 'Die Zutaten für dieses Gericht stehen schon auf der '
                'Einkaufsliste. Die Mengen würden sich verdoppeln.',
            action: 'Hinzufügen')) {
      return;
    }
    if (!mounted) return;
    await showEditor(
        context,
        ShoppingEditor(
            lines: shoppingLines([(recipe, servings)]), meals: [?meal]));
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final recipe = data.recipe(widget.recipeId);
    // Beides kann auf einem anderen Gerät passiert sein.
    final on = data.isOn(AppModule.cooking);
    if (recipe == null || !on) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
            child: EmptyHint(
                icon: on ? Icons.delete_outline : Icons.visibility_off_outlined,
                text: on
                    ? 'Dieses Rezept gibt es nicht mehr.'
                    : '„Kochen“ ist ausgeschaltet.')),
      );
    }
    final meal = data.meal(widget.mealId);
    final servings = _servings ?? meal?.servings ?? recipe.servings;
    final factor = servings / recipe.servings;
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    final steps = [
      for (final s in recipe.steps.split('\n'))
        if (s.trim().isNotEmpty) s.trim(),
    ];
    var number = 0;
    return Scaffold(
      appBar: AppBar(
        actions: [
          FavoriteButton(recipe),
          IconButton(
            tooltip: 'Als PDF exportieren',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: _exporting ? null : () => _export(recipe, servings),
          ),
          IconButton(
            tooltip: 'Rezept bearbeiten',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => showEditor(context, RecipeEditor(recipe: recipe)),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Narrow(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          children: [
            if (recipe.photo != null)
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: AspectRatio(
                    aspectRatio: 3 / 2,
                    child: RecipePhoto(recipe,
                        width: double.infinity, height: double.infinity),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Semantics(
              header: true,
              child: Text(recipe.name,
                  style: theme.textTheme.headlineMedium
                      ?.copyWith(color: theme.colorScheme.primary)),
            ),
            if (recipeDetails(recipe) case final details
                when details.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(details, style: muted),
              ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.event_outlined),
                  label: const Text('Einplanen'),
                  onPressed: () => showEditor(
                      context,
                      MealEditor(
                          // Ein Gericht ohne Tag bekommt einen, statt ein
                          // zweites Mal im Plan zu stehen.
                          meal: meal?.day == null ? meal : null,
                          day: today(),
                          recipe: recipe,
                          servings: servings)),
                ),
                if (recipe.ingredients.isNotEmpty)
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.add_shopping_cart),
                    label: const Text('Auf die Einkaufsliste'),
                    onPressed: () => _shop(recipe, servings, meal),
                  ),
              ],
            ),
            if (recipe.ingredients.isNotEmpty) ...[
              const SectionTitle('Zutaten'),
              Align(
                alignment: Alignment.centerLeft,
                child: ServingsStepper(
                    value: servings,
                    onChanged: (v) => setState(() => _servings = v)),
              ),
              for (final i in recipe.ingredients)
                Padding(
                  padding: EdgeInsets.fromLTRB(4, isHeading(i) ? 12 : 4, 4, 4),
                  child: Text(scaleIngredient(i, factor),
                      style: isHeading(i)
                          ? theme.textTheme.titleSmall
                          : theme.textTheme.bodyLarge),
                ),
            ],
            if (steps.isNotEmpty) const SectionTitle('Zubereitung'),
            for (final s in steps)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                child: isHeading(s)
                    ? Text(s, style: theme.textTheme.titleSmall)
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (steps.length > 1)
                            ConstrainedBox(
                              constraints: const BoxConstraints(minWidth: 32),
                              child: Text('${++number}.',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                      color: theme.colorScheme.primary)),
                            ),
                          Expanded(
                              child:
                                  Text(s, style: theme.textTheme.bodyLarge)),
                        ],
                      ),
              ),
            if (recipe.note.isNotEmpty) ...[
              const SectionTitle('Notizen'),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                child: Text(recipe.note, style: theme.textTheme.bodyLarge),
              ),
            ],
            if (recipe.source case final source?)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: const Icon(Icons.link),
                  title: Text(Uri.tryParse(source)?.host ?? source),
                  subtitle: const Text('Tippen, um den Link zu kopieren'),
                  onTap: () => _copySource(source),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Herz, das ein Rezept für alle zum Lieblingsrezept macht.
class FavoriteButton extends StatelessWidget {
  const FavoriteButton(this.recipe, {super.key});

  final Recipe recipe;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final on = state.data.isFavorite(recipe);
    return IconButton(
      tooltip: on
          ? '${recipe.name} ist ein Lieblingsrezept, entfernen'
          : '${recipe.name} als Lieblingsrezept merken',
      isSelected: on,
      icon: const Icon(Icons.favorite_border),
      selectedIcon: Icon(Icons.favorite,
          color: Theme.of(context).colorScheme.primary),
      onPressed: () => state.update((d) => d.setFavorite(recipe.id, !on)),
    );
  }
}
