import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/group_details.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/texts.dart';

import 'fake_texts.dart';
import 'tooltip_finder.dart';

Widget app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

ChatThread group({String? name}) => ChatThread(
  id: 7,
  date: DateTime(2026, 11, 21),
  addresses: const ['+15550101', '+15550102'],
  names: const ['Dana', 'Lee'],
  snippet: 'Game on Saturday',
  unread: 0,
  groupName: name,
);

ChatScreen chat(
  FakeTexts api, {
  String title = 'Dana, Lee',
  List<String> addresses = const ['+15550101', '+15550102'],
  List<String> names = const ['Dana', 'Lee'],
}) => ChatScreen(
  api: api,
  kind: ChatKind.plain,
  threadId: 7,
  title: title,
  addresses: addresses,
  names: names,
);

Future<void> openDetails(WidgetTester tester) async {
  await tester.tap(findTooltip('More'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Group details'));
  await tester.pumpAndSettle();
}

void main() {
  test('a group shows its name; without one, its people', () {
    expect(group(name: 'Soccer').title, 'Soccer');
    expect(group().title, 'Dana, Lee');
    expect(group(name: 'Soccer').copyWith(pinned: true).title, 'Soccer');
    expect(
      ChatThread.fromMap(const {
        'id': 7,
        'names': ['Dana', 'Lee'],
        'groupName': 'Soccer',
      }).title,
      'Soccer',
    );
  });

  test('a named group is found by its name and by its people', () {
    final all = [group(name: 'Soccer')];
    expect(filterThreads(all, 'socc'), hasLength(1));
    expect(filterThreads(all, 'dana'), hasLength(1));
    expect(filterThreads(all, 'nobody'), isEmpty);
  });

  testWidgets('name a group in Group details, and the chat shows it', (
    tester,
  ) async {
    final api = FakeTexts();
    await tester.pumpWidget(app(chat(api)));
    await tester.pumpAndSettle();
    expect(find.text('Dana, Lee'), findsOneWidget);
    await openDetails(tester);
    expect(find.text('2 people'), findsOneWidget);
    expect(find.text('+15550101'), findsOneWidget);
    expect(find.text('Only you see this name.'), findsOneWidget);
    await tester.tap(find.text('Add a group name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  Soccer ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.groupNames, {7: 'Soccer'});
    expect(find.text('Rename group'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Soccer'), findsOneWidget);
    expect(find.text('Dana, Lee'), findsNothing);
  });

  testWidgets('tapping a group\'s name at the top opens Group details', (
    tester,
  ) async {
    final api = FakeTexts();
    await tester.pumpWidget(app(chat(api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Group text, 2 people'));
    await tester.pumpAndSettle();
    expect(find.text('Add a group name'), findsOneWidget);
  });

  testWidgets('an empty name shows the people again', (tester) async {
    final api = FakeTexts()..groupNames[7] = 'Soccer';
    await tester.pumpWidget(app(chat(api, title: 'Soccer')));
    await tester.pumpAndSettle();
    await openDetails(tester);
    await tester.tap(find.text('Rename group'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.groupNames, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Dana, Lee'), findsOneWidget);
  });

  testWidgets('Cancel keeps the name, and a failed save says so', (
    tester,
  ) async {
    final api = FakeTexts()
      ..groupNames[7] = 'Soccer'
      ..nameFails = true;
    await tester.pumpWidget(app(chat(api)));
    await tester.pumpAndSettle();
    // Opened by its people (a link), it still shows its name.
    expect(find.text('Soccer'), findsOneWidget);
    await openDetails(tester);
    await tester.tap(find.text('Rename group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Soccer'), findsOneWidget);
    await tester.tap(find.text('Rename group'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Team');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('The name was not saved. Try again.'), findsOneWidget);
    expect(api.groupNames, {7: 'Soccer'});
  });

  ChatScreen oneOnOne(FakeTexts api) => chat(
    api,
    title: 'Dana',
    addresses: const ['+15550101'],
    names: const ['Dana'],
  );

  testWidgets('a chat with one person shows its name, and has no Group '
      'details', (tester) async {
    final api = FakeTexts()..groupNames[7] = 'Dana (work)';
    await tester.pumpWidget(app(oneOnOne(api)));
    await tester.pumpAndSettle();
    expect(find.text('Dana (work)'), findsOneWidget);
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Group details'), findsNothing);
    expect(find.text('Rename chat'), findsOneWidget);
  });

  testWidgets('rename a chat with one person from the menu', (tester) async {
    final api = FakeTexts();
    await tester.pumpWidget(app(oneOnOne(api)));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename chat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Only you see this name.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, ' Dana (work) ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.groupNames, {7: 'Dana (work)'});
    expect(find.text('Dana (work)'), findsOneWidget);
  });

  testWidgets('tapping the name of a chat with one person renames it; empty '
      'shows the contact again', (tester) async {
    final api = FakeTexts()..groupNames[7] = 'Dana (work)';
    await tester.pumpWidget(app(oneOnOne(api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dana (work)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '  ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.groupNames, isEmpty);
    expect(find.text('Dana'), findsOneWidget);
  });

  testWidgets('Group details has room with large letters and a small screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      app(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: GroupDetailsScreen(
            api: FakeTexts(),
            threadId: 7,
            name: 'The whole family and all of the neighbors too',
            addresses: const ['+15550101', '+15550102'],
            names: const ['Dana', '+15550102'],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the name box fits a phone on its side with the keyboard up', (
    tester,
  ) async {
    // The sizes of the test phone where this was seen.
    tester.view.devicePixelRatio = 2.625;
    tester.view.physicalSize = const Size(2400, 1080);
    tester.view.padding = const FakeViewPadding(top: 63);
    tester.view.viewPadding = const FakeViewPadding(top: 63);
    addTearDown(tester.view.reset);
    final api = FakeTexts();
    await tester.pumpWidget(app(chat(api)));
    await tester.pumpAndSettle();
    await openDetails(tester);
    await tester.tap(find.text('Add a group name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Soccer');
    final before = tester.state(find.byType(EditableText));
    tester.view.viewInsets = const FakeViewPadding(bottom: 686);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(EditableText)), same(before));
    expect(tester.takeException(), isNull);
    final box = tester.getRect(find.byType(TextField));
    final save = tester.getRect(find.widgetWithText(FilledButton, 'Save'));
    const keyboardTop = (1080 - 686) / 2.625;
    expect(box.top, greaterThanOrEqualTo(63 / 2.625));
    expect(box.bottom, lessThanOrEqualTo(save.top));
    expect(save.bottom, lessThanOrEqualTo(keyboardTop));
    expect(find.text('Soccer').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.groupNames, {7: 'Soccer'});
  });

  testWidgets('with room, the name box says how to take a name away', (
    tester,
  ) async {
    await tester.pumpWidget(app(chat(FakeTexts())));
    await tester.pumpAndSettle();
    await openDetails(tester);
    await tester.tap(find.text('Add a group name'));
    await tester.pumpAndSettle();
    expect(find.text('Group name'), findsOneWidget);
    expect(
      find.text('Leave it empty to show the people\'s names.'),
      findsOneWidget,
    );
    expect(find.text('0/60'), findsOneWidget);
  });

  testWidgets('the name box works with large letters on a small phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      app(
        GroupDetailsScreen(
          api: FakeTexts(),
          threadId: 7,
          name: null,
          addresses: const ['+15550101', '+15550102'],
          names: const ['Dana', 'Lee'],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add a group name'));
    await tester.tap(find.text('Add a group name'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Soccer');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Soccer').hitTestable(), findsOneWidget);
  });
}
