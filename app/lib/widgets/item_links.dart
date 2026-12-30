import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../recipe_import/recipe_page.dart';

/// Länger nimmt der Server keinen zum Abrufen an.
const _maxLength = 2000;

/// Name der Webseite, z. B. `ikea.com`.
String linkName(String link) {
  var host = Uri.tryParse(link)?.host ?? '';
  try {
    // Umlaute
    host = Uri.decodeComponent(host);
  } on ArgumentError {
    // Dann eben so.
  }
  return host.isEmpty ? link : host.replaceFirst(RegExp(r'^www\.'), '');
}

Future<void> openLink(BuildContext context, String link) async {
  final messenger = ScaffoldMessenger.of(context);
  final url = Uri.tryParse(link);
  var opened = false;
  // Der Link kann von einem anderen Gerät kommen.
  if (url != null && (url.isScheme('http') || url.isScheme('https'))) {
    try {
      opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Link nicht geöffnet: $e');
    }
  }
  if (!opened) {
    messenger.showSnackBar(const SnackBar(
        content: Text('Der Link lässt sich nicht öffnen.')));
  }
}

/// Fragt nach einem weiteren Link neben [links]. Mit `search` sollen danach
/// Bilder der Seite zur Auswahl stehen.
Future<({String link, bool search})?> askLink(
    BuildContext context, List<String> links) async {
  if (links.length >= ListItem.maxLinks) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Mehr als ${ListItem.maxLinks} Links gehen nicht.')));
    return null;
  }
  return showDialog(context: context, builder: (_) => _LinkDialog(links));
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog(this.links);

  final List<String> links;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final _link = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _done({required bool search}) {
    final link = webUrl(_link.text)?.toString();
    final error = link == null
        ? 'Bitte einen Link einfügen, z. B. https://…'
        : link.length > _maxLength
            ? 'Der Link ist zu lang'
            : widget.links.contains(link)
                ? 'Diesen Link gibt es schon'
                : null;
    if (error != null) {
      setState(() => _error = error);
    } else {
      Navigator.pop(context, (link: link!, search: search));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Link hinzufügen'),
        content: TextField(
          controller: _link,
          autofocus: true,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
              labelText: 'Link',
              hintText: 'https://…',
              helperText: '„Mit Bildern“ zeigt danach Bilder der Seite zur '
                  'Auswahl.',
              helperMaxLines: 3,
              errorText: _error,
              errorMaxLines: 3),
          onSubmitted: (_) => _done(search: false),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen')),
          TextButton(
              onPressed: () => _done(search: true),
              child: const Text('Mit Bildern')),
          FilledButton(
              onPressed: () => _done(search: false),
              child: const Text('Hinzufügen')),
        ],
      );
}

/// Öffnet den Link eines Eintrags, bei mehreren nach Auswahl.
class OpenLinksButton extends StatelessWidget {
  const OpenLinksButton(this.item, {super.key});

  final ListItem item;

  @override
  Widget build(BuildContext context) {
    final links = item.links;
    final color = Theme.of(context).colorScheme.primary;
    if (links.length == 1) {
      return IconButton(
        tooltip: '${linkName(links.single)} öffnen',
        icon: Icon(Icons.link, color: color),
        onPressed: () => openLink(context, links.single),
      );
    }
    return PopupMenuButton<String>(
      tooltip: '${links.length} Links',
      icon: Icon(Icons.link, color: color),
      onSelected: (l) => openLink(context, l),
      itemBuilder: (_) => [
        for (final l in links)
          PopupMenuItem(
            value: l,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(linkName(l)),
              subtitle:
                  Text(l, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
      ],
    );
  }
}

/// Links im Formular: öffnen, Bilder suchen, entfernen, hinzufügen.
class ItemLinksField extends StatelessWidget {
  const ItemLinksField({
    super.key,
    required this.links,
    required this.onAdd,
    required this.onRemove,
    required this.onSearch,
  });

  final List<String> links;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in links)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link),
              title: Text(linkName(l),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle:
                  Text(l, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => openLink(context, l),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Bilder auf der Seite suchen',
                    icon: const Icon(Icons.image_search),
                    onPressed: () => onSearch(l),
                  ),
                  IconButton(
                    tooltip: 'Link entfernen',
                    icon: const Icon(Icons.close),
                    onPressed: () => onRemove(l),
                  ),
                ],
              ),
            ),
          ActionChip(
            avatar: const Icon(Icons.add_link),
            label: const Text('Link hinzufügen'),
            onPressed: onAdd,
          ),
        ],
      );
}
