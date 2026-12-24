// SPDX-License-Identifier: AGPL-3.0-or-later

import 'ankidroid_service.dart';
import 'study_scope_service.dart';

/// Decks and the study scope of the installation they came from.
class ScopedDecks {
  /// Key of the installation, as in [FlashcardAppDecks].
  final String app;
  final List<AnkiDroidDeck> decks;
  final StudyScope scope;

  const ScopedDecks({
    required this.app,
    required this.decks,
    required this.scope,
  });

  List<int> get deckIds => scope.filterDeckIds(decks.map((d) => d.id));

  /// Aggregated (learn / review / new) counts of the decks in scope.
  AnkiDroidCounts get counts {
    final allowed = deckIds.toSet();
    var learn = 0, review = 0, newC = 0;
    for (final deck in decks) {
      if (!allowed.contains(deck.id)) {
        continue;
      }
      learn += deck.learnCount;
      review += deck.reviewCount;
      newC += deck.newCount;
    }
    return AnkiDroidCounts(
      learnCount: learn,
      reviewCount: review,
      newCount: newC,
    );
  }
}

const _maxReads = 3;

/// Lists the decks with their matching scope; null while no app can be read.
///
/// Starts over if the app changes in between. Fails if it keeps changing:
/// empty counts would read as "nothing left to study".
Future<ScopedDecks?> readScopedDecks(
  AnkiDroidService anki,
  StudyScopeService scopes,
) async {
  for (var read = 0; read < _maxReads; read++) {
    final (:app, :decks) = await anki.listAppDecks();
    if (app == null) {
      return null;
    }
    final scope = await scopes.loadFor(app);
    if (scope != null) {
      return ScopedDecks(app: app, decks: decks, scope: scope);
    }
  }
  throw AnkiDroidUnavailable('The flashcard app changed while it was read');
}
