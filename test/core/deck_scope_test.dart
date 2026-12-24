import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ankiblock/src/core/di/providers.dart';
import 'package:ankiblock/src/core/services/ankidroid_service.dart';
import 'package:ankiblock/src/core/services/flashcard_app.dart';
import 'package:ankiblock/src/core/services/study_launcher.dart';
import 'package:ankiblock/src/core/services/study_scope_service.dart';
import 'package:ankiblock/src/core/utils/deck_scope_format.dart';

AnkiDroidDeck _deck(int id, String name, {int due = 0}) {
  final learn = due ~/ 3;
  final review = due ~/ 3;
  final newC = due - learn - review;
  return AnkiDroidDeck(
    id: id,
    name: name,
    learnCount: learn,
    reviewCount: review,
    newCount: newC,
  );
}

class _FakeFlashcardApp extends AnkiDroidService {
  FlashcardAppOption selected = FlashcardAppOption.ankiDroid;
  bool allowChoice = true;

  /// When the selected app was first installed; an update keeps it.
  int installedAt = 0;

  String get installation =>
      installedAt == 0 ? selected.key : '${selected.key}@$installedAt';

  /// Cards due in deck 2 of the selected app.
  int due = 0;

  /// Runs after the status is read and before the decks are.
  void Function()? beforeDecks;

  /// Runs once the decks are read, before anything else is.
  void Function()? afterDecks;

  @override
  Future<FlashcardAppDecks> listAppDecks() async {
    beforeDecks?.call();
    final listed = (
      app: installation,
      decks: [_deck(2, selected.key, due: due)],
    );
    afterDecks?.call();
    return listed;
  }

  @override
  Future<FlashcardAppState> getFlashcardApp() async => FlashcardAppState(
        phase: FlashcardAppPhase.ready,
        app: selected,
        installation: installation,
        candidates: FlashcardAppOption.all,
      );

  @override
  Future<AnkiDroidStatus> getStatus() async => AnkiDroidStatus(
        installed: true,
        permissionGranted: true,
        app: await getFlashcardApp(),
      );

