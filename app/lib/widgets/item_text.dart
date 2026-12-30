import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../wall_time.dart';
import 'common.dart';

/// Text eines Listeneintrags, durchgestrichen, wenn er erledigt ist.
class ItemTitle extends StatelessWidget {
  const ItemTitle(this.item, {super.key});

  final ListItem item;

  @override
  Widget build(BuildContext context) => Text(
        item.text,
        style: item.done || item.pausedOn(today())
            ? TextStyle(
                decoration: item.done ? TextDecoration.lineThrough : null,
                color: Theme.of(context).colorScheme.onSurfaceVariant)
            : null,
      );
}

/// Zweite Zeile eines Listeneintrags: Termin, Gültigkeit, Notiz usw. `null`, wenn
/// es nichts zu sagen gibt. [checked]: wer wann abgehakt hat, [images]: Anzahl der
/// Bilder, die nur erwähnt werden.
Widget? itemDetails(BuildContext context, ListItem item,
    {String? checked, int images = 0, bool store = false, String? tag, int? maxLines}) {
  final scheme = Theme.of(context).colorScheme;
  final expired = item.expiredOn(today());
  final paused = item.pausedOn(today());
  final overdue = item.overdueOn(today());
  final details = <(IconData?, String, bool)>[
    if (checked != null) (null, checked, false),
    if (store && item.store != null)
      (Icons.storefront_outlined, item.store!, false),
    if (tag != null) (Icons.sell_outlined, tag, false),
    if (paused) (Icons.pause, formatPause(item.pause!), false),
    if (item.due != null && !(paused && item.pause!.until == null))
      (
        Icons.calendar_today_outlined,
        formatDue(item.due!, item.dueHasTime),
        overdue
      ),
    if (item.repeat != null) (Icons.repeat, item.repeat!.label, false),
    if (item.validUntil != null)
      (
        null,
        expired
            ? 'abgelaufen'
            : 'gültig bis ${formatDateShort(item.validUntil!)}',
        expired
      ),
    if (images > 0)
      (Icons.image_outlined, images == 1 ? '1 Bild' : '$images Bilder', false),
    if (item.note.isNotEmpty) (null, item.note, false),
  ];
  if (details.isEmpty) return null;
  return Text.rich(
    TextSpan(children: [
      for (final (i, (icon, text, red)) in details.indexed) ...[
        if (i > 0) const TextSpan(text: ' · '),
        if (icon != null)
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(icon,
                  size: 14,
                  color: red ? scheme.error : scheme.onSurfaceVariant),
            ),
          ),
        TextSpan(
            text: text, style: red ? TextStyle(color: scheme.error) : null),
      ],
    ]),
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
  );
}

/// Einträge einer Liste, bei Angeboten je Markt ein Abschnitt, sonst je Tag,
/// wenn die Liste welche hat; [tagOf] liefert ihn, [tagIcon] sein Icon. [action] steht neben dem
/// Namen des Abschnitts.
List<Widget> itemsByGroup(PlannerList list, List<ListItem> items,
    Widget Function(ListItem item) tile,
    {required String? Function(ListItem item) tagOf,
    required String? Function(String tag) tagIcon,
    Widget? Function(String group, List<ListItem> items)? action}) {
  final groups = <String, List<ListItem>>{};
  for (final i in items) {
    (groups[(list.offers ? i.store : tagOf(i)) ?? ''] ??= []).add(i);
  }
  final names = groups.keys.toList()
    // Ohne Markt oder Tag ans Ende.
    ..sort((a, b) => a.isEmpty
        ? 1
        : b.isEmpty
            ? -1
            : a.toLowerCase().compareTo(b.toLowerCase()));
  // Solange nichts einen Tag hat, braucht es keine Überschrift.
  if (!list.offers && names.every((n) => n.isEmpty)) {
    return [for (final i in items) tile(i)];
  }
  return [
    for (final n in names) ...[
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: SectionTitle(
            n.isNotEmpty
                ? n
                : list.offers
                    ? 'Ohne Supermarkt'
                    : 'Ohne Tag',
            leading: list.offers
                ? const Icon(Icons.storefront_outlined, size: 20)
                : switch (n.isEmpty ? null : tagIcon(n)) {
                    final icon? => ListIcon(icon, size: 20),
                    null => const Icon(Icons.sell_outlined, size: 20),
                  },
            trailing: action?.call(n, groups[n]!)),
      ),
      for (final i in groups[n]!) tile(i),
    ],
  ];
}

/// Icon und Name einer Liste unter der oberen Leiste.
class ListHeader extends StatelessWidget implements PreferredSizeWidget {
  const ListHeader(
      {super.key,
      required this.leading,
      required this.name,
      required this.scaler,
      this.trailing = const []});

  final Widget leading;
  final String name;

  /// Siehe [scalerOf].
  final TextScaler scaler;
  final List<Widget> trailing;

  static TextScaler scalerOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);

  @override
  Size get preferredSize => Size.fromHeight(scaler.scale(35) + 16);

  @override
  Widget build(BuildContext context) => Narrow(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: scaler,
                      style: Theme.of(context)
                          .appBarTheme
                          .titleTextStyle!
                          .copyWith(fontSize: 28, height: 1.25)),
                ),
              ),
              for (final w in trailing)
                Padding(padding: const EdgeInsets.only(left: 8), child: w),
            ],
          ),
        ),
      );
}
