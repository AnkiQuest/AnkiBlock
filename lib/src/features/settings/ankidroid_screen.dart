import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/services/ankidroid_service.dart';
import '../../core/services/flashcard_app.dart';
import '../../core/theme/app_theme.dart';

/// Connection page for the AnkiDroid bridge.
///
/// Manages the install / permission / "we are connected" states. Deck scope
/// is managed from the home screen.
class AnkiDroidScreen extends ConsumerWidget {
  const AnkiDroidScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusAsync = ref.watch(ankiDroidStatusProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Flashcard app'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
      ),
      body: !Platform.isAndroid
          ? const _UnsupportedPlatform()
          : statusAsync.when(
              data: (status) => _Body(status: status),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
            ),
    );
  }
}

class _UnsupportedPlatform extends StatelessWidget {
  const _UnsupportedPlatform();
  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(24),
      child: Center(
        child: Text(
          'AnkiDroid and AnkiQuest are only available on Android.',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  final AnkiDroidStatus status;
  const _Body({required this.status});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      children: [
        const _SectionHeader(label: 'Connection'),
        _StatusTile(status: status),
        if (status.app.canChoose) ...[
          const _SectionHeader(label: 'Flashcard app'),
          for (final option in status.app.candidates)
            _AppOptionTile(
              option: option,
              selected: status.app.app == option,
              onTap: () => _choose(context, ref, option),
            ),
        ],
        if (status.needsChoice) ...[
          // Nothing to install or grant until the user picks an app.
        ] else if (!status.installed) ...[
          for (final option in FlashcardAppOption.all)
            ListTile(
              leading: const Icon(Icons.download_outlined),
              title: Text('Install ${option.label}'),
              subtitle: Text(
                option == FlashcardAppOption.ankiQuest
                    ? 'Opens its releases on GitHub. After installing, come '
                        'back here.'
                    : 'Opens the Play Store. After installing, come back here.',
              ),
              onTap: () => ref
                  .read(ankiDroidServiceProvider)
                  .installFlashcardApp(option),
            ),
        ] else if (!status.permissionGranted) ...[
          ListTile(
            leading: const Icon(Icons.lock_open),
            title: const Text('Grant database access'),
            subtitle: Text(
              'AnkiBlock needs the ${status.appLabel} READ_WRITE_DATABASE '
              'permission to read your decks and due counts.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _grant(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.open_in_new),
            title: Text('Open ${status.appLabel}'),
            subtitle: Text(
              'If the permission dialog never appears, open '
              '${status.appLabel} once to initialize its database, then come '
              'back.',
            ),
            onTap: () => ref.read(ankiDroidServiceProvider).openAnkiDroid(),
          ),
        ] else ...[
          ListTile(
            leading: const Icon(Icons.open_in_new),
            title: Text('Open ${status.appLabel}'),
            subtitle: const Text(
              'Study cards, add decks, edit notes, and sync with AnkiWeb.',
            ),
            onTap: () => ref.read(ankiDroidServiceProvider).openAnkiDroid(),
          ),
        ],
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Text(
            'How it works\n\n'
            'AnkiBlock talks to ${status.appLabel} via its public '
            'ContentProvider. All studying happens in ${status.appLabel} '
            '— AnkiBlock reads your due counts and opens the native '
            'reviewer when you tap Study or hit a blocked-app gate.',
            style: const TextStyle(color: AppTheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  /// Switches to [option], then asks for its database permission if needed.
  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    FlashcardAppOption option,
  ) async {
    final service = ref.read(ankiDroidServiceProvider);
    final ok = await service.chooseFlashcardApp(option);
    ref.invalidate(ankiDroidStatusProvider);
    ref.invalidate(flashcardAppDecksProvider);
    ref.invalidate(studyCountsProvider);
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${option.label} could not be verified.')),
      );
      return;
    }
    await _grant(context, ref);
  }

  Future<void> _grant(BuildContext context, WidgetRef ref) async {
    final service = ref.read(ankiDroidServiceProvider);
    try {
      final granted = await service.requestPermission();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            granted
                ? 'Connected.'
                : 'Permission denied. You can grant it later in Android settings.',
          ),
        ),
      );
    } on AnkiDroidUnavailable catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
    ref.invalidate(ankiDroidStatusProvider);
    ref.invalidate(flashcardAppDecksProvider);
    ref.invalidate(studyCountsProvider);
  }
}

class _StatusTile extends ConsumerWidget {
  final AnkiDroidStatus status;
  const _StatusTile({required this.status});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (icon, color, title, subtitle) = switch (status) {
      AnkiDroidStatus(needsChoice: true) => (
        Icons.help_outline,
        AppTheme.warning,
        'Choose a flashcard app',
        'Pick AnkiDroid or AnkiQuest below to connect AnkiBlock.',
      ),
      AnkiDroidStatus(
        app: FlashcardAppState(phase: FlashcardAppPhase.unverified),
      ) => (
        Icons.gpp_maybe_outlined,
        AppTheme.warning,
        'AnkiDroid could not be verified',
        'The app answering for AnkiDroid is not signed with its release key, '
            'so AnkiBlock does not use it.',
      ),
      AnkiDroidStatus(installed: false) => (
        Icons.cancel_outlined,
        AppTheme.onSurfaceVariant,
        'AnkiDroid not installed',
        'Install it from the Play Store to enable AnkiBlock.',
      ),
      AnkiDroidStatus(installed: true, permissionGranted: false) => (
        Icons.lock_outline,
        AppTheme.warning,
        'Permission required',
        '${status.appLabel} is installed but has not granted us database '
            'access yet.',
      ),
      AnkiDroidStatus(installed: true, permissionGranted: true) => (
        Icons.check_circle_outline,
        AppTheme.success,
        'Connected',
        'AnkiBlock can read your decks and open the ${status.appLabel} '
            'reviewer.',
      ),
    };
    return ListTile(
      leading: Icon(icon, color: color, size: 32),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: IconButton(
        icon: const Icon(Icons.refresh),
        tooltip: 'Re-check',
        onPressed: () {
          ref.invalidate(ankiDroidStatusProvider);
          ref.invalidate(flashcardAppDecksProvider);
          ref.invalidate(studyCountsProvider);
        },
      ),
    );
  }
}

/// One installed flashcard app the user can pick.
class _AppOptionTile extends StatelessWidget {
  final FlashcardAppOption option;
  final bool selected;
  final VoidCallback onTap;
  const _AppOptionTile({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: selected ? AppTheme.accent : AppTheme.onSurfaceVariant,
      ),
      title: Text(option.label),
      onTap: onTap,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  const _SectionHeader({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        label.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppTheme.onSurfaceVariant,
              letterSpacing: 1,
            ),
      ),
    );
  }
}
