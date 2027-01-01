import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/settings.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show FakeKevin;

void main() {
  test('both themes carry Kevin\'s colours and font', () {
    for (final b in Brightness.values) {
      final t = kevinTheme(b);
      expect(t.extension<KevinColors>(), isNotNull);
      expect(t.textTheme.bodyMedium?.fontFamily, 'Nunito');
    }
    expect(KevinColors.light.coralDeep, const Color(0xFFB5401F));
  });

  double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  for (final brightness in Brightness.values) {
    testWidgets('red words in Settings are easy to read, ${brightness.name}', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: kevinTheme(brightness),
          home: SettingsScreen(
            api: FakeTexts(),
            kevin: FakeKevin(),
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final screen = kevinTheme(brightness).colorScheme.surface;
      // A heading, and the words of two text buttons.
      for (final words in ['Texts', 'Sign out', 'Change']) {
        await tester.scrollUntilVisible(
          find.text(words),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        final shown = tester.widget<RichText>(
          find.descendant(
            of: find.text(words).first,
            matching: find.byType(RichText),
          ),
        );
        expect(
          contrast(shown.text.style!.color!, screen),
          greaterThanOrEqualTo(4.5),
          reason: words,
        );
      }
    });

    testWidgets('a filled button is easy to read, ${brightness.name}', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: kevinTheme(brightness),
          home: FilledButton(onPressed: () {}, child: const Text('Unblock')),
        ),
      );
      final fill = tester.widget<Material>(
        find.descendant(
          of: find.byType(FilledButton),
          matching: find.byType(Material),
        ),
      );
      final words = tester.widget<RichText>(find.byType(RichText));
      expect(
        contrast(fill.color!, words.text.style!.color!),
        greaterThanOrEqualTo(4.5),
      );
    });
  }

  test('text on the main colour is easy to read in both themes', () {
    for (final b in Brightness.values) {
      final s = kevinTheme(b).colorScheme;
      expect(
        contrast(s.primary, s.onPrimary),
        greaterThanOrEqualTo(4.5),
        reason: '$b',
      );
      expect(
        contrast(s.surface, s.onSurface),
        greaterThanOrEqualTo(4.5),
        reason: '$b',
      );
    }
  });

  test('nothing the app stores leaves the phone in a backup or a transfer', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('android:allowBackup="false"'));
    expect(
      manifest,
      contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
    );

    final rules = File(
      'android/app/src/main/res/xml/data_extraction_rules.xml',
    ).readAsStringSync();
    for (final part in ['cloud-backup', 'device-transfer']) {
      final body = RegExp(
        '<$part>(.*?)</$part>',
        dotAll: true,
      ).firstMatch(rules)?.group(1);
      expect(body, isNotNull, reason: part);
      expect(body, isNot(contains('<include')), reason: part);
      for (final domain in ['root', 'device_root', 'external']) {
        expect(
          body,
          contains('<exclude domain="$domain" path="."/>'),
          reason: '$part $domain',
        );
      }
    }
  });
}
