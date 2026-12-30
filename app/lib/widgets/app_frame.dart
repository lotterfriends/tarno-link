import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Rahmen um die ganze Oberfläche: Farben, Sprache, Navigation.
class AppFrame extends StatelessWidget {
  const AppFrame(
      {super.key,
      required this.home,
      this.themeMode = ThemeMode.system,
      this.accent});

  final Widget home;
  final ThemeMode themeMode;

  /// Gewählte Akzentfarbe, siehe [appTheme].
  final int? accent;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Tarno Link',
        debugShowCheckedModeBanner: false,
        themeMode: themeMode,
        theme: appTheme(Brightness.light, accent),
        darkTheme: appTheme(Brightness.dark, accent),
        locale: const Locale('de', 'DE'),
        supportedLocales: const [Locale('de', 'DE')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Auch im Browser Uhrzeiten mit 24 Stunden eingeben.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
        home: home,
      );
}
