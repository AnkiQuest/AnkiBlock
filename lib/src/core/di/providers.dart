import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;

import '../database/database.dart';
import '../services/ankidroid_service.dart';
import '../services/apps_service.dart';
import '../services/permission_service.dart';
import '../services/scoped_decks.dart';
import '../services/study_scope_service.dart';
import '../services/support_prompt_service.dart';
import '../utils/study_day.dart';
import '../utils/study_progress.dart';
import '../utils/blocking_goal.dart';

// Database -------------------------------------------------------------------

final databaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError('Database must be overridden in main.dart');
});

// Services -------------------------------------------------------------------

final permissionServiceProvider = Provider<PermissionService>((ref) {
  return PermissionService();
});

/// Accessibility + optional usage state (Android). Powers the global
/// protection banner and permissions screen.
final protectionStatusProvider =
    FutureProvider<ProtectionStatus>((ref) async {
  final perm = ref.watch(permissionServiceProvider);
  return perm.getProtectionStatus();
});

/// Accessibility required for blocking; usage optional for screen-time stats.
final blockingPermissionsProvider =
    FutureProvider<({bool accessibility, bool usage})>((ref) async {
  final status = await ref.watch(protectionStatusProvider.future);
  return (accessibility: status.accessibility, usage: status.usage);
});

final appsServiceProvider = Provider<AppsService>((ref) {
  return AppsService();
});

final installedAppsProvider =
    AsyncNotifierProvider<InstalledAppsNotifier, List<InstalledApp>>(
  InstalledAppsNotifier.new,
);

class InstalledAppsNotifier extends AsyncNotifier<List<InstalledApp>> {
  @override
  Future<List<InstalledApp>> build() async {
    ref.keepAlive();

    ref.listen(blockingPermissionsProvider, (previous, next) {
      final wasUsage = previous?.value?.usage ?? false;
      final nowUsage = next.value?.usage ?? false;
      if (!wasUsage && nowUsage) {
        unawaited(refresh());
      }
    });

    final perms = await ref.watch(blockingPermissionsProvider.future);
    final cached = await _loadFromCache();
    if (cached.isNotEmpty) {
      if (perms.usage) {
        unawaited(refresh());
      }
      return cached;
    }
    return _fetchAndSave();
  }

  /// Re-scan installed apps from the OS. Keeps the previous list visible while
  /// loading when we already have data.
  Future<void> refresh() async {
    final result = await AsyncValue.guard(_fetchAndSave);
    if (!ref.mounted) return;
    // Keep a usable cached list on a failed background refresh.
    if (result.hasValue || !state.hasValue) {
      state = result;
    }
  }

  Future<List<InstalledApp>> _loadFromCache() async {
    final db = ref.read(databaseProvider);
    final rows = await db.getCachedInstalledApps();
    return rows.map((r) => r.toInstalledApp()).toList();
  }

  Future<List<InstalledApp>> _fetchAndSave() async {
    final apps = await ref.read(appsServiceProvider).listAppsWithUsage();
    final db = ref.read(databaseProvider);
    await db.replaceInstalledAppsCache(
      apps.map((a) => a.toCacheCompanion()).toList(),
    );
    return apps;
  }
}

// AnkiDroid integration ------------------------------------------------------

final ankiDroidServiceProvider = Provider<AnkiDroidService>((ref) {
  return AnkiDroidService();
});

/// Installed + permission state. Invalidate after the user returns from the
/// permission dialog or app settings to re-check.
final ankiDroidStatusProvider = FutureProvider<AnkiDroidStatus>((ref) async {
  return ref.watch(ankiDroidServiceProvider).getStatus();
});

/// Raw deck listing (with live counts) and the app it came from. Invalidate
/// this one to reload the decks.
final flashcardAppDecksProvider =
    FutureProvider<FlashcardAppDecks>((ref) async {
  final status = await ref.watch(ankiDroidStatusProvider.future);
  if (!status.isReady) {
    return kNoFlashcardAppDecks;
  }
  return ref.watch(ankiDroidServiceProvider).listAppDecks();
});

/// The decks of [flashcardAppDecksProvider], for display only.
final ankiDroidDecksProvider =
    FutureProvider<List<AnkiDroidDeck>>((ref) async {
  return (await ref.watch(flashcardAppDecksProvider.future)).decks;
});

// Study scope ----------------------------------------------------------------

