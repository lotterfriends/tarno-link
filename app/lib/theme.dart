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

/// Farben der Kinder: Name, hell, dunkel. Reihenfolge nicht ändern, der
/// Platz in der Liste steht in den Daten.
const childColors = <(String, Color, Color)>[
  ('Orange', Color(0xFFC25E00), Color(0xFFFFB77C)),
  ('Grün', Color(0xFF2E7D4F), Color(0xFF86D6A3)),
  ('Lila', Color(0xFF7B4BB3), Color(0xFFD3B5FF)),
  ('Rot', Color(0xFFBF3B4A), Color(0xFFFFB2B7)),
  ('Türkis', Color(0xFF007C85), Color(0xFF6FD6DF)),
  ('Pink', Color(0xFFB0397E), Color(0xFFFFAFD6)),
  ('Oliv', Color(0xFF6B7300), Color(0xFFCFD45E)),
  ('Braun', Color(0xFF85573A), Color(0xFFE8BD9F)),
];

Color childColor(BuildContext context, int index) {
  final c = childColors[index % childColors.length];
  return Theme.of(context).brightness == Brightness.dark ? c.$3 : c.$2;
}

/// Farbe eines Mitglieds. Sie steht nicht in den Daten, sondern ergibt sich
/// aus der Reihenfolge: ab der Mitte der Palette, weil Kinder vorn beginnen.
Color memberColor(BuildContext context, AppData data, String id) {
  final at = data.members.indexWhere((m) => m.id == id);
  return childColor(context, childColors.length ~/ 2 + at);
}

/// Farbe eines Kalendereintrags: die des ersten Kindes, sonst des ersten
/// Elternteils, sonst die der App.
Color entryColor(BuildContext context, CalendarEntry e, AppData data) {
  if (e.children(data).firstOrNull case final kid?) {
    return childColor(context, kid.color);
  }
  if (e.parents(data).firstOrNull case final parent?) {
    return memberColor(context, data, parent.id);
  }
  return Theme.of(context).colorScheme.primary;
}
