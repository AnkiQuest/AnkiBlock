// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the native side found out about the flashcard app (AnkiDroid or
/// AnkiQuest). Mirrors `FlashcardAppState` in `FlashcardApp.kt`.
enum FlashcardAppPhase {
  /// Neither app is installed.
  none,

  /// AnkiDroid's provider answered but is not signed with AnkiDroid's key.
  unverified,

  /// Installed apps exist, but the user has to pick one.
  needsChoice,

  /// An app is chosen and verified.
  ready,
}

/// One flashcard app the user can choose.
class FlashcardAppOption {
  /// Name of the Kotlin enum entry, e.g. `ANKIDROID`; sent back to choose it.
  final String key;

  /// Name shown to the user, from the installed app's label.
  final String label;

  const FlashcardAppOption({required this.key, required this.label});

  factory FlashcardAppOption.fromMap(Map<dynamic, dynamic> m) =>
      FlashcardAppOption(
        key: m['key'] as String,
        label: (m['label'] as String?) ?? (m['key'] as String),
      );

  static const ankiDroid =
      FlashcardAppOption(key: 'ANKIDROID', label: 'AnkiDroid');
  static const ankiQuest =
      FlashcardAppOption(key: 'ANKIQUEST', label: 'AnkiQuest');

  /// Every app AnkiBlock works with, offered for install when none is.
  static const all = [ankiDroid, ankiQuest];

  @override
  bool operator ==(Object other) =>
      other is FlashcardAppOption && other.key == key && other.label == label;

  @override
  int get hashCode => Object.hash(key, label);
}

/// The flashcard app in use, or why none is.
class FlashcardAppState {
  static const defaultLabel = 'AnkiDroid';

  final FlashcardAppPhase phase;

  /// Set only when [phase] is [FlashcardAppPhase.ready].
  final FlashcardAppOption? app;

  /// Key of the installation of [app] in use; its decks and the scope saved
  /// for them name it. Another one after the app was removed and installed
  /// again, the same one after an update.
  final String? installation;

  /// Installed apps that passed the provider check.
  final List<FlashcardAppOption> candidates;

  const FlashcardAppState({
    required this.phase,
    this.app,
    this.installation,
    this.candidates = const [],
  });

  static const none = FlashcardAppState(phase: FlashcardAppPhase.none);

  /// Reads the map `getFlashcardApp` returns; anything unreadable is [none].
  factory FlashcardAppState.fromMap(Map<dynamic, dynamic>? m) {
    if (m == null) return none;
    final phase = switch (m['state']) {
      'unverified' => FlashcardAppPhase.unverified,
      'needsChoice' => FlashcardAppPhase.needsChoice,
      'ready' => FlashcardAppPhase.ready,
      _ => FlashcardAppPhase.none,
    };
    final app = m['app'];
    final candidates = m['candidates'];
    return FlashcardAppState(
      phase: phase,
      app: app is Map ? FlashcardAppOption.fromMap(app) : null,
      installation: m['installation'] as String?,
      candidates: candidates is List
          ? candidates
              .whereType<Map>()
              .map(FlashcardAppOption.fromMap)
              .toList()
          : const [],
    );
  }

  bool get needsChoice => phase == FlashcardAppPhase.needsChoice;

  /// Whether the settings page offers a choice at all.
  bool get canChoose => needsChoice || candidates.length > 1;

  /// Name of the app in use, AnkiDroid's while none is chosen.
  String get label => app?.label ?? defaultLabel;
}
