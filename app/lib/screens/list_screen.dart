import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../item_images.dart';
import '../item_repeat.dart';
import '../item_sort.dart';
import '../models.dart';
import '../search.dart';
import '../suggestions.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/item_images.dart';
import '../widgets/item_links.dart';
import '../widgets/item_sort.dart';
import '../widgets/item_steps.dart';
import '../widgets/item_text.dart';
import '../widgets/move_items.dart';
import '../widgets/move_lists.dart';
import '../widgets/reappear.dart';
import '../widgets/repeat_picker.dart';
import '../widgets/search_field.dart';
import '../widgets/share_dialog.dart';
import 'item_order_screen.dart';
import 'list_editors.dart';
import 'page_images_screen.dart';
import 'transfer_editors.dart';

/// Märkte, die eine Angebotsliste zur Auswahl anbietet, bevor eigene
/// eingetragen sind.
const _defaultStores = [
  'ALDI',
  'EDEKA',
  'Kaufland',
  'Lidl',
  'Netto',
  'PENNY',
  'REWE',
];

/// Eine Liste mit ihren Einträgen.
class ListScreen extends StatefulWidget {
  const ListScreen({super.key, required this.listId, this.showDone = false});

  final String listId;

  /// Erledigtes gleich aufgeklappt, etwa um einen solchen Eintrag zu zeigen.
  final bool showDone;

  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  late String _listId = widget.listId;
  final _text = TextEditingController();
  final _focus = FocusNode();
  String? _store;
  String? _tag;

  /// Termin, Wiederholung, Personen, Links und Bilder für den nächsten neuen Eintrag.
  DateTime? _due;
  ItemRepeat? _repeat;
  List<String> _links = const [];
  Set<String> _people = const {};
  final _images = PickedImages();
  bool _loadingImages = false;

  /// Eingabe geöffnet; auf breiten Bildschirmen steht sie immer da.
  bool _adding = false;

  /// Erledigtes aufgeklappt.
  late bool _showDone = widget.showDone;

  final _search = TextEditingController();
  bool _searching = false;

  void _closeSearch() => setState(() {
        _searching = false;
        _search.clear();
      });

  void _onSaved(String id) {
    if (!mounted || id == _listId) return;
    // „Rückgängig“ bezöge sich noch auf die alte Liste.
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    // Neue ID, weil sie jetzt andere sehen: Die Sortierung zieht mit um.
    final state = context.read<AppState>();
    unawaited(state.setItemSort(id, state.itemSorts[_listId]));
    setState(() => _listId = id);
  }

