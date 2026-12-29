import 'package:material_ui/material_ui.dart';

/// Ist bei der Breite [width] und der eingestellten Schriftgröße zu wenig
/// Platz für Symbol, Text und Wert nebeneinander? Maßgeblich ist, wie viel
/// Platz in „normal großen“ Zeichen bleibt: ein übliches Handy (360 breit) ab
/// etwa 1,3-facher Schrift.
bool _narrow(BuildContext context, double width) =>
    width / MediaQuery.textScalerOf(context).scale(1) < 300;

/// [ListTile] für Einstellungen, optional mit einem Wert oder Bedienelement
/// rechts ([trailing]).
///
/// Bei groß eingestellter Schrift (bzw. schmalem Fenster) bleibt neben Symbol
/// und Wert kaum Platz für den Text – der Titel bricht dann nach jedem Wort
/// oder mitten im Wort um. Dann entfällt das Symbol ([leading]), und der Wert
/// steht unter Titel und Beschreibung (außer mit [keepTrailing], für kleine
/// Knöpfe).
class ValueTile extends StatelessWidget {
  const ValueTile({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.keepTrailing = false,
    this.onTap,
    this.enabled = true,
    this.selected = false,
    this.dense,
    this.contentPadding,
  });

  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final bool keepTrailing;
  final VoidCallback? onTap;
  final bool enabled;
  final bool selected;
  final bool? dense;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final trailing = this.trailing;
    return LayoutBuilder(builder: (context, constraints) {
      final narrow = _narrow(context, constraints.maxWidth);
      final stacked = narrow && trailing != null && !keepTrailing;
      return ListTile(
        leading: narrow ? null : leading,
        title: title,
        subtitle: !stacked
            ? subtitle
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ?subtitle,
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    // Passt selbst der Wert allein nicht in die Zeile (z. B.
                    // drei Knöpfe nebeneinander), wird er verkleinert.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: trailing,
                    ),
                  ),
                ],
              ),
        trailing: stacked ? null : trailing,
        onTap: onTap,
        enabled: enabled,
        selected: selected,
        dense: dense,
        // Ohne Symbol auch ohne dessen Einrückung.
        contentPadding: narrow ? null : contentPadding,
      );
    });
  }
}
