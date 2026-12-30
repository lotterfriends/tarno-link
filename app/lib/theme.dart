import 'package:material_ui/material_ui.dart';

import 'calendar.dart';
import 'click_cursor.dart';
import 'models.dart';

/// Abstand zwischen Karten, die eine Liste bilden.
const rowGap = 2.0;

final cardRadius = BorderRadius.circular(6);

/// Akzentfarben zur Auswahl (0xRRGGBB); ohne Auswahl ist es Blauviolett.
const accentColors = <(String, int)>[
  ('Blau', 0x3D9BE9),
  ('Türkis', 0x26A6A6),
  ('Grün', 0x4CAF6A),
  ('Gelb', 0xE0B02E),
  ('Orange', 0xF0883E),
  ('Rot', 0xE5575F),
  ('Pink', 0xE467A8),
  ('Lila', 0xA678E2),
  ('Grau', 0x9AA0AC),
];

/// [accent] so aufgehellt oder abgedunkelt, dass Text und Symbole darin auf
/// Hintergrund und Karten lesbar sind, ebenso Beschriftungen auf Knöpfen.
Color accentColor(Brightness brightness, int? accent) {
  final dark = brightness == Brightness.dark;
  if (accent == null) {
    return dark ? const Color(0xFF788CDE) : const Color(0xFF4A5DB0);
  }
  var hsl = HSLColor.fromColor(Color(0xFF000000 | accent));
  // Leuchtdichte, ab der der Kontrast 4,5 : 1 erreicht: dunkel zu den Karten
  // (#212121), hell zum Hintergrund (#EFF0F6).
  bool readable(Color c) {
    final l = c.computeLuminance();
    return dark ? l >= 0.244 : l <= 0.148;
  }

  while (!readable(hsl.toColor())) {
    hsl = hsl.withLightness(
        (hsl.lightness + (dark ? 0.01 : -0.01)).clamp(0.0, 1.0));
  }
  return hsl.toColor();
}

/// Dunkel fast schwarz mit grauen Karten, hell das Gegenstück dazu; Titel,
/// Symbole und Knöpfe in der Akzentfarbe [chosen].
ColorScheme _scheme(Brightness brightness, int? chosen) {
  final dark = brightness == Brightness.dark;
  final accent = accentColor(brightness, chosen);
  final hsl = HSLColor.fromColor(accent);
  // Flächen und Schrift im selben Ton, etwa für ausgewählte Reiter.
  Color tone(int usual, double saturation, double lightness) => chosen == null
      ? Color(usual)
      : hsl
          .withSaturation(hsl.saturation * saturation)
          .withLightness(lightness)
          .toColor();
  final background = dark ? const Color(0xFF080808) : const Color(0xFFEFF0F6);
  final card = dark ? const Color(0xFF212121) : Colors.white;
  final raised = dark ? const Color(0xFF2C2C2C) : Colors.white;
  return ColorScheme.fromSeed(seedColor: accent, brightness: brightness)
      .copyWith(
    primary: accent,
    onPrimary: dark ? Colors.black : Colors.white,
    secondaryContainer:
        dark ? tone(0xFF333B60, 0.5, 0.26) : tone(0xFFD9DEF6, 0.8, 0.89),
    onSecondaryContainer:
        dark ? tone(0xFFDDE2FA, 0.9, 0.92) : tone(0xFF1F2B62, 0.9, 0.2),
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

/// [accent] ist die gewählte Akzentfarbe (0xRRGGBB), `null` die übliche.
ThemeData appTheme(Brightness brightness, [int? accent]) {
  final scheme = _scheme(brightness, accent);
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