  @override
  Future<bool> chooseFlashcardApp(FlashcardAppOption app) async {
    if (!allowChoice) {
      return false;
    }
    selected = app;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('study scope for the selected flashcard app', () {
    late _FakeFlashcardApp bridge;
    late ProviderContainer container;
    late StudyScopeService service;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      bridge = _FakeFlashcardApp();
      container = ProviderContainer(overrides: [
        ankiDroidServiceProvider.overrideWithValue(bridge),
      ]);
      service = container.read(studyScopeServiceProvider);
    });
    tearDown(() => container.dispose());

    Future<StudyScope> loadScope() {
      container.invalidate(studyScopeProvider);
      return container.read(studyScopeProvider.future);
    }

    Future<StudyScope> switchApp(FlashcardAppOption option) async {
      expect(await bridge.chooseFlashcardApp(option), isTrue);
      container.invalidate(ankiDroidStatusProvider);
      return loadScope();
    }

    test('single deck stays with its own app even when another deck has the same ID', () async {
      await loadScope();
      await service.setMode(StudyScopeMode.single, app: bridge.selected.key);
      await service.setActiveDeck(2, app: bridge.selected.key);
      expect((await loadScope()).filterDeckIds([1, 2, 3]), [2]);

      final other = await switchApp(FlashcardAppOption.ankiQuest);
      expect(other.activeDeckId, isNull);
      expect(other.filterDeckIds([2, 7]), [2, 7]);
      await service.setMode(StudyScopeMode.single, app: bridge.selected.key);
      await service.setActiveDeck(7, app: bridge.selected.key);

      final original = await switchApp(FlashcardAppOption.ankiDroid);
      expect(original.filterDeckIds([1, 2, 3]), [2]);
      final restored = await switchApp(FlashcardAppOption.ankiQuest);
      expect(restored.filterDeckIds([2, 7]), [7]);
    });

    test('disabled decks stay with their own app', () async {
      await loadScope();
      await service.setDeckEnabled(2, false, app: bridge.selected.key);
      expect((await loadScope()).filterDeckIds([1, 2, 3]), [1, 3]);

      final other = await switchApp(FlashcardAppOption.ankiQuest);
      expect(other.disabledDeckIds, isEmpty);
      expect(other.filterDeckIds([2, 7]), [2, 7]);
      await service.setDeckEnabled(7, false, app: bridge.selected.key);

      final original = await switchApp(FlashcardAppOption.ankiDroid);
      expect(original.filterDeckIds([1, 2, 3]), [1, 3]);
      final restored = await switchApp(FlashcardAppOption.ankiQuest);
      expect(restored.filterDeckIds([2, 7]), [2]);
    });

    test('a choice from the old deck list is not saved for the new app', () async {
      await loadScope();
      final listed = await container.read(flashcardAppDecksProvider.future);
      expect(listed.app, FlashcardAppOption.ankiDroid.key);
      expect(await bridge.chooseFlashcardApp(FlashcardAppOption.ankiQuest), isTrue);

      final app = listed.app!;
      expect(await service.setDeckEnabled(2, false, app: app), isFalse);
      expect(await service.setActiveDeck(2, app: app), isFalse);
      expect(await service.disableAll([1, 2], app: app), isFalse);

      container.invalidate(ankiDroidStatusProvider);
      final other = await loadScope();
      expect(other.disabledDeckIds, isEmpty);
      expect(other.activeDeckId, isNull);
      final reloaded = await container.read(flashcardAppDecksProvider.future);
      expect(reloaded.app, FlashcardAppOption.ankiQuest.key);
    });

    test('a deck list names the app it was read from after a switch', () async {
      final status = await container.read(ankiDroidStatusProvider.future);
      expect(status.app.app, FlashcardAppOption.ankiDroid);
      bridge.beforeDecks = () => bridge.selected = FlashcardAppOption.ankiQuest;

      final listed = await container.read(flashcardAppDecksProvider.future);

      expect(listed.decks.single.name, FlashcardAppOption.ankiQuest.key);
      expect(listed.app, FlashcardAppOption.ankiQuest.key);
    });

    test('a scope is not combined with the decks of another app', () async {
      await loadScope();
      await service.setDeckEnabled(2, false, app: bridge.selected.key);
      final listed = await container.read(flashcardAppDecksProvider.future);
      final scope = await service.loadFor(listed.app!);
      expect(scope!.filterDeckIds([2, 7]), [7]);

      expect(await bridge.chooseFlashcardApp(FlashcardAppOption.ankiQuest), isTrue);

      expect(await service.loadFor(listed.app!), isNull);
    });

    test('an app installed again starts with every deck', () async {
      bridge.installedAt = 1;
      final old = bridge.installation;
      expect(await service.setMode(StudyScopeMode.single, app: old), isTrue);
      expect(await service.setActiveDeck(2, app: old), isTrue);

      // An update keeps the installation and the choice.
      expect((await switchApp(bridge.selected)).filterDeckIds([2, 7]), [2]);

      bridge.installedAt = 5;
      final fresh = await switchApp(bridge.selected);
      expect(fresh.activeDeckId, isNull);
      expect(fresh.filterDeckIds([2, 7]), [2, 7]);
    });

    test('a deck list from before a reinstall is refused', () async {
      bridge.installedAt = 1;
      final listed = await container.read(flashcardAppDecksProvider.future);
      expect(await service.loadFor(listed.app!), isNotNull);

      bridge.installedAt = 5;

      expect(await service.loadFor(listed.app!), isNull);
      expect(await service.setDeckEnabled(2, false, app: listed.app!), isFalse);
      expect((await loadScope()).disabledDeckIds, isEmpty);
    });

    test('migrated settings stay with the installation they moved to', () async {
      SharedPreferences.setMockInitialValues({
        'ankidroid_scope_mode': 'single',
        'ankidroid_scope_active_deck_id': 2,
      });
      bridge.installedAt = 1;
      expect((await loadScope()).activeDeckId, 2);
      expect((await loadScope()).activeDeckId, 2);

      bridge.installedAt = 5;
      expect((await loadScope()).activeDeckId, isNull);
    });

    /// AnkiDroid leaves out its deck 2, AnkiQuest counts its own deck 2.
    Future<void> excludeAnkiDroidDeck() async {
      await loadScope();
      await service.setDeckEnabled(2, false, app: bridge.installation);
      await loadScope();
      bridge.due = 9;
      expect(
        (await container.read(studyCountsProvider.future)).studyable,
        0,
      );
      container.invalidate(studyCountsProvider);
    }

    void switchToAnkiQuest() {
      bridge.selected = FlashcardAppOption.ankiQuest;
      bridge.due = 30;
    }

    test('counts use the scope of the app the decks came from', () async {
      await excludeAnkiDroidDeck();
      bridge.beforeDecks = switchToAnkiQuest;

      final counts = await container.read(studyCountsProvider.future);

      expect(counts.studyable, 30);
    });

    test('counts start over if the app changes after its decks are read', () async {
      await excludeAnkiDroidDeck();
      bridge.afterDecks = switchToAnkiQuest;

      final counts = await container.read(studyCountsProvider.future);

      expect(counts.studyable, 30);
    });

    test('legacy preferences migrate once to the verified app', () async {
      SharedPreferences.setMockInitialValues({
        'ankidroid_scope_mode': 'single',
        'ankidroid_scope_active_deck_id': 2,
        'ankidroid_scope_disabled_deck_ids': '[3]',
      });
      expect((await loadScope()).activeDeckId, 2);

      final other = await switchApp(FlashcardAppOption.ankiQuest);
      expect(other.activeDeckId, isNull);
      expect(other.disabledDeckIds, isEmpty);

      final original = await switchApp(FlashcardAppOption.ankiDroid);
      expect(original.activeDeckId, 2);
      expect(original.disabledDeckIds, {3});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('ankidroid_scope_mode'), isFalse);
      expect(prefs.containsKey('ankidroid_scope_active_deck_id'), isFalse);
      expect(prefs.containsKey('ankidroid_scope_disabled_deck_ids'), isFalse);
    });

