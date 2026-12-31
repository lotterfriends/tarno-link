import 'dart:convert';

import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'image_store.dart';
import 'item_sort.dart';
import 'models.dart';
import 'sync/cross_tab_lock.dart';
import 'sync/sync_service.dart';

/// Persistenz über SharedPreferences (Android nativ, im Browser
/// localStorage): je Art von Eintrag eine JSON-Liste.
///
/// Was nicht alle sehen, liegt unter eigenen Schlüsseln. Der Abgleich der
/// Familie bekommt es so nie zu sehen, auch nicht in einem Tab, in dem noch eine
/// ältere Version der Webapp läuft.
class Repository {
  Repository({ImageStore? images}) : images = images ?? openImageStore();

  /// Bilder der Listeneinträge, getrennt von den übrigen Daten: Der
  /// `localStorage` fasst nur etwa 5 MB, und alles darin wird bei jeder
  /// Änderung ganz gelesen.
  final ImageStore images;

  final _prefs = SharedPreferencesAsync();

  /// Je Bereich ein eigener Speicher für dessen Abgleich.
  late final Map<Audience, SyncStore> parts = {
    for (final a in Audience.values) a: _Part(this, a),
  };

  /// Hell/dunkel (nur dieses Gerät); fehlt = wie das System.
  static const _kThemeMode = 'themeMode';

  /// Akzentfarbe ohne Konto; mit Konto steht sie beim Mitglied.
  static const _kAccent = 'accent';

  /// Konto, dem die persönlichen Listen auf diesem Gerät gehören.
  static const _kPersonalOwner = 'personal.owner';

  /// Schalter nur für dieses Gerät, siehe die gleichnamigen in AppState.
  static const kLocalOnly = 'localOnly';
  static const kPling = 'pling';
  static const kNotify = 'notify';
  static const kNotifyEvents = 'notify.events';
  static const kListCards = 'lists.cards';
  static const kShowAge = 'birthdays.age';
  static const kShowBirthdays = 'birthdays.calendar';

  /// Zugeklappte Gruppen der Listenübersicht (nur dieses Gerät).
  static const _kCollapsed = 'lists.collapsed';

  /// Gewählte Sortierung je Liste (nur dieses Gerät).
  static const _kItemSorts = 'lists.sorts';

  Future<void> _lock = Future.value();

