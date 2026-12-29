import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../models.dart';
import '../photo.dart';
import '../sync/account_client.dart';
import '../sync/sync_protocol.dart';
import 'page_fetch.dart';
import 'recipe_page.dart';

/// Fehler beim Übernehmen, mit Text für die Anzeige.
class ImportException implements Exception {
  const ImportException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Lädt das Rezept der Seite [url], noch ohne es zu speichern.
///
/// Die Android-App holt die Seite selbst. Browser erlauben das nicht, dort
/// übernimmt es der Server der Familie (server/src/web-fetch.ts).
Future<Recipe> importRecipe(AppState state, Uri url) async {
  final fetch = canFetchPages ? fetchDirect : _viaServer(state);
  final page = await fetch(url, image: false);
  final found = readRecipe(page.blocks, url);
  if (found == null) {
    throw const ImportException(
        'Auf dieser Seite steht kein Rezept in einer lesbaren Form.');
  }
  final (:recipe, :image) = found;
  String? photo;
  if (image != null) {
    try {
      final bytes = (await fetch(image, image: true)).bytes;
      photo = bytes == null ? null : await preparePhoto(bytes, recipePhoto);
    } on ImportException catch (e) {
      // Ohne Bild ist das Rezept immer noch nützlich.
      debugPrint('Bild des Rezepts: $e');
    }
  }
  return Recipe(
    id: recipe.id,
    sort: recipe.sort,
    name: recipe.name,
    servings: recipe.servings,
    minutes: recipe.minutes,
    ingredients: recipe.ingredients,
    steps: recipe.steps,
    source: recipe.source,
    photo: photo,
  );
}

PageFetch _viaServer(AppState state) {
  final account = state.sync.account;
  if (account == null) {
    throw const ImportException(
        'In der Webapp geht das nur mit einem Konto, weil der Server die Seite '
        'abruft.');
  }
  final client = AccountClient(state.sync.url!,
      serverKey: state.sync.serverKey, token: account.token);
  return (url, {required image}) async {
    try {
      final r = await client.call(
          {'op': image ? 'fetch-image' : 'fetch-recipe', 'url': '$url'});
      return (
        blocks: (r['blocks'] as List? ?? const []).cast<String>(),
        bytes: r['data'] == null ? null : base64Decode(r['data'] as String),
      );
    } on AccountException catch (e) {
      throw ImportException(e.code == SyncErrorCode.badRequest
          ? 'Der Server kann noch keine Rezepte abrufen. Bitte aktualisieren.'
          : e.message);
    }
  };
}
