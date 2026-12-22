import 'dart:io';

import 'package:flutter/services.dart';

import 'flashcard_app.dart';
import 'study_scope_service.dart';

/// A single deck as exposed by AnkiDroid's ContentProvider, with the live
/// counts AnkiDroid would show in its own deck list.
class AnkiDroidDeck {
  final int id;
  final String name;

  /// Cards currently in a learning/relearning step.
  final int learnCount;

  /// Reviews due today.
  final int reviewCount;

  /// New cards available today (already capped by AnkiDroid's per-deck limit).
  final int newCount;

  const AnkiDroidDeck({
    required this.id,
    required this.name,
    required this.learnCount,
    required this.reviewCount,
    required this.newCount,
  });

  /// Full deck queue including today's new cards.
  int get totalDue => learnCount + reviewCount + newCount;

  /// Anki obligation (learning + to-review); excludes new.
  int get obligationDue => learnCount + reviewCount;

  factory AnkiDroidDeck.fromMap(Map<dynamic, dynamic> m) => AnkiDroidDeck(
        id: (m['id'] as num).toInt(),
        name: (m['name'] as String?) ?? '',
        learnCount: (m['learnCount'] as num?)?.toInt() ?? 0,
        reviewCount: (m['reviewCount'] as num?)?.toInt() ?? 0,
        newCount: (m['newCount'] as num?)?.toInt() ?? 0,
      );
}

/// Thrown when no flashcard app is usable or the permission isn't granted.
class AnkiDroidUnavailable implements Exception {
  final String message;
  AnkiDroidUnavailable(this.message);

  @override
  String toString() => 'AnkiDroidUnavailable: $message';
}

/// Decks with the key of the flashcard app they came from. Deck IDs mean
/// nothing in another app, so whatever is done with them names it.
typedef FlashcardAppDecks = ({String? app, List<AnkiDroidDeck> decks});

const FlashcardAppDecks kNoFlashcardAppDecks =
    (app: null, decks: <AnkiDroidDeck>[]);

/// Talks to AnkiDroid via the `com.ankiblock/ankidroid` MethodChannel.
///
/// Every method is a no-op / "false" on non-Android platforms so callers can
/// use the same API on iOS or desktop without conditional code.
class AnkiDroidService {
  static const _channel = MethodChannel('com.ankiblock/ankidroid');

  bool get _isSupportedPlatform => Platform.isAndroid;

