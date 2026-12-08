import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/texts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.github.kevin_the_llm.kevintexts/texts');
  final calls = <MethodCall>[];
  Object? Function(MethodCall call)? answer;

  setUp(() {
    calls.clear();
    answer = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return answer?.call(call);
        });
  });

  test('a chat from the phone becomes a ChatThread', () async {
    answer = (_) => [
      {
        'id': 7,
        'date': 1700000000000,
        'count': 3,
        'addresses': ['+15550100'],
        'names': ['Sam Ortiz'],
        'snippet': 'Did you get the tickets?',
        'unread': 2,
      },
      'not a chat',
    ];
    final threads = await Texts().threads();
    expect(threads, hasLength(1));
    expect(threads[0].id, 7);
    expect(threads[0].title, 'Sam Ortiz');
    expect(threads[0].addresses, ['+15550100']);
    expect(threads[0].unread, 2);
    expect(threads[0].date.millisecondsSinceEpoch, 1700000000000);
  });

  test('a chat with missing parts does not crash', () {
    final t = ChatThread.fromMap(const {'id': 'x'});
    expect(t.id, 0);
    expect(t.title, 'No number');
    expect(t.snippet, '');
  });

  test('a group chat shows every name', () {
    final t = ChatThread.fromMap(const {
      'id': 1,
      'names': ['Dana', '+15550102'],
      'addresses': ['+15550101', '+15550102'],
    });
    expect(t.title, 'Dana, +15550102');
  });

  test('texts keep who sent them and how the send went', () async {
    answer = (_) => [
      {
        'id': 1,
        'thread': 7,
        'address': 'a',
        'body': 'in',
        'date': 1,
        'mine': false,
        'state': 'done',
      },
      {
        'id': 2,
        'thread': 7,
        'address': 'a',
        'body': 'out',
        'date': 2,
        'mine': true,
        'state': 'sending',
      },
      {
        'id': 3,
        'thread': 7,
        'address': 'a',
        'body': 'bad',
        'date': 3,
        'mine': true,
        'state': 'failed',
        'error': 4,
      },
    ];
    final texts = await Texts().messages(7, limit: 50);
    expect(calls.single.method, 'messages');
    expect(calls.single.arguments, {'thread': 7, 'limit': 50});
    expect(texts.map((t) => t.mine), [false, true, true]);
    expect(texts.map((t) => t.state), [
      TextState.done,
      TextState.sending,
      TextState.failed,
    ]);
    expect(texts.map((t) => t.error), [0, 0, 4]);
  });

  test('a failed text says why, always with the code', () {
    expect(whyNotSent(0), isNull);
    expect(whyNotSent(4), 'There is no cell service. (Code 4)');
    expect(whyNotSent(-1), isNull);
    expect(whyNotSent(-3), 'The phone refused it. (Code -3)');
    expect(
      whyNotSent(-2),
      'It may have been sent: the phone did not say. (Code -2)',
    );
    expect(whyNotSent(100), contains('airplane mode'));
    expect(whyNotSent(9999), 'The phone could not send it. (Code 9999)');
  });

  test('send passes the number and the words, and reports a refusal', () async {
    answer = (_) => false;
    expect(await Texts().send(['+15550100'], 'hello'), isFalse);
    expect(calls.single.arguments, {
      'addresses': ['+15550100'],
      'body': 'hello',
      'pictures': <int>[],
    });
  });

  test('the app is ready only as the texting app with both permissions', () {
    TextsStatus s(bool d, bool r, bool w) =>
        TextsStatus.fromMap({'isDefault': d, 'canRead': r, 'canSend': w});
    expect(s(true, true, true).ready, isTrue);
    expect(s(false, true, true).ready, isFalse);
    expect(s(true, false, true).ready, isFalse);
    expect(s(true, true, false).ready, isFalse);
    expect(TextsStatus.fromMap(const {}).ready, isFalse);
  });

  test('a launch is a chat to open or a number to write to', () {
    expect(Launch.fromMap(null), isNull);
    expect(Launch.fromMap(const {}), isNull);
    expect(Launch.fromMap(const {'thread': 9})!.threadId, 9);
    expect(Launch.fromMap(const {'thread': 9})!.newChat, isFalse);
    expect(Launch.fromMap(const {'new': true})!.newChat, isTrue);
    final w = Launch.fromMap(const {
      'thread': 9,
      'to': ['+15550100'],
    })!;
    expect(w.threadId, 9);
    expect(w.to, ['+15550100']);
    final l = Launch.fromMap(const {
      'to': ['+15550100'],
      'body': 'hi',
    })!;
    expect(l.threadId, isNull);
    expect(l.to, ['+15550100']);
    expect(l.body, 'hi');
  });

  test('contacts without a name or a number are left out', () async {
    answer = (_) => [
      {'name': 'Mom', 'number': '555 0100'},
      {'name': 'No number'},
    ];
    final c = await Texts().contacts();
    expect(c, hasLength(1));
    expect(c[0].name, 'Mom');
  });
}
