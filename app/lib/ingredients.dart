import 'models.dart';

/// Einheit einer Zutat. [factor] rechnet in die Grundeinheit [base] um.
class Unit {
  const Unit(this.one, {String? many, this.base, this.factor = 1})
      : many = many ?? one;

  final String one;
  final String many;
  final String? base;
  final double factor;
}

const _g = Unit('g', base: 'g');
const _kg = Unit('kg', base: 'g', factor: 1000);
const _ml = Unit('ml', base: 'ml');
const _l = Unit('l', base: 'ml', factor: 1000);
const _el = Unit('EL');
const _tl = Unit('TL');
const _pack = Unit('Pck.');

/// Schreibweise (klein, ohne Punkt am Ende) → Einheit.
const _units = <String, Unit>{
  'g': _g,
  'gr': _g,
  'gramm': _g,
  'mg': Unit('mg', base: 'g', factor: .001),
  'kg': _kg,
  'kilo': _kg,
  'kilogramm': _kg,
  'ml': _ml,
  'milliliter': _ml,
  'cl': Unit('cl', base: 'ml', factor: 10),
  'dl': Unit('dl', base: 'ml', factor: 100),
  'l': _l,
  'liter': _l,
  'el': _el,
  'esslöffel': _el,
  'tl': _tl,
  'teelöffel': _tl,
  'pck': _pack,
  'pkg': _pack,
  'pkt': _pack,
  'packung': _pack,
  'packungen': _pack,
  'päckchen': _pack,
  'prise': _prise,
  'prisen': _prise,
  'msp': Unit('Msp.'),
  'messerspitze': Unit('Msp.'),
  'bund': Unit('Bund'),
  'dose': _dose,
  'dosen': _dose,
  'glas': _glas,
  'gläser': _glas,
  'becher': Unit('Becher'),
  'flasche': _flasche,
  'flaschen': _flasche,
  'tasse': _tasse,
  'tassen': _tasse,
  'würfel': Unit('Würfel'),
  'stück': Unit('Stück'),
  'stk': Unit('Stück'),
  'scheibe': _scheibe,
  'scheiben': _scheibe,
  'zehe': _zehe,
  'zehen': _zehe,
  'zweig': _zweig,
  'zweige': _zweig,
  'stange': _stange,
  'stangen': _stange,
  'blatt': _blatt,
  'blätter': _blatt,
  'handvoll': Unit('Handvoll'),
};
const _prise = Unit('Prise', many: 'Prisen');
const _dose = Unit('Dose', many: 'Dosen');
const _glas = Unit('Glas', many: 'Gläser');
const _flasche = Unit('Flasche', many: 'Flaschen');
const _tasse = Unit('Tasse', many: 'Tassen');
const _scheibe = Unit('Scheibe', many: 'Scheiben');
const _zehe = Unit('Zehe', many: 'Zehen');
const _zweig = Unit('Zweig', many: 'Zweige');
const _stange = Unit('Stange', many: 'Stangen');
const _blatt = Unit('Blatt', many: 'Blätter');

const _fractions = {
  '½': 1 / 2,
  '¼': 1 / 4,
  '¾': 3 / 4,
  '⅓': 1 / 3,
  '⅔': 2 / 3,
  '⅛': 1 / 8,
};

const _number = r'(?:\d+\s+\d+/\d+|\d+/\d+|[1-9]\d{0,2}(?:\.\d{3})+(?!\d)'
    r'|\d+(?:[.,]\d+)?(?:\s?[½¼¾⅓⅔⅛])?|[½¼¾⅓⅔⅛])';
final _line = RegExp(
    '^((?:ca\\.?|etwa)\\s+)?($_number)(?:\\s*(?:-|–|bis)\\s*($_number))?'
    r'(\s*)(.+)$',
    caseSensitive: false);
final _word = RegExp(r'^([a-zäöüß]+)\.?(?:\s+|$)', caseSensitive: false);

double _parse(String s) {
  var sum = 0.0;
  for (final MapEntry(key: sign, :value) in _fractions.entries) {
    if (s.contains(sign)) {
      sum += value;
      s = s.replaceAll(sign, ' ');
    }
  }
  for (final part in s.trim().split(RegExp(r'\s+'))) {
    if (part.isEmpty) continue;
    if (part.split('/') case [final a, final b]) {
      sum += double.parse(b) == 0 ? 0 : double.parse(a) / double.parse(b);
    } else if (RegExp(r'^[1-9]\d{0,2}(\.\d{3})+$').hasMatch(part)) {
      // „1.000 g“: Punkt trennt Tausender.
      sum += double.parse(part.replaceAll('.', ''));
    } else {
      sum += double.parse(part.replaceAll(',', '.'));
    }
  }
  return sum;
}

String _format(double v) {
  final digits = v >= 100 ? 0 : v >= 10 ? 1 : 2;
  var s = v.toStringAsFixed(digits);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  // Winzige Mengen nicht auf 0 runden.
  if (s == '0' && v > 0) s = v.toStringAsPrecision(1);
  return s.replaceAll('.', ',');
}