    test('failed app choice keeps the original scope', () async {
      await loadScope();
      await service.setDeckEnabled(2, false, app: bridge.selected.key);
      bridge.allowChoice = false;
      expect(await bridge.chooseFlashcardApp(FlashcardAppOption.ankiQuest), isFalse);
      container.invalidate(ankiDroidStatusProvider);
      expect((await loadScope()).filterDeckIds([1, 2, 3]), [1, 3]);
    });
  });

  group('StudyScope.filterDeckIds', () {
    test('multi excludes disabled decks', () {
      const scope = StudyScope(
        mode: StudyScopeMode.multi,
        disabledDeckIds: {2},
        activeDeckId: null,
      );
      expect(scope.filterDeckIds([1, 2, 3]), [1, 3]);
    });

    test('single returns only active deck', () {
      const scope = StudyScope(
        mode: StudyScopeMode.single,
        disabledDeckIds: {},
        activeDeckId: 2,
      );
      expect(scope.filterDeckIds([1, 2, 3]), [2]);
    });

    test('single with no active deck returns empty', () {
      const scope = StudyScope(
        mode: StudyScopeMode.single,
        disabledDeckIds: {},
        activeDeckId: null,
      );
      expect(scope.filterDeckIds([1, 2, 3]), isEmpty);
    });

    test('all mode includes every deck', () {
      const scope = StudyScope(
        mode: StudyScopeMode.all,
        disabledDeckIds: {99},
        activeDeckId: null,
      );
      expect(scope.filterDeckIds([1, 2, 3]), [1, 2, 3]);
    });
  });

  group('resolveLaunchDeckId', () {
    final decks = [
      _deck(1, 'Japanese', due: 30),
      _deck(2, 'Spanish', due: 5),
      _deck(3, 'History', due: 12),
    ];

    test('picks highest due in multi mode', () {
      const scope = StudyScope(
        mode: StudyScopeMode.multi,
        disabledDeckIds: {},
        activeDeckId: null,
      );
      expect(
        resolveLaunchDeckId(scope, decks, [1, 2, 3]),
        1,
      );
    });

    test('uses active deck in single mode', () {
      const scope = StudyScope(
        mode: StudyScopeMode.single,
        disabledDeckIds: {},
        activeDeckId: 2,
      );
      expect(
        resolveLaunchDeckId(scope, decks, [2]),
        2,
      );
    });
  });

  group('formatDeckStudySummary', () {
    final decks = [
      _deck(1, 'A'),
      _deck(2, 'B'),
      _deck(3, 'C'),
      _deck(4, 'D'),
    ];

    test('empty selection', () {
      const scope = StudyScope(
        mode: StudyScopeMode.multi,
        disabledDeckIds: {1, 2, 3, 4},
        activeDeckId: null,
      );
      expect(formatDeckStudySummary(scope, decks), 'No decks selected');
    });

    test('single deck shows name', () {
      const scope = StudyScope(
        mode: StudyScopeMode.multi,
        disabledDeckIds: {2, 3, 4},
        activeDeckId: null,
      );
      expect(formatDeckStudySummary(scope, decks), 'A');
    });

    test('many decks shows count summary', () {
      const scope = StudyScope(
        mode: StudyScopeMode.multi,
        disabledDeckIds: {},
        activeDeckId: null,
      );
      expect(formatDeckStudySummary(scope, decks), 'All 4 decks');
    });
  });

  group('formatLaunchDeckHint', () {
    test('empty when one deck selected', () {
      const scope = StudyScope(
        mode: StudyScopeMode.multi,
        disabledDeckIds: {2},
        activeDeckId: null,
      );
      final decks = [_deck(1, 'Japanese', due: 10), _deck(2, 'Spanish')];
      expect(formatLaunchDeckHint(scope, decks), '');
    });

    test('shows launch deck when multiple selected', () {
      const scope = StudyScope(
        mode: StudyScopeMode.multi,
        disabledDeckIds: {},
        activeDeckId: null,
      );
      final decks = [
        _deck(1, 'Japanese', due: 30),
        _deck(2, 'Spanish', due: 5),
      ];
      expect(formatLaunchDeckHint(scope, decks), 'Opens Japanese');
    });
  });

  group('countDueInScope', () {
    test('sums learning+reviews across enabled decks (excludes new)', () {
      const scope = StudyScope(
        mode: StudyScopeMode.multi,
        disabledDeckIds: {2},
        activeDeckId: null,
      );
      final decks = [
        const AnkiDroidDeck(
          id: 1,
          name: 'A',
          learnCount: 4,
          reviewCount: 6,
          newCount: 20,
        ),
        const AnkiDroidDeck(
          id: 2,
          name: 'B',
          learnCount: 50,
          reviewCount: 49,
          newCount: 0,
        ),
        const AnkiDroidDeck(
          id: 3,
          name: 'C',
          learnCount: 1,
          reviewCount: 4,
          newCount: 10,
        ),
      ];
      // Enabled: A + C → (4+6) + (1+4) = 15
      expect(countDueInScope(scope, decks), 15);
    });
  });
}
