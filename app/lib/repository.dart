import 'dart:convert';

import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'image_store.dart';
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

  /// Konto, dem die persönlichen Listen auf diesem Gerät gehören.
  static const _kPersonalOwner = 'personal.owner';

  /// Schalter nur für dieses Gerät, siehe die gleichnamigen in AppState.
  static const kLocalOnly = 'localOnly';
  static const kNotify = 'notify';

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
    // Zuletzt der Teil, aus dem eine Liste wegzieht: Bricht es dazwischen ab,
    // ist sie doppelt da statt verloren.
    final last = <SyncStore>[parts[Audience.family]!];
    for (final a in [Audience.parents, Audience.personal]) {
      final part = parts[a]!;
      final before = await part.load();
      if (before.lists.any((l) => data.list(l.id) == null) ||
          before.diaries.any((d) => data.diary(d.id) == null)) {
        last.add(part);
      } else {
        await part.saveAll(data);
      }
    }
    for (final part in last) {
      await part.saveAll(data);
    }
  }

  /// Löscht Bilder, die zu keinem Eintrag mehr gehören, und lässt fehlende
  /// beim nächsten Verbinden erneut vom Server holen. Nicht gleich nach dem
  /// Löschen eines Eintrags aufrufen, das lässt sich noch zurücknehmen.
  Future<void> tidyImages() => exclusive(() async {
        final stored = await images.files();
        final used = <String>{};
        for (final part in parts.values) {
          final files = {
            for (final p in (await part.load()).imageParts) p.file,
          };
          used.addAll(files);
          if (stored.containsAll(files)) continue;
          final raw = await part.loadSyncState();
          if (raw == null) continue;
          final state = jsonDecode(raw) as Map<String, dynamic>;
          await part.saveSyncState(jsonEncode({...state, 'seq': 0}));
        }
        final unused = stored.difference(used);
        if (unused.isNotEmpty) await images.delete(unused);
      });

  Future<String?> loadPersonalOwner() => _prefs.getString(_kPersonalOwner);

  Future<void> savePersonalOwner(String? id) => id == null
      ? _prefs.remove(_kPersonalOwner)
      : _prefs.setString(_kPersonalOwner, id);

  Future<bool> loadFlag(String key) async =>
      await _prefs.getBool(key) ?? false;

  Future<void> saveFlag(String key, bool on) => _prefs.setBool(key, on);

  Future<ThemeMode> loadThemeMode() async =>
      ThemeMode.values.asNameMap()[await _prefs.getString(_kThemeMode)] ??
      ThemeMode.system;

  Future<void> saveThemeMode(ThemeMode mode) =>
      _prefs.setString(_kThemeMode, mode.name);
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
