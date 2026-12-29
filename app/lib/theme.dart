import 'package:material_ui/material_ui.dart';

import 'calendar.dart';
import 'click_cursor.dart';
import 'models.dart';

const _seed = Color(0xFF2F6690);

ThemeData appTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
  return withClickCursors(ThemeData(
    colorScheme: scheme,
    inputDecorationTheme:
        const InputDecorationThemeData(border: OutlineInputBorder()),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: scheme.surfaceContainerLow,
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

/// Farbe eines Kalendereintrags: die des ersten Kindes, sonst die der App.
Color entryColor(BuildContext context, CalendarEntry e, AppData data) {
  final children = e.children(data);
  return children.isEmpty
      ? Theme.of(context).colorScheme.primary
      : childColor(context, children.first.color);
}