  Future<bool> isInstalled() async {
    if (!_isSupportedPlatform) return false;
    try {
      final r = await _channel.invokeMethod<bool>('isInstalled');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> hasPermission() async {
    if (!_isSupportedPlatform) return false;
    try {
      final r = await _channel.invokeMethod<bool>('hasPermission');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Shows the system permission dialog. Resolves to `true` if granted.
  ///
  /// Throws [AnkiDroidUnavailable] when AnkiDroid isn't installed (caller
  /// should prompt the user to install it first).
  Future<bool> requestPermission() async {
    if (!_isSupportedPlatform) return false;
    try {
      final r = await _channel.invokeMethod<bool>('requestPermission');
      return r ?? false;
    } on PlatformException catch (e) {
      if (e.code == 'ANKIDROID_NOT_INSTALLED') {
        throw AnkiDroidUnavailable(e.message ?? 'AnkiDroid not installed');
      }
      return false;
    }
  }

  /// Opens AnkiDroid (or its Play Store listing as a fallback) so the user
  /// can install it or grant the permission from system settings.
  Future<bool> openAnkiDroid() async {
    if (!_isSupportedPlatform) return false;
    try {
      final r = await _channel.invokeMethod<bool>('openAnkiDroid');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the store or download page of [app].
  Future<bool> installFlashcardApp(FlashcardAppOption app) async {
    if (!_isSupportedPlatform) return false;
    try {
      final r = await _channel.invokeMethod<bool>(
        'installFlashcardApp',
        {'app': app.key},
      );
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens AnkiDroid's reviewer for [deckId] (native study UI with media).
  Future<bool> openAnkiDroidReviewer(int deckId) async {
    if (!_isSupportedPlatform) return false;
    try {
      final r = await _channel.invokeMethod<bool>(
        'openAnkiDroidReviewer',
        {'deckId': deckId},
      );
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<List<AnkiDroidDeck>> listDecks() async =>
      (await listAppDecks()).decks;

  /// The decks and the key of the app they were read from, in one answer:
  /// asking for the app separately could name another one after a switch.
  Future<FlashcardAppDecks> listAppDecks() async {
    if (!_isSupportedPlatform) {
      return kNoFlashcardAppDecks;
    }
    try {
      final result =
          await _channel.invokeMethod<Map<dynamic, dynamic>>('listDecks');
      if (result == null) {
        return kNoFlashcardAppDecks;
      }
      final decks = result['decks'] as List<dynamic>? ?? const [];
      return (
        app: result['app'] as String?,
        decks: decks
            .whereType<Map>()
            .map((m) => AnkiDroidDeck.fromMap(m))
            .toList(),
      );
    } on PlatformException catch (e) {
      throw _mapException(e);
    }
  }

  /// Aggregated (learn / review / new) counts across the decks selected by
  /// [scope]. Used by the Today screen, the study gate, and the deck picker.
  Future<AnkiDroidCounts> getCountsForScope(StudyScope scope) async {
    if (!_isSupportedPlatform) return AnkiDroidCounts.zero;
    final all = await listDecks();
    final allowed = scope.filterDeckIds(all.map((d) => d.id)).toSet();
    if (allowed.isEmpty) return AnkiDroidCounts.zero;
    var learn = 0, review = 0, newC = 0;
    for (final d in all) {
      if (!allowed.contains(d.id)) continue;
      learn += d.learnCount;
      review += d.reviewCount;
      newC += d.newCount;
    }
    return AnkiDroidCounts(
      learnCount: learn,
      reviewCount: review,
      newCount: newC,
    );
  }

  /// Which flashcard app (AnkiDroid or AnkiQuest) is in use, or why none is.
  Future<FlashcardAppState> getFlashcardApp() async {
    if (!_isSupportedPlatform) return FlashcardAppState.none;
    try {
      final r = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getFlashcardApp',
      );
      return FlashcardAppState.fromMap(r);
    } catch (_) {
      return FlashcardAppState.none;
    }
  }

  /// Uses [app] from now on. The native side pins the app's signing
  /// certificate; `false` means it is no longer installed or failed the check.
  Future<bool> chooseFlashcardApp(FlashcardAppOption app) async {
    if (!_isSupportedPlatform) return false;
    try {
      final r = await _channel.invokeMethod<bool>(
        'chooseFlashcardApp',
        {'app': app.key},
      );
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Convenience: are we ready to talk to the flashcard app right now?
  Future<AnkiDroidStatus> getStatus() async {
    final app = await getFlashcardApp();
    if (app.phase != FlashcardAppPhase.ready) {
      return AnkiDroidStatus(
        installed: false,
        permissionGranted: false,
        app: app,
      );
    }
    final granted = await hasPermission();
    return AnkiDroidStatus(
      installed: true,
      permissionGranted: granted,
      app: app,
    );
  }

  Exception _mapException(PlatformException e) {
    if (e.code == 'UNAVAILABLE' || e.code == 'ANKIDROID_NOT_INSTALLED') {
      return AnkiDroidUnavailable(e.message ?? e.code);
    }
    return e;
  }
}

class AnkiDroidStatus {
  /// A verified flashcard app is chosen.
  final bool installed;
  final bool permissionGranted;

  /// Which flashcard app is in use, or why none is.
  final FlashcardAppState app;

  const AnkiDroidStatus({
    required this.installed,
    required this.permissionGranted,
    this.app = FlashcardAppState.none,
  });

  bool get isReady => installed && permissionGranted;

  /// Apps are installed but the user has not picked one yet.
  bool get needsChoice => app.needsChoice;

  /// Name of the app in use: AnkiDroid or AnkiQuest.
  String get appLabel => app.label;
}

/// Aggregated study counts across one or more AnkiDroid decks.
class AnkiDroidCounts {
  final int learnCount;
  final int reviewCount;
  final int newCount;

  const AnkiDroidCounts({
    required this.learnCount,
    required this.reviewCount,
    required this.newCount,
  });

  static const zero =
      AnkiDroidCounts(learnCount: 0, reviewCount: 0, newCount: 0);

  /// Full Study Now–sized queue (learning + reviews + today's new).
  int get studyable => learnCount + reviewCount + newCount;

  /// Anki obligation for blocking: learning + to-review (excludes new).
  int get obligationDue => learnCount + reviewCount;

  /// Same shape the gate/today UI used to expect from the local DB
  /// (`due` = learn + review, `newCount` = new).
  ({int due, int newCount}) toDueNew() =>
      (due: obligationDue, newCount: newCount);
}
