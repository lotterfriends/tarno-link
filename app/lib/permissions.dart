import 'sync/sync_records.dart';

/// Was nicht jedes Konto darf. Neue Einschränkungen gehören nur hierher.
///
/// [manageFamily] und [parentLists] setzt auch der Server durch. Alles andere prüft allein die
/// App: Die Inhalte sind verschlüsselt, der Server kann sie nicht unterscheiden.
enum Permission {
  /// Konten einladen, entfernen, Rollen ändern.
  manageFamily,

  /// Kinder anlegen und löschen, Name, Bild und Farbe aller ändern.
  managePeople,

  /// Listen und Tagebücher nur für Eltern sehen und anlegen.
  parentLists,
}

const _childMay = <Permission>{};

extension RolePermissions on Role {
  bool can(Permission p) => this == Role.parent || _childMay.contains(p);
}