  /// Führt [action] exklusiv aus (App-Änderungen und Sync nacheinander,
  /// im Browser auch über mehrere Tabs hinweg).
  Future<T> exclusive<T>(Future<T> Function() action) {
    final result =
        _lock.then((_) => crossTabLock('tarno-link-data', action));
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Alle Daten aus allen Bereichen.
  Future<AppData> load() async => AppData.join({
        for (final MapEntry(:key, :value) in parts.entries)
          key: await value.load(),
      });

  Future<void> saveAll(AppData data) async {
    // Zuletzt der Teil, aus dem etwas wegzieht: Bricht es dazwischen ab, ist
    // es doppelt da statt verloren.
    final last = <SyncStore>[parts[Audience.family]!];
    for (final a in [Audience.parents, Audience.personal]) {
      final part = parts[a]!;
      final before = await part.load();
      if (before.lists.any((l) => data.list(l.id) == null) ||
          before.items.any((i) => !data.table(Kind.item).containsKey(i.id)) ||
          before.diaries.any((d) => data.diary(d.id) == null) ||
          before.notes.any((n) => data.note(n.id) == null)) {
        last.add(part);
      } else {
        await part.saveAll(data);
      }
    }
    for (final part in last) {
      await part.saveAll(data);
    }
  }

  /// Seit wann (ms) ein Bild zu keinem Eintrag mehr gehört, nach Datei.
  static const _kUnusedImages = 'images.unused';

  /// So lange lässt sich das Löschen eines Eintrags sicher zurücknehmen, auch
  /// in einem anderen Tab.
  static const _keepUnused = Duration(days: 1);

  /// Löscht Bilder, die schon länger zu keinem Eintrag mehr gehören, und lässt
  /// fehlende beim nächsten Verbinden erneut vom Server holen. Was in [atOnce]
  /// steht, bleibt ungenutzt nicht noch eine Weile liegen.
  Future<void> tidyImages(
          {Set<String> atOnce = const {}, DateTime? now}) =>
      exclusive(() async {
        final stored = await images.files();
        final used = <String>{};
        for (final part in parts.values) {
          final files = _filesOf(await part.load());
          used.addAll(files);
          if (stored.containsAll(files)) continue;
          final raw = await part.loadSyncState();
          if (raw == null) continue;
          final state = jsonDecode(raw) as Map<String, dynamic>;
          await part.saveSyncState(jsonEncode({...state, 'seq': 0}));
        }
        final time = (now ?? DateTime.now()).millisecondsSinceEpoch;
        final before = jsonDecode(
            await _prefs.getString(_kUnusedImages) ?? '{}') as Map;
        final unused = {
          for (final f in stored.difference(used))
            f: (before[f] as num?)?.toInt() ?? time,
        };
        final old = {
          for (final MapEntry(:key, :value) in unused.entries)
            if (atOnce.contains(key) ||
                time - value >= _keepUnused.inMilliseconds)
              key,
        };
        if (old.isNotEmpty) await images.delete(old);
        old.forEach(unused.remove);
        unused.isEmpty
            ? await _prefs.remove(_kUnusedImages)
            : await _prefs.setString(_kUnusedImages, jsonEncode(unused));
      });

  static Set<String> _filesOf(AppData data) =>
      {for (final p in data.imageParts) p.file};

  Future<String?> loadPersonalOwner() => _prefs.getString(_kPersonalOwner);

  Future<void> savePersonalOwner(String? id) => id == null
      ? _prefs.remove(_kPersonalOwner)
      : _prefs.setString(_kPersonalOwner, id);

  Future<bool> loadFlag(String key, {bool orElse = false}) async =>
      await _prefs.getBool(key) ?? orElse;

  Future<void> saveFlag(String key, bool on) => _prefs.setBool(key, on);

  Future<ThemeMode> loadThemeMode() async =>
      ThemeMode.values.asNameMap()[await _prefs.getString(_kThemeMode)] ??
      ThemeMode.system;

  Future<void> saveThemeMode(ThemeMode mode) =>
      _prefs.setString(_kThemeMode, mode.name);

  Future<Set<String>> loadCollapsed() async =>
      {...?await _prefs.getStringList(_kCollapsed)};

  Future<void> saveCollapsed(Set<String> ids) => ids.isEmpty
      ? _prefs.remove(_kCollapsed)
      : _prefs.setStringList(_kCollapsed, [...ids]);

  Future<Map<String, ItemSort>> loadItemSorts() async => {
        for (final MapEntry(:key, :value) in (jsonDecode(
                await _prefs.getString(_kItemSorts) ?? '{}') as Map)
            .entries)
          key as String: ?ItemSort.parse(value),
      };

  Future<void> saveItemSorts(Map<String, ItemSort> sorts) => sorts.isEmpty
      ? _prefs.remove(_kItemSorts)
      : _prefs.setString(_kItemSorts, jsonEncode(sorts));

  Future<int?> loadAccent() => _prefs.getInt(_kAccent);

  Future<void> saveAccent(int? accent) => accent == null
      ? _prefs.remove(_kAccent)
      : _prefs.setInt(_kAccent, accent);
}

/// Der Teil der Daten, den [_audience] sieht.
class _Part implements SyncStore {
  _Part(this._repo, this._audience);

  final Repository _repo;
  final Audience _audience;

  bool get _family => _audience == Audience.family;

  SharedPreferencesAsync get _prefs => _repo._prefs;

  /// Sync-Zustand (Code, Server, Snapshot), siehe lib/sync/.
  String get _kSync => _family ? 'sync' : '${_audience.name}.sync';

  String _key(Kind kind) =>
      '${_family ? 'data' : _audience.name}.${kind.prefix}';

  Iterable<Kind> get _kinds =>
      _family ? Kind.values : Audience.privateKinds;

  @override
  ImageStore get images => _repo.images;

  @override
  Future<T> exclusive<T>(Future<T> Function() action) =>
      _repo.exclusive(action);

  @override
  Future<AppData> load() async {
    final data = AppData();
    for (final kind in _kinds) {
      final raw = await _prefs.getString(_key(kind));
      if (raw == null) continue;
      for (final j in jsonDecode(raw) as List) {
        data.put(kind.fromJson(j as Map<String, dynamic>));
      }
    }
    return data;
  }

  /// Speichert von [data] nur, was in diesen Teil gehört.
  @override
  Future<void> saveAll(AppData data) async {
    final part = data.part(_audience);
    for (final kind in _kinds) {
      final raw = jsonEncode(
          [for (final e in part.table(kind).values) e.toJson()]);
      if (raw != await _prefs.getString(_key(kind))) {
        await _prefs.setString(_key(kind), raw);
      }
    }
  }

  @override
  Future<String?> loadSyncState() => _prefs.getString(_kSync);

  @override
  Future<void> saveSyncState(String? json) =>
      json == null ? _prefs.remove(_kSync) : _prefs.setString(_kSync, json);
}
