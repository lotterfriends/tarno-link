import 'sync/sync_records.dart';

/// Was nicht jedes Konto darf. Neue Einschränkungen gehören nur hierher.
///
/// [manageFamily], [parentLists] und das Freigeben setzt auch der Server durch. Alles andere prüft allein die
/// App: Die Inhalte sind verschlüsselt, der Server kann sie nicht unterscheiden.
enum Permission {
  /// Konten einladen, entfernen, Rollen ändern, Zugänge für Home Assistant.
  manageFamily,

  /// Kinder anlegen und löschen, Name, Bild, Geburtstag und Farbe aller ändern.
  managePeople,

  /// Listen und Tagebücher nur für Eltern sehen und anlegen.
  parentLists,

  /// Module wie „Kochen“ für die ganze Familie ein- und ausschalten.
  manageModules,

  /// Haushaltsaufgaben und Level anlegen, ändern und löschen, Erledigtes
  /// anderer zurücknehmen.
  manageChores,

  /// Listen per Link freigeben und Freigaben zurückziehen.
  shareLists,
}

const _childMay = <Permission>{};

extension RolePermissions on Role {
  bool can(Permission p) => this == Role.parent || _childMay.contains(p);
}
