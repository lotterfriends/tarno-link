import 'sync/sync_records.dart';

/// Was nicht jedes Konto darf. Neue Einschränkungen gehören nur hierher.
///
/// [manageFamily] setzt auch der Server durch. Alles andere prüft allein die
/// App: Die Inhalte sind verschlüsselt, der Server kann sie nicht unterscheiden.
enum Permission {
  /// Konten einladen, entfernen, Rollen ändern.
  manageFamily,

  /// Kinder anlegen, bearbeiten, löschen.
  manageChildren,
}

const _childMay = <Permission>{};

extension RolePermissions on Role {
  bool can(Permission p) => this == Role.parent || _childMay.contains(p);
}
