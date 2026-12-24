import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'flashcard_app.dart';

/// How AnkiBlock decides which AnkiDroid cards to study.
///
/// * [all]    — no filter, every deck contributes its due cards
///              (mirrors AnkiDroid's "study all decks" home behavior).
/// * [multi]  — user toggles individual decks on/off; cards are aggregated
///              across whichever are currently enabled. **Default.**
/// * [single] — exactly one deck is active at a time. The user picks it
///              from the AnkiDroid deck list.
enum StudyScopeMode { all, multi, single }

extension StudyScopeModeX on StudyScopeMode {
  String get storageKey => switch (this) {
        StudyScopeMode.all => 'all',
        StudyScopeMode.multi => 'multi',
        StudyScopeMode.single => 'single',
      };

  static StudyScopeMode fromStorageKey(String? raw) => switch (raw) {
        'all' => StudyScopeMode.all,
        'single' => StudyScopeMode.single,
        _ => StudyScopeMode.multi,
      };
}

/// Snapshot of the user's study-scope preferences. Immutable, cheap to pass
/// through Riverpod.
class StudyScope {
  /// Which selection strategy is in effect.
  final StudyScopeMode mode;

  /// In [StudyScopeMode.multi]: decks the user has explicitly disabled.
  /// Empty set means "all enabled" (the sane default after first connect).
  final Set<int> disabledDeckIds;

  /// In [StudyScopeMode.single]: the active deck. `null` means the user has
  /// not picked one yet.
  final int? activeDeckId;

  const StudyScope({
    required this.mode,
    required this.disabledDeckIds,
    required this.activeDeckId,
  });

  static const initial = StudyScope(
    mode: StudyScopeMode.multi,
    disabledDeckIds: <int>{},
    activeDeckId: null,
  );

  /// Apply this scope to a deck listing returned by AnkiDroid. The returned
  /// list preserves the input order and is what AnkiBlock should aggregate
  /// study cards from.
  List<int> filterDeckIds(Iterable<int> all) {
    switch (mode) {
      case StudyScopeMode.all:
        return all.toList();
      case StudyScopeMode.multi:
        return all.where((id) => !disabledDeckIds.contains(id)).toList();
      case StudyScopeMode.single:
        if (activeDeckId == null) return const [];
        return all.where((id) => id == activeDeckId).toList();
    }
  }

  StudyScope copyWith({
    StudyScopeMode? mode,
    Set<int>? disabledDeckIds,
    int? activeDeckId,
    bool clearActiveDeckId = false,
  }) {
    return StudyScope(
      mode: mode ?? this.mode,
      disabledDeckIds: disabledDeckIds ?? this.disabledDeckIds,
      activeDeckId:
          clearActiveDeckId ? null : (activeDeckId ?? this.activeDeckId),
    );
  }
}

/// Persists one [StudyScope] per installation of a verified flashcard app
/// ([FlashcardAppState.installation]). Removing the app and installing it
/// again makes another one: its decks may be others under the same IDs.
class StudyScopeService {
  static const _kScopes = 'ankidroid_scopes';
  static const _kMode = 'ankidroid_scope_mode';
  static const _kDisabledDeckIds = 'ankidroid_scope_disabled_deck_ids';
  static const _kActiveDeckId = 'ankidroid_scope_active_deck_id';

  final Future<FlashcardAppState> Function() _currentApp;
  Future<void> _pending = Future<void>.value();

  StudyScopeService(this._currentApp);

  /// Capture the installation in use once for each operation and serialize storage
  /// updates so concurrent operations cannot overwrite the other app's scope.
  Future<T?> _withScopes<T>(
    Future<T> Function(
      SharedPreferences prefs,
      Map<String, dynamic> scopes,
      String key,
    ) operation,
  ) async {
    final state = await _currentApp();
    final key = state.installation;
    if (state.phase != FlashcardAppPhase.ready || key == null) {
      return null;
    }

    final previous = _pending;
    final done = Completer<void>();
    _pending = done.future;
    try {
      await previous;
      final prefs = await SharedPreferences.getInstance();
      final scopes = await _readScopes(prefs, key);
      return await operation(prefs, scopes, key);
    } finally {
      done.complete();
    }
  }

