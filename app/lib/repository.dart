import 'dart:convert';

import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'sync/cross_tab_lock.dart';
import 'sync/sync_service.dart';

/// Persistenz über SharedPreferences (Android nativ, im Browser
/// localStorage): je Art von Eintrag eine JSON-Liste.
///
/// Persönliches liegt unter eigenen Schlüsseln. Der Abgleich der Familie
/// bekommt es so nie zu sehen, auch nicht in einem Tab, in dem noch eine
/// ältere Version der Webapp läuft.
class Repository {
  final _prefs = SharedPreferencesAsync();

  /// Speicher für den Abgleich der Familie und den des eigenen Kontos.
  late final SyncStore family = _Part(this, personal: false);
  late final SyncStore personal = _Part(this, personal: true);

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

  /// Alle Daten, auch die persönlichen.
  Future<AppData> load() async => AppData.join(
      family: await family.load(), personal: await personal.load());

  Future<void> saveAll(AppData data) async {
    // Zuerst der Teil, in den eine Liste umzieht: Bricht es dazwischen ab, ist
    // sie doppelt da statt verloren.
    final before = await personal.load();
    final leaves = before.lists.any((l) => data.list(l.id) == null);
    for (final part in leaves ? [family, personal] : [personal, family]) {
      await part.saveAll(data);
    }
  }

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

/// Der gemeinsame oder der persönliche Teil der Daten.
class _Part implements SyncStore {
  _Part(this._repo, {required this._personal});

  final Repository _repo;
  final bool _personal;

  SharedPreferencesAsync get _prefs => _repo._prefs;

  /// Sync-Zustand (Code, Server, Snapshot), siehe lib/sync/.
  String get _kSync => _personal ? 'personal.sync' : 'sync';

  String _key(Kind kind) =>
      '${_personal ? 'personal' : 'data'}.${kind.prefix}';

  Iterable<Kind> get _kinds =>
      _personal ? const [Kind.list, Kind.item, Kind.past] : Kind.values;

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
    final part = data.part(personal: _personal);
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
