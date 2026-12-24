// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ankiblock/src/core/services/ankidroid_service.dart';
import 'package:ankiblock/src/core/services/flashcard_app.dart';

const _ankiDroid = FlashcardAppOption.ankiDroid;
const _ankiQuest = FlashcardAppOption.ankiQuest;

Map<String, Object?> _wire(
  String state, {
  Map<String, String>? app,
  List<Map<String, String>> candidates = const [],
}) =>
    {'state': state, 'app': app, 'candidates': candidates};

void main() {
  group('FlashcardAppState.fromMap', () {
    test('nothing or garbage is "none"', () {
      expect(FlashcardAppState.fromMap(null).phase, FlashcardAppPhase.none);
      expect(
        FlashcardAppState.fromMap({'state': 'bogus'}).phase,
        FlashcardAppPhase.none,
      );
      expect(FlashcardAppState.fromMap({}).candidates, isEmpty);
    });

    test('unverified carries no candidates', () {
      final s = FlashcardAppState.fromMap(_wire('unverified'));

      expect(s.phase, FlashcardAppPhase.unverified);
      expect(s.candidates, isEmpty);
      expect(s.canChoose, isFalse);
    });

    test('needsChoice lists the candidates and has no app yet', () {
      final s = FlashcardAppState.fromMap(_wire('needsChoice', candidates: [
        {'key': 'ANKIDROID', 'label': 'AnkiDroid'},
        {'key': 'ANKIQUEST', 'label': 'AnkiQuest'},
      ]));

      expect(s.phase, FlashcardAppPhase.needsChoice);
      expect(s.needsChoice, isTrue);
      expect(s.app, isNull);
      expect(s.candidates, [_ankiDroid, _ankiQuest]);
      expect(s.canChoose, isTrue);
    });

    test('ready names the app in use', () {
      final s = FlashcardAppState.fromMap(_wire(
        'ready',
        app: {'key': 'ANKIQUEST', 'label': 'AnkiQuest'},
        candidates: [
          {'key': 'ANKIDROID', 'label': 'AnkiDroid'},
          {'key': 'ANKIQUEST', 'label': 'AnkiQuest'},
        ],
      ));

      expect(s.phase, FlashcardAppPhase.ready);
      expect(s.app, _ankiQuest);
      expect(s.label, 'AnkiQuest');
      expect(s.canChoose, isTrue);
    });

    test('ready names the installation in use', () {
      final s = FlashcardAppState.fromMap({
        ..._wire('ready', app: {'key': 'ANKIQUEST', 'label': 'AnkiQuest'}),
        'installation': 'ANKIQUEST@5',
      });

      expect(s.installation, 'ANKIQUEST@5');
      expect(FlashcardAppState.none.installation, isNull);
    });

    test('a single ready app offers no choice', () {
      final s = FlashcardAppState.fromMap(_wire(
        'ready',
        app: {'key': 'ANKIDROID', 'label': 'AnkiDroid'},
        candidates: [
          {'key': 'ANKIDROID', 'label': 'AnkiDroid'},
        ],
      ));

      expect(s.canChoose, isFalse);
    });

    test('label falls back to AnkiDroid while no app is chosen', () {
      expect(FlashcardAppState.none.label, 'AnkiDroid');
    });

    test('both apps are offered for install, AnkiDroid first', () {
      expect(FlashcardAppOption.all, [_ankiDroid, _ankiQuest]);
    });

    test('an option without a label shows its key', () {
      final o = FlashcardAppOption.fromMap({'key': 'ANKIQUEST'});

      expect(o.label, 'ANKIQUEST');
    });
  });

  group('AnkiDroidStatus', () {
    test('defaults keep the old two-flag behaviour', () {
      const status = AnkiDroidStatus(installed: true, permissionGranted: true);

      expect(status.isReady, isTrue);
      expect(status.needsChoice, isFalse);
      expect(status.appLabel, 'AnkiDroid');
    });

    test('needs a choice before it can be ready', () {
      final status = AnkiDroidStatus(
        installed: false,
        permissionGranted: false,
        app: FlashcardAppState.fromMap(_wire('needsChoice', candidates: [
          {'key': 'ANKIQUEST', 'label': 'AnkiQuest'},
        ])),
      );

      expect(status.needsChoice, isTrue);
      expect(status.isReady, isFalse);
    });

    test('shows the chosen app', () {
      final status = AnkiDroidStatus(
        installed: true,
        permissionGranted: true,
        app: FlashcardAppState.fromMap(_wire(
          'ready',
          app: {'key': 'ANKIQUEST', 'label': 'AnkiQuest'},
        )),
      );

      expect(status.appLabel, 'AnkiQuest');
    });
  });

  group('native contract', () {
    // The Kotlin side owns these strings; this fails when one side changes.
    final kotlin = File(
      'android/app/src/main/kotlin/org/ankiquest/ankiblock/'
      'FlashcardAppChannel.kt',
    ).readAsStringSync();

    test('state names match FlashcardAppChannel.kt', () {
      for (final name in ['none', 'unverified', 'needsChoice', 'ready']) {
        expect(kotlin, contains('= "$name"'), reason: name);
      }
    });

    test('option keys are the Kotlin enum entries', () {
      final app = File(
        'android/app/src/main/kotlin/org/ankiquest/ankiblock/FlashcardApp.kt',
      ).readAsStringSync();

      for (final option in FlashcardAppOption.all) {
        expect(app, contains('${option.key}('), reason: option.key);
      }
    });

    test('installFlashcardApp is a channel method', () {
      final activity = File(
        'android/app/src/main/kotlin/org/ankiquest/ankiblock/MainActivity.kt',
      ).readAsStringSync();

      expect(activity, contains('"installFlashcardApp"'));
    });
  });
}
