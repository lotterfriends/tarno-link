import 'dart:convert';

import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'sync/cross_tab_lock.dart';
import 'sync/sync_service.dart';

/// Persistenz über SharedPreferences (Android nativ, im Browser
/// localStorage): je Art von Eintrag eine JSON-Liste.
class Repository implements SyncStore {
  final _prefs = SharedPreferencesAsync();

  /// Sync-Zustand (Code, Server, Snapshot), siehe lib/sync/.
  static const _kSync = 'sync';

  /// Hell/dunkel (nur dieses Gerät); fehlt = wie das System.
  static const _kThemeMode = 'themeMode';

  /// Schalter nur für dieses Gerät, siehe die gleichnamigen in AppState.
  static const kLocalOnly = 'localOnly';
  static const kNotify = 'notify';

  static String _key(Kind kind) => 'data.${kind.prefix}';

  Future<void> _lock = Future.value();

  /// Führt [action] exklusiv aus (App-Änderungen und Sync nacheinander,
  /// im Browser auch über mehrere Tabs hinweg).
  @override
  Future<T> exclusive<T>(Future<T> Function() action) {
    final result =
        _lock.then((_) => crossTabLock('tarno-link-data', action));
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  Future<AppData> load() async {
    final data = AppData();
    for (final kind in Kind.values) {
      final raw = await _prefs.getString(_key(kind));
      if (raw == null) continue;
      for (final j in jsonDecode(raw) as List) {
        data.put(kind.fromJson(j as Map<String, dynamic>));
      }
    }
    return data;
  }

  @override
  Future<void> saveAll(AppData data) async {
    for (final kind in Kind.values) {
      final raw = jsonEncode(
          [for (final e in data.table(kind).values) e.toJson()]);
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

  Future<bool> loadFlag(String key) async =>
      await _prefs.getBool(key) ?? false;

  Future<void> saveFlag(String key, bool on) => _prefs.setBool(key, on);

  Future<ThemeMode> loadThemeMode() async =>
      ThemeMode.values.asNameMap()[await _prefs.getString(_kThemeMode)] ??
      ThemeMode.system;

  Future<void> saveThemeMode(ThemeMode mode) =>
      _prefs.setString(_kThemeMode, mode.name);
}
