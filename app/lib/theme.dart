import 'package:material_ui/material_ui.dart';

import 'calendar.dart';
import 'click_cursor.dart';
import 'models.dart';

/// Abstand zwischen Karten, die eine Liste bilden.
const rowGap = 2.0;

final cardRadius = BorderRadius.circular(6);

/// Dunkel fast schwarz mit grauen Karten, hell das Gegenstück dazu; Titel,
/// Symbole und Knöpfe in Blauviolett.
ColorScheme _scheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final accent = dark ? const Color(0xFF788CDE) : const Color(0xFF4A5DB0);
  final background = dark ? const Color(0xFF080808) : const Color(0xFFEFF0F6);
  final card = dark ? const Color(0xFF212121) : Colors.white;
  final raised = dark ? const Color(0xFF2C2C2C) : Colors.white;
  return ColorScheme.fromSeed(seedColor: accent, brightness: brightness)
      .copyWith(
    primary: accent,
    onPrimary: dark ? Colors.black : Colors.white,
    secondaryContainer:
        dark ? const Color(0xFF333B60) : const Color(0xFFD9DEF6),
    onSecondaryContainer:
        dark ? const Color(0xFFDDE2FA) : const Color(0xFF1F2B62),
    error: dark ? const Color(0xFFFF5252) : const Color(0xFFC4282D),
    onError: dark ? Colors.black : Colors.white,
    surface: background,
    surfaceContainerLowest: background,
    surfaceContainerLow: card,
    surfaceContainer: dark ? const Color(0xFF151515) : Colors.white,
    surfaceContainerHigh: raised,
    surfaceContainerHighest:
        dark ? const Color(0xFF363636) : const Color(0xFFE2E4EE),
    onSurface: dark ? const Color(0xFFE8E8E8) : const Color(0xFF1F1F24),
    onSurfaceVariant: dark ? const Color(0xFF9E9E9E) : const Color(0xFF5C5E69),
    outline: dark ? const Color(0xFF919191) : const Color(0xFF747684),
    outlineVariant: dark ? const Color(0xFF3A3A3A) : const Color(0xFFD0D2DE),
    surfaceTint: Colors.transparent,
  );
}

ThemeData appTheme(Brightness brightness) {
  final scheme = _scheme(brightness);
  final base = ThemeData(colorScheme: scheme);
  return withClickCursors(base.copyWith(
    appBarTheme: AppBarThemeData(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.primary,
      scrolledUnderElevation: 0,
      titleTextStyle: base.textTheme.headlineSmall?.copyWith(
          color: scheme.primary, fontSize: 24, fontWeight: FontWeight.w500),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: UnderlineInputBorder(borderRadius: cardRadius),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: cardRadius),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: const CircleBorder(),
      side: BorderSide(color: scheme.outline, width: 1.5),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      shape: const CircleBorder(),
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
  ));
}

/// Farben der Personen: Name, hell, dunkel. Reihenfolge nicht ändern, der
/// Platz in der Liste steht in den Daten.
const personColors = <(String, Color, Color)>[
  ('Orange', Color(0xFFC25E00), Color(0xFFFFB77C)),
  ('Grün', Color(0xFF2E7D4F), Color(0xFF86D6A3)),
  ('Lila', Color(0xFF7B4BB3), Color(0xFFD3B5FF)),
  ('Rot', Color(0xFFBF3B4A), Color(0xFFFFB2B7)),
  ('Türkis', Color(0xFF007C85), Color(0xFF6FD6DF)),
  ('Pink', Color(0xFFB0397E), Color(0xFFFFAFD6)),
  ('Oliv', Color(0xFF6B7300), Color(0xFFCFD45E)),
  ('Braun', Color(0xFF85573A), Color(0xFFE8BD9F)),
];

Color paletteColor(BuildContext context, int index) {
  final c = personColors[index % personColors.length];
  return Theme.of(context).brightness == Brightness.dark ? c.$3 : c.$2;
}

/// Platz von [person] in der Palette. Bei Mitgliedern ohne gewählte Farbe
/// ergibt er sich aus der Reihenfolge: ab der Mitte der Palette, weil Kinder
/// vorn beginnen.
int personColorIndex(AppData data, Person person) => switch (person) {
      Child(:final color) => color,
      Member(:final color?) => color,
      Member(:final id) => (personColors.length ~/ 2 +
              data.members.indexWhere((m) => m.id == id)) %
          personColors.length,
    };

Color personColor(BuildContext context, AppData data, Person person) =>
    paletteColor(context, personColorIndex(data, person));

/// Farbe eines Kalendereintrags: die des ersten Kindes, sonst des ersten
/// Beteiligten, sonst die der App.
Color entryColor(BuildContext context, CalendarEntry e, AppData data) {
  final people = e.people(data);
  final person = people.whereType<Child>().firstOrNull ?? people.firstOrNull;
  return person == null
      ? Theme.of(context).colorScheme.primary
      : personColor(context, data, person);
}
