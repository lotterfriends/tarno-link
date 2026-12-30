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
  const ImportException(this.message, {this.limited = false});
  final String message;

  /// Der Server nimmt gerade keine weiteren Abrufe an.
  final bool limited;

  @override
  String toString() => message;
}

/// Lädt das Rezept der Seite [url], noch ohne es zu speichern.
Future<Recipe> importRecipe(AppState state, Uri url) async {
  final fetch = pageFetch(state);
  final page = await fetch(url, FetchKind.recipe);
  final found = readRecipe(page.blocks, url);
  if (found == null) {
    throw const ImportException(
        'Auf dieser Seite steht kein Rezept in einer lesbaren Form.');
  }
  final (:recipe, :image) = found;
  String? photo;
  if (image != null) {
    try {
      final bytes = (await fetch(image, FetchKind.image, page: page.url)).bytes;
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

/// Die Android-App holt Seiten selbst. Browser erlauben das nicht, dort
/// übernimmt es der Server der Familie (server/src/web-fetch.ts).
PageFetch pageFetch(AppState state) =>
    canFetchPages ? fetchDirect : _viaServer(state);

PageFetch _viaServer(AppState state) {
  final account = state.sync.account;
  if (account == null) {
    throw const ImportException(
        'In der Webapp geht das nur mit einem Konto, weil der Server die Seite '
        'abruft.');
  }
  final client = AccountClient(state.sync.url!,
      serverKey: state.sync.serverKey, token: account.token);
  return (url, kind, {page}) async {
    try {
      final r = await client.call({
        'op': switch (kind) {
          FetchKind.recipe => 'fetch-recipe',
          FetchKind.images => 'fetch-images',
          FetchKind.image => 'fetch-image',
        },
        'url': '$url',
      });
      return (
        url: Uri.tryParse(r['url'] as String? ?? '') ?? url,
        blocks: (r['blocks'] as List? ?? const []).cast<String>(),
        tags: (r['tags'] as List? ?? const []).cast<String>(),
        bytes: r['data'] == null ? null : base64Decode(r['data'] as String),
      );
    } on AccountException catch (e) {
      throw ImportException(
          e.code == SyncErrorCode.badRequest
              ? 'Der Server kann das noch nicht. Bitte aktualisieren.'
              : e.message,
          limited: e.code == SyncErrorCode.rateLimited);
    }
  };
}