  Future<Map<String, dynamic>> _readScopes(
    SharedPreferences prefs,
    String installation,
  ) async {
    final raw = prefs.getString(_kScopes);
    if (raw != null) {
      try {
        return Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {
        return <String, dynamic>{};
      }
    }

    // Migrate the unbound settings once, to the installation in use. Any
    // other one starts with the default scope. Persist before removing the
    // old fields, so a failed migration cannot lose them.
    final legacy = _decodeScope({
      'mode': prefs.getString(_kMode),
      'activeDeckId': prefs.getInt(_kActiveDeckId),
      'disabledDeckIds': _decodeList(prefs.getString(_kDisabledDeckIds)),
    });
    final scopes = <String, dynamic>{installation: _encodeScope(legacy)};
    await _writeScopes(prefs, scopes);
    await prefs.remove(_kMode);
    await prefs.remove(_kDisabledDeckIds);
    await prefs.remove(_kActiveDeckId);
    return scopes;
  }

  List<dynamic> _decodeList(String? raw) {
    try {
      return raw == null ? [] : jsonDecode(raw) as List;
    } catch (_) {
      return [];
    }
  }

  StudyScope _decodeScope(dynamic raw) {
    if (raw is! Map) {
      return StudyScope.initial;
    }
    final mode = StudyScopeModeX.fromStorageKey(
      raw['mode'] is String ? raw['mode'] as String : null,
    );
    // All is equivalent to multi with every deck enabled.
    if (mode == StudyScopeMode.all) {
      return StudyScope.initial;
    }
    final disabled = raw['disabledDeckIds'];
    final active = raw['activeDeckId'];
    return StudyScope(
      mode: mode,
      disabledDeckIds: disabled is List
          ? disabled.whereType<num>().map((id) => id.toInt()).toSet()
          : <int>{},
      activeDeckId: active is num ? active.toInt() : null,
    );
  }

  Map<String, dynamic> _encodeScope(StudyScope scope) => {
        'mode': scope.mode.storageKey,
        'disabledDeckIds': scope.disabledDeckIds.toList(),
        'activeDeckId': scope.activeDeckId,
      };

  Future<void> _writeScopes(
    SharedPreferences prefs,
    Map<String, dynamic> scopes,
  ) async {
    if (!await prefs.setString(_kScopes, jsonEncode(scopes))) {
      throw StateError('Could not save study scope');
    }
  }

  Future<StudyScope> load() async {
    return await _withScopes<StudyScope>(
          (prefs, scopes, key) async => _decodeScope(scopes[key]),
        ) ??
        StudyScope.initial;
  }

  /// The scope of [app], the key of an installation; null if another one is
  /// in use now.
  Future<StudyScope?> loadFor(String app) => _withScopes<StudyScope?>(
        (prefs, scopes, key) async =>
            key == app ? _decodeScope(scopes[key]) : null,
      );

  /// Changes the scope of [app], the key of the installation whose decks the
  /// user saw while choosing. Returns false, and saves nothing, if another one
  /// is in use now.
  Future<bool> _update(
    String app,
    StudyScope Function(StudyScope) change,
  ) async {
    final saved = await _withScopes<bool>((prefs, scopes, key) async {
      if (key != app) {
        return false;
      }
      final current = _decodeScope(scopes[key]);
      scopes[key] = _encodeScope(change(current));
      await _writeScopes(prefs, scopes);
      return true;
    });
    if (saved == null) {
      throw StateError('No verified flashcard app');
    }
    return saved;
  }

  Future<bool> setMode(StudyScopeMode mode, {required String app}) =>
      _update(app, (current) => current.copyWith(mode: mode));

  Future<bool> setDeckEnabled(
    int deckId,
    bool enabled, {
    required String app,
  }) =>
      _update(app, (current) {
        final next = Set<int>.from(current.disabledDeckIds);
        if (enabled) {
          next.remove(deckId);
        } else {
          next.add(deckId);
        }
        return current.copyWith(disabledDeckIds: next);
      });

  Future<bool> setActiveDeck(int? deckId, {required String app}) => _update(
        app,
        (current) => current.copyWith(
          activeDeckId: deckId,
          clearActiveDeckId: deckId == null,
        ),
      );

  Future<bool> enableAll({required String app}) =>
      setDisabledDeckIds(<int>{}, app: app);

  Future<bool> disableAll(Iterable<int> allDeckIds, {required String app}) =>
      setDisabledDeckIds(allDeckIds.toSet(), app: app);

  Future<bool> setDisabledDeckIds(Set<int> ids, {required String app}) =>
      _update(app, (current) => current.copyWith(disabledDeckIds: ids));
}