final studyScopeServiceProvider = Provider<StudyScopeService>((ref) {
  return StudyScopeService(
    ref.watch(ankiDroidServiceProvider).getFlashcardApp,
  );
});

/// Current scope settings (mode + per-deck toggles). Invalidate after any
/// scope mutation to refresh dependent providers.
final studyScopeProvider = FutureProvider<StudyScope>((ref) async {
  // Refresh the scope whenever the selected app's status changes.
  final service = ref.watch(studyScopeServiceProvider);
  await ref.watch(ankiDroidStatusProvider.future);
  return service.load();
});

/// Aggregated (learn / review / new) across whichever AnkiDroid decks are
/// currently in scope. This is what Today, the gate, and the unlock-counter
/// all read.
final studyCountsProvider = FutureProvider<AnkiDroidCounts>((ref) async {
  final status = await ref.watch(ankiDroidStatusProvider.future);
  if (!status.isReady) return AnkiDroidCounts.zero;
  final anki = ref.watch(ankiDroidServiceProvider);
  final scopes = ref.watch(studyScopeServiceProvider);
  // Only to count again after a change. The scope to apply is read with the
  // decks: this one may be from the app used before.
  await ref.watch(studyScopeProvider.future);
  final scoped = await readScopedDecks(anki, scopes);
  return scoped?.counts ?? AnkiDroidCounts.zero;
});

// AnkiBlock-specific (blocker) data -----------------------------------------

final blockedAppsProvider = StreamProvider<List<BlockedApp>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllBlockedApps();
});

final activeBlockedAppsProvider = StreamProvider<List<BlockedApp>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchActiveBlockedApps();
});

final blockedWebsitesProvider = StreamProvider<List<BlockedWebsite>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllBlockedWebsites();
});

final activeBlockedWebsitesProvider =
    StreamProvider<List<BlockedWebsite>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchActiveBlockedWebsites();
});

final blockRuleProvider = StreamProvider<BlockRule?>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchBlockRule();
});

/// Whether the active study-mode goal is complete (learning+reviews cleared
/// or card-count goal met).
final blockingGoalCompleteProvider = Provider<bool>((ref) {
  final rule = ref.watch(blockRuleProvider).value;
  final mode = StudyMode.fromStorage(rule?.studyMode);
  final dailyGoal = rule?.dailyCardsGoal ?? 30;
  final reviewed =
      ref.watch(dailyStatsProvider(studyDayKey())).value?.cardsReviewed ??
          0;
  final due = ref.watch(studyCountsProvider).value?.obligationDue ?? 0;
  return isBlockingGoalComplete(
    mode: mode,
    dailyCardsGoal: dailyGoal,
    cardsReviewed: reviewed,
    obligationDue: due,
  );
});

/// Live daily stats for a given YYYY-MM-DD date.
final dailyStatsProvider =
    StreamProvider.family<DailyStat?, String>((ref, date) {
  final db = ref.watch(databaseProvider);
  return db.watchDailyStat(date);
});

/// Streak, weekly rollups, and recent daily stats for the progress sheet.
final studyProgressProvider = FutureProvider<StudyProgressOverview>((ref) async {
  ref.watch(dailyStatsProvider(studyDayKey()));
  final rule = await ref.watch(blockRuleProvider.future);
  final dailyGoal = rule?.dailyCardsGoal ?? 30;
  final db = ref.watch(databaseProvider);
  final rows = await db.getAllDailyStats();
  final byDate = {for (final row in rows) row.date: row};
  return buildStudyProgressOverview(
    dailyGoal: dailyGoal,
    statsByDate: byDate,
  );
});

/// Consecutive days the daily goal was met (3am study days).
final studyStreakProvider = FutureProvider<int>((ref) async {
  final overview = await ref.watch(studyProgressProvider.future);
  return overview.streak;
});

/// Live progress while a delegated AnkiDroid study session is running.
final delegatedSessionProgressProvider =
    StateProvider<DelegatedSessionProgress?>((ref) => null);

/// Cards already credited to today's ledger before this gate session (bout seed).
/// Progress listener must not count these again toward daily stats.
final delegatedProgressCreditFloorProvider = StateProvider<int>((ref) => 0);

// Support prompt --------------------------------------------------------------

final supportPromptServiceProvider = Provider<SupportPromptService>((ref) {
  return SupportPromptService();
});

final appLaunchCountProvider = StateProvider<int>((ref) => 0);

final supportPromptVisibleProvider = StateProvider<bool>((ref) => false);