  @override
  void dispose() {
    _text.dispose();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  ({String text, int? price}) _split(PlannerList list, String input) =>
      list.offers ? splitPrice(input) : (text: input, price: null);

  /// Fügt [suggestion] hinzu, sonst den eingegebenen Text.
  Future<void> _add(PlannerList list, [String? suggestion]) async {
    final input = _text.text.trim();
    // Bei Angeboten darf der Preis gleich dahinter stehen, auch wenn dann ein
    // Vorschlag angetippt wird.
    final typed = _split(list, input);
    var (:text, :price) = typed;
    if (suggestion != null) {
      // Früheres kann seinen Preis noch im Text haben.
      final own = _split(list, suggestion);
      text = own.text;
      // „Cola 1,5“ ist nur der Anfang von „Cola 1,5 l“, kein Preis.
      price = PastItem.keyOf(suggestion).contains(PastItem.keyOf(input))
          ? own.price
          : price ?? own.price;
    }
    if (!_focus.hasFocus) _focus.requestFocus();
    if (text.isEmpty) return;
    if (_loadingImages) return showImagesLoading(context);
    final messenger = ScaffoldMessenger.of(context);
    final (due, repeat, links, people, jpegs) =
        (_due, _repeat, _links, _people, _images.jpegs);
    _text.clear();
    final item = ListItem(
      id: newId(),
      sort: newSort(),
      listId: list.id,
      text: text,
      store: list.offers ? _store : null,
      price: price,
      // Gewählt, bevor die Liste zur Merkliste wurde.
      due: list.memo ? null : _due,
      repeat: list.memo ? null : _repeat,
      links: _links,
      tag: _tagFor(list),
      personIds: [..._people],
    );
    final images = NewItemImage.all(_images.jpegs);
    setState(() {
      _due = _repeat = null;
      _links = const [];
      _people = const {};
      _images.clear();
    });
    final key = PastItem.keyOf(text);
    try {
      await context.read<AppState>().update(images: {
        for (final i in images) ...i.contents,
      }, (d) {
        // Doppelt getippt, bevor der Vorschlag verschwunden ist.
        if (suggestion != null &&
            d.itemsOf(list.id).any((i) =>
                !i.done &&
                PastItem.keyOf(i.text) == key &&
                (price == null || i.price == price))) {
          return;
        }
        d.put(item);
        for (final i in images) {
          i.addTo(d, item);
        }
      });
    } catch (e) {
      debugPrint('Eintrag nicht gespeichert: $e');
      messenger.showSnackBar(const SnackBar(
          content: Text('Das hat nicht geklappt. Ist der Speicher voll?')));
      // Zurück in die Eingabe, außer dort steht schon etwas Neues.
      if (!mounted || _text.text.isNotEmpty) return;
      _text.text = price == null ? text : input;
      setState(() {
        _due = due;
        _repeat = repeat;
        _links = links;
        _people = people;
        _images
          ..clear()
          ..add(jpegs);
      });
    }
  }

  Future<void> _addLink() async {
    final added = await askLink(context, _links);
    if (added == null || !mounted) return;
    setState(() => _links = [..._links, added.link]);
    if (added.search) await _pickImages(added.link);
  }

  /// Vom Gerät oder von der Seite [link].
  Future<void> _pickImages([String? link]) async {
    if (_loadingImages) return;
    final pick = link == null
        ? pickItemImages
        : (BuildContext c, VoidCallback l) => pickPageImages(c, link, l);
    final jpegs = await pick(context, () {
      if (mounted) setState(() => _loadingImages = true);
    });
    if (!mounted) return;
    setState(() {
      _loadingImages = false;
      _images.add(jpegs);
    });
  }

  Future<void> _pickDue() async {
    final d = await pickDay(context, _due ?? today());
    if (d == null || d == _due || !mounted) return;
    setState(() {
      _due = d;
      _repeat = _repeat?.startingAt(d);
    });
  }

  Future<void> _pickPeople() async {
    final people = await pickPeople(
        context, context.read<AppState>().data.people, _people);
    if (people != null && mounted) setState(() => _people = people);
  }

  Future<void> _pickRepeat(BuildContext chip) async {
    final start = _due ?? today();
    final r = await pickRepeat(chip, current: _repeat, start: start);
    if (r == null || !mounted) return;
    setState(() {
      _due = r.firstFrom(start);
      _repeat = r.startingAt(_due!, before: _repeat);
    });
  }

  /// Schlägt [text] nicht mehr vor, bis er wieder eingetragen wird.
  Future<void> _hide(PlannerList list, String text) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    PastItem? old;
    final hidden = PastItem(
        sort: newSort(),
        listId: list.id,
        text: text,
        count: 0,
        hidden: newSort());
    await state.update((d) {
      old = d.past(list.id, text);
      d.put(hidden);
    });
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('„$text“ wird nicht mehr vorgeschlagen'),
        persist: false,
        action: SnackBarAction(
          label: 'Rückgängig',
          onPressed: () => state.update((d) =>
              old == null ? d.table(Kind.past).remove(hidden.id) : d.put(old!)),
        ),
      ));
  }

  /// Löscht [items] mit der Möglichkeit, es zurückzunehmen.
  Future<void> _remove(List<ListItem> items) async {
    if (items.isEmpty) return;
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    late Map<ListItem, List<Entity>> belongings;
    await state.update((d) {
      belongings = {for (final i in items) i: d.belongingsOf(i)};
      items.forEach(d.delete);
    });
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(items.length == 1
            ? '„${items.first.text}“ gelöscht'
            : '${items.length} Einträge gelöscht'),
        persist: false,
        action: SnackBarAction(
          label: 'Rückgängig',
          onPressed: () => state.update(
              (d) => belongings.forEach((item, all) => d.restore(item, all))),
        ),
      ));
  }

  Future<void> _pickSort(PlannerList list, ItemSort? current) async {
    final state = context.read<AppState>();
    final by = await pickSortBy(context, list, current?.by);
    if (by != null && by != current?.by) {
      await state.setItemSort(list.id, ItemSort(by));
    }
  }

  Future<void> _newStore() async {
    final name = await askName(context, title: 'Anderer Supermarkt');
    if (name != null && mounted) setState(() => _store = name);
  }

  /// Gewählter Tag, sofern es ihn (noch) gibt.
  String? _tagFor(PlannerList list) => list.hasTags
      ? context.read<AppState>().data.tagNamed(list.id, _tag)
      : null;

  /// Der Tag gehört ab jetzt zur Liste, auch ohne Eintrag.
  Future<void> _newTag(PlannerList list) async {
    final state = context.read<AppState>();
    final name = await askTag(context);
    if (name == null) return;
    await state.update((d) {
      d.addTag(list.id, name);
    });
    if (mounted) setState(() => _tag = name);
  }

  Widget _tile(BuildContext context, ListItem item, PlannerList list) {
    final state = context.read<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final images = state.data.imagesOf(item);
    final shown = list.memo ? item.asPoint : item;
    final point = list.memo && !item.done;
    final showImages = list.showImages && images.isNotEmpty;
    final people = state.data.assignedTo(item);
    // Neben Preis und Knöpfen bliebe sonst kaum Platz für den Text.
    final peopleBelow = people.length > 1 &&
        (item.price != null || item.links.isNotEmpty || point);
    final details = itemDetails(context, shown,
        checked: item.doneAt == null ? null : formatChecked(item, state.data),
        images: showImages ? 0 : images.length,
        // In einer Angebotsliste steht er schon darüber.
        store: !list.offers,
        tag: item.done || shown.pausedOn(today()) ? state.data.tagOf(item) : null,
        maxLines: 2);
    final tile = Dismissible(
      key: ValueKey(item.id),
      background: Container(
        color: scheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
      ),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _remove([item]),
      child: ListTile(
        titleAlignment: stepsAlignment(item),
        contentPadding:
            const EdgeInsets.fromLTRB(8, 2, 16, 2),
        leading: list.memo
            ? PointMark(done: item.done)
            : shown.pausedOn(today())
                ? ResumeButton(item)
                : DoneCheckbox(
                    label: '${item.text} erledigt',
                    value: item.done,
                    onChanged: (v) => setItemDone(context, item, v),
                  ),
        title: ItemTitle(shown),
        subtitle: details == null &&
                !showImages &&
                !peopleBelow &&
                item.steps.isEmpty
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ?details,
                  if (item.steps.isNotEmpty)
                    StepsView(item, onChanged: stepChanger(context, item)),
                  if (peopleBelow)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: PeopleAvatars(people),
                    ),
                  if (showImages)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: ItemImagesRow(images, title: item.text),
                    ),
                ],
              ),
        trailing: item.price == null &&
                item.links.isEmpty &&
                (people.isEmpty || peopleBelow) &&
                !point
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.price != null)
                    Text(formatPrice(item.price!),
                        style: Theme.of(context).textTheme.titleMedium),
                  if (people.isNotEmpty && !peopleBelow)
                    PeopleAvatars(people),
                  if (item.links.isNotEmpty) OpenLinksButton(item),
                  if (point) TaskButton(item),
                ],
              ),
        onTap: () => showEditor(context, ItemEditor(item: item, list: list)),
        onLongPress: item.done ? null : () => moveItems(context, [item]),
      ),
    );
    return Reappear(
      id: item.id,
      child: Padding(
        padding: const EdgeInsets.only(bottom: rowGap),
        child: Card(child: tile),
      ),
    );
  }

  /// Verschiebt alle gültigen Angebote eines Marktes, etwa auf die
  /// Einkaufsliste, oder alle Einträge mit einem Tag. Beim Suchen stehen hier
  /// nicht alle.
  Widget? _moveGroup(PlannerList list, String group, List<ListItem> items) {
    if (list.offers) {
      items = items.where((i) => !i.expiredOn(today())).toList();
    }
    if (_searching || items.isEmpty) return null;
    return Tooltip(
      message: switch ((list.offers, group.isEmpty)) {
        (true, true) => 'Angebote ohne Supermarkt verschieben',
        (true, false) => 'Alle Angebote von $group verschieben',
        (false, true) => 'Einträge ohne Tag verschieben',
        (false, false) => 'Alle Einträge mit „$group“ verschieben',
      },
      child: TextButton(
          onPressed: () => moveItems(context, items),
          child: const Text('Verschieben')),
    );
  }

  /// Früheres zum Antippen, passend zur Eingabe; lange drücken entfernt es.
  Widget _suggestions(PlannerList list) => ListenableBuilder(
        listenable: _text,
        builder: (context, _) {
          final query = _split(list, _text.text).text;
          final texts = suggestions(context.read<AppState>().data, list.id,
              query: query);
          if (texts.isEmpty) return const SizedBox.shrink();
          final scheme = Theme.of(context).colorScheme;
          return SizedBox(
            height: 48,
            child: ListView(
              // Bei neuer Eingabe wieder von vorn.
              key: ValueKey(query),
              scrollDirection: Axis.horizontal,
              children: [
                for (final t in texts)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: GestureDetector(
                      onLongPress: () => _hide(list, t),
                      child: ActionChip(
                        avatar: Icon(Icons.add_circle_outline,
                            color: scheme.primary),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 220),
                          child: Text(t, overflow: TextOverflow.ellipsis),
                        ),
                        backgroundColor: scheme.surfaceContainerHighest,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        onPressed: () => _add(list, t),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      );

  /// Zeile zur Auswahl von höchstens einem der [names].
  Widget _choices(List<String> names,
          {required String? selected,
          required ValueChanged<String?> onSelected,
          String? Function(String name)? iconOf,
          required String add,
          required VoidCallback onAdd}) =>
      SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final n in names)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: IconChoiceChip(
                  label: n,
                  icon: iconOf?.call(n),
                  selected: selected == n,
                  onSelected: (on) => onSelected(on ? n : null),
                ),
              ),
            ActionChip(
              avatar: const Icon(Icons.add),
              label: Text(add),
              onPressed: onAdd,
            ),
          ],
        ),
      );

  /// Eingabe für neue Einträge am unteren Rand.
  Widget _addBar(PlannerList list, List<String> stores, AppData data,
          {required bool wide}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (list.offers)
              _choices(stores,
                  selected: _store,
                  onSelected: (s) => setState(() => _store = s),
                  add: 'Anderer',
                  onAdd: _newStore)
            else if (list.hasTags)
              _choices(context.read<AppState>().data.tagsOf(list.id),
                  selected: _tagFor(list),
                  iconOf: (t) =>
                      context.read<AppState>().data.tagIcon(list.id, t),
                  onSelected: (t) => setState(() => _tag = t),
                  add: 'Neuer Tag',
                  onAdd: () => _newTag(list)),
            _suggestions(list),
            TextField(
              controller: _text,
              focusNode: _focus,
              autofocus: !wide,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              // Tastatur für den nächsten Eintrag offen lassen.
              onEditingComplete: () {},
              onSubmitted: (_) => _add(list),
              decoration: InputDecoration(
                contentPadding: const EdgeInsets.all(16),
                hintText: list.offers
                    ? _store == null
                        ? 'Angebot hinzufügen'
                        : 'Angebot bei $_store hinzufügen'
                    : '${list.memo ? 'Punkt' : 'Eintrag'} '
                        '${switch (_tagFor(list)) {
                        null => '',
                        final tag => 'mit „$tag“ ',
                      }}hinzufügen',
                prefixIcon: wide
                    ? null
                    : IconButton(
                        tooltip: 'Eingabe schließen',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _adding = false),
                      ),
                suffixIcon: IconButton(
                  tooltip: 'Hinzufügen',
                  icon: const Icon(Icons.add),
                  onPressed: () => _add(list),
                ),
              ),
            ),
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  if (!list.memo) ...[
                    InputChip(
                      avatar: const Icon(Icons.event_outlined),
                      label:
                          Text(_due == null ? 'Termin' : formatDayName(_due!)),
                      onPressed: _pickDue,
                      deleteButtonTooltipMessage: 'Termin entfernen',
                      onDeleted: _due == null
                          ? null
                          : () => setState(() => _due = _repeat = null),
                    ),
                    const SizedBox(width: 8),
                    Builder(
                      builder: (chip) => InputChip(
                        avatar: const Icon(Icons.repeat),
                        label: Text(_repeat?.label ?? 'Wiederholen'),
                        onPressed: () => _pickRepeat(chip),
                        deleteButtonTooltipMessage: 'Wiederholen entfernen',
                        onDeleted: _repeat == null
                            ? null
                            : () => setState(() => _repeat = null),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (data.people.isNotEmpty) ...[
                    InputChip(
                      avatar: const Icon(Icons.person_outline),
                      label: Text(_people.isEmpty
                          ? 'Person'
                          : _people
                              .map((id) => data.person(id)?.name)
                              .nonNulls
                              .join(', ')),
                      onPressed: _pickPeople,
                      deleteButtonTooltipMessage: 'Personen entfernen',
                      onDeleted: _people.isEmpty
                          ? null
                          : () => setState(() => _people = const {}),
                    ),
                    const SizedBox(width: 8),
                  ],
                  InputChip(
                    avatar: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(_loadingImages
                        ? 'Lädt …'
                        : switch (_images.length) {
                            0 => 'Bild',
                            1 => '1 Bild',
                            final n => '$n Bilder',
                          }),
                    onPressed: _pickImages,
                    deleteButtonTooltipMessage: 'Bilder entfernen',
                    onDeleted: _images.isEmpty
                        ? null
                        : () => setState(_images.clear),
                  ),
                  const SizedBox(width: 8),
                  InputChip(
                    avatar: const Icon(Icons.link),
                    label: Text(switch (_links.length) {
                      0 => 'Link',
                      1 => '1 Link',
                      final n => '$n Links',
                    }),
                    onPressed: _addLink,
                    deleteButtonTooltipMessage: 'Links entfernen',
                    onDeleted: _links.isEmpty
                        ? null
                        : () => setState(() => _links = const []),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final list = data.list(_listId);
    if (list == null) {
      // Hier oder auf einem anderen Gerät gelöscht.
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
            child: EmptyHint(
                icon: Icons.delete_outline,
                text: 'Diese Liste gibt es nicht mehr.')),
      );
    }
    final all = data.itemsOf(list.id);
    final query = SearchQuery(_search.text);
    final state = context.read<AppState>();
    final sort = list.sortOf(state.itemSorts);
    final items = sortItems(
        all.where((i) => itemMatches(query, i, data)).toList(), sort);
    bool isPaused(ListItem i) => !list.memo && i.pausedOn(today());
    final paused = items.where((i) => !i.done && isPaused(i)).toList();
    final open = items.where((i) => !i.done && !isPaused(i)).toList();
    final done = items.where((i) => i.done).toList();
    // Wiederholtes bleibt, sonst endete mit dem Angebot auch die Reihe.
    final expired = all
        .where((i) => i.repeat == null && i.expiredOn(today()))
        .toList();
    final person = data.person(list.personId);
    final stores = sortedByName({
      ..._defaultStores,
      for (final i in data.items) ?i.store,
      ?_store,
    });

    final wide = MediaQuery.sizeOf(context).width >= wideLayout;
    final theme = Theme.of(context);
    final shared = data.share(list.id) != null;
    return PopScope(
      canPop: !_searching && (wide || !_adding),
      // „Zurück“ schließt zuerst die Suche oder Eingabe.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _searching ? _closeSearch() : setState(() => _adding = false);
      },
      child: Scaffold(
        appBar: AppBar(
          title: !_searching
              ? null
              : SearchField(
                  controller: _search,
                  hint: 'In dieser Liste suchen',
                  autofocus: true,
                  onChanged: () => setState(() {}),
                ),
          actions: _searching
              ? null
              : [
                  if (all.isNotEmpty)
                    IconButton(
                      tooltip: 'Liste durchsuchen',
                      icon: const Icon(Icons.search),
                      onPressed: () => setState(() {
                        _searching = true;
                        _adding = false;
                      }),
                    ),
                  if (context.read<AppState>().shares.allowedFor(list))
                    IconButton(
                      tooltip: 'Per Link freigeben',
                      icon: const Icon(Icons.share_outlined),
                      onPressed: () => showDialog<void>(
                          context: context, builder: (_) => ShareDialog(list)),
                    ),
                  IconButton(
                    tooltip: 'Liste bearbeiten',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => showEditor(
                        context,
                        ListEditor(
                            list: list,
                            onSaved: _onSaved)),
                  ),
                  PopupMenuButton<void>(
                    tooltip: 'Mehr',
                    itemBuilder: (_) => [
                      if (all.length > 1)
                        PopupMenuItem(
                          onTap: () => _pickSort(list, sort),
                          child: const Text('Sortieren nach'),
                        ),
                      if (open.length > 1)
                        PopupMenuItem(
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                  builder: (_) => ItemOrderScreen(list.id))),
                          child: Text('${list.itemsLabel} neu anordnen'),
                        ),
                      PopupMenuItem(
                        onTap: () => showListMover(context, list.id),
                        child: const Text('Liste verschieben'),
                      ),
                      if (expired.isNotEmpty)
                        PopupMenuItem(
                          onTap: () => _remove(expired),
                          child: const Text('Abgelaufene löschen'),
                        ),
                      PopupMenuItem(
                        onTap: () =>
                            showEditor(context, ImportEditor(into: list.id)),
                        child: const Text('Einträge importieren'),
                      ),
                      PopupMenuItem(
                        onTap: () => showDialog<void>(
                            context: context,
                            builder: (_) => ExportDialog(list: list)),
                        child: const Text('Liste exportieren'),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                ],
          bottom: ListHeader(
            leading: person == null
                ? ListIcon(list.icon, size: 30, color: theme.colorScheme.primary)
                : PersonAvatar(person, radius: 16),
            name: list.name,
            scaler: ListHeader.scalerOf(context),
            trailing: [
              if (shared)
                Tooltip(
                  message: 'Per Link freigegeben',
                  child: Icon(Icons.link,
                      size: 20, color: theme.colorScheme.onSurfaceVariant),
                ),
              if (list.audience != Audience.family) AudienceIcon(list.audience),
            ],
          ),
        ),
        floatingActionButton: wide || _adding || _searching
            ? null
            : AddButton(
                tooltip: list.offers
                    ? 'Angebot hinzufügen'
                    : list.memo
                        ? 'Punkt hinzufügen'
                        : 'Eintrag hinzufügen',
                onPressed: () => setState(() => _adding = true),
              ),
        body: SafeArea(
          child: Narrow(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  // Eigener Bereich für Bildschirmleser: Sonst verliert das
                  // Eingabefeld im Browser den Fokus, wenn sich die Liste
                  // ändert.
                  child: Semantics(
                    container: true,
                    explicitChildNodes: true,
                    child: ListView(
                      // Unten Platz für den runden Knopf.
                      padding: EdgeInsets.fromLTRB(
                          8, 0, 8, wide || _adding ? 8 : 88),
                      children: [
                        if (sort != null && items.isNotEmpty)
                          SortedByLine(sort,
                              onChanged: (s) => state.setItemSort(list.id, s)),
                        if (items.isEmpty && all.isNotEmpty)
                          const EmptyHint(
                              icon: Icons.search_off,
                              text: 'Nichts gefunden.'),
                        if (all.isEmpty)
                          EmptyHint(
                              leading: ListIcon(list.icon),
                              text: 'Diese Liste ist noch leer.'),
                        ...itemsByGroup(
                            list, open, (i) => _tile(context, i, list),
                            tagOf: data.tagOf,
                            tagIcon: (t) => data.tagIcon(list.id, t),
                            action: (group, items) =>
                                _moveGroup(list, group, items)),
                        if (paused.isNotEmpty) ...[
                          const Padding(
                            padding: EdgeInsets.only(left: 4),
                            child: SectionTitle('Pausiert'),
                          ),
                          for (final i in paused) _tile(context, i, list),
                        ],
                        if (done.isNotEmpty) ...[
                          DoneTitle(
                            count: done.length,
                            expanded: _showDone,
                            // Beim Suchen stehen alle Treffer da.
                            onToggle: _searching
                                ? null
                                : () =>
                                    setState(() => _showDone = !_showDone),
                            trailing: _searching || !_showDone
                                ? null
                                : TextButton(
                                    onPressed: () => _remove(done),
                                    child: const Text('Alle löschen')),
                          ),
                          if (_searching || _showDone)
                            for (final i in done) _tile(context, i, list),
                        ],
                      ],
                    ),
                  ),
                ),
                if ((wide || _adding) && !_searching)
                  _addBar(list, stores, data, wide: wide),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