/// Eine Zutat mit gelesener Menge. Ohne erkennbare Menge ist alles [name].
class Ingredient {
  const Ingredient._(this.name,
      {this.prefix = '', this.from, this.to, this.unit});

  factory Ingredient.parse(String text) {
    text = text.trim();
    final m = _line.firstMatch(text);
    if (m == null) return Ingredient._(text);
    var rest = m[5]!;
    Unit? unit;
    if (_word.firstMatch(rest) case final word?
        // „3 Dosen“ allein: Die Einheit ist die Zutat.
        when word.end < rest.length) {
      unit = _units[word[1]!.toLowerCase()];
      if (unit != null) rest = rest.substring(word.end).trim();
    }
    // „3er-Pack“, „100% Kakao“, „5-Korn-Brot“
    if (unit == null && m[4]!.isEmpty) return Ingredient._(text);
    return Ingredient._(rest,
        prefix: m[1] ?? '',
        from: _parse(m[2]!),
        to: m[3] == null ? null : _parse(m[3]!),
        unit: unit);
  }

  final String name;

  /// „ca. “
  final String prefix;
  final double? from;

  /// Ende einer Spanne („2–3 Zehen“).
  final double? to;
  final Unit? unit;

  Ingredient times(double factor) => from == null
      ? this
      : Ingredient._(name,
          prefix: prefix,
          from: from! * factor,
          to: to == null ? null : to! * factor,
          unit: unit);

  /// Summe zweier Mengen derselben Zutat, `null` = nicht dieselbe Zutat oder
  /// nicht zu addieren.
  Ingredient? plus(Ingredient o) {
    if (name.toLowerCase() != o.name.toLowerCase()) return null;
    if (from == null && o.from == null) return this;
    if (from == null || o.from == null) return null;
    var factor = 1.0;
    if (unit != o.unit) {
      if (unit?.base == null || unit!.base != o.unit?.base) return null;
      factor = o.unit!.factor / unit!.factor;
    }
    return Ingredient._(name,
        prefix: prefix.isEmpty ? o.prefix : prefix,
        from: from! + o.from! * factor,
        to: to == null && o.to == null
            ? null
            : (to ?? from!) + (o.to ?? o.from!) * factor,
        unit: unit);
  }

  @override
  String toString() {
    if (from == null) return name;
    return [
      '$prefix${_format(from!)}${to == null ? '' : '–${_format(to!)}'}',
      if (unit != null) (to ?? from!) > 1 ? unit!.many : unit!.one,
      name,
    ].join(' ');
  }
}

bool isHeading(String line) => line.trim().endsWith(':');

/// Zeile einer Zutat, umgerechnet. Unverändert bleibt sie wie eingegeben.
String scaleIngredient(String line, double factor) =>
    factor == 1 || isHeading(line)
        ? line
        : Ingredient.parse(line).times(factor).toString();

/// Etwas, das eingekauft werden soll, und die Rezepte, die es brauchen.
class ShoppingLine {
  ShoppingLine(this.ingredient, this.text, Set<String> recipes)
      : recipes = {...recipes};

  Ingredient ingredient;
  String text;
  final Set<String> recipes;
}

/// Fasst die Zutaten mehrerer Gerichte zusammen.
List<ShoppingLine> shoppingLines(Iterable<(Recipe, int servings)> dishes) {
  final out = <ShoppingLine>[];
  for (final (recipe, servings) in dishes) {
    for (final line in recipe.ingredients) {
      if (isHeading(line)) continue;
      final factor = servings / recipe.servings;
      final ingredient = Ingredient.parse(line).times(factor);
      final same = out.indexWhere((o) => o.ingredient.plus(ingredient) != null);
      if (same < 0) {
        out.add(ShoppingLine(
            ingredient, scaleIngredient(line, factor), {recipe.name}));
      } else {
        final sum = out[same].ingredient.plus(ingredient)!;
        out[same]
          ..ingredient = sum
          ..text = sum.toString()
          ..recipes.add(recipe.name);
      }
    }
  }
  return out;
}

/// Setzt [lines] auf die Liste [listId]. Steht dieselbe Zutat dort schon
/// offen, wächst deren Menge, statt dass sie doppelt erscheint. Nicht bei
/// wiederholten Einträgen: Die größere Menge käme sonst jedes Mal wieder.
void addToList(AppData d, String listId, Iterable<ShoppingLine> lines) {
  var sort = newSort();
  for (final line in lines) {
    ListItem? same;
    Ingredient? sum;
    for (final i in d
        .itemsOf(listId)
        .where((i) => !i.done && i.repeat == null)) {
      sum = Ingredient.parse(i.text).plus(line.ingredient);
      if (sum != null) {
        same = i;
        break;
      }
    }
    if (same != null) {
      if (sum!.from != null) d.put(same.withText(sum.toString()));
    } else {
      d.put(ListItem(
        id: newId(),
        // Fortlaufend, damit die Reihenfolge des Rezepts bleibt.
        sort: sort++,
        listId: listId,
        text: line.text,
        note: 'Für ${line.recipes.join(', ')}',
      ));
    }
  }
}
