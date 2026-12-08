import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/kevin_memory.dart';

/// SecureBox as a plain map, through its method channel.
Map<String, String> useSecureBox() {
  const channel = MethodChannel('io.github.kevin_the_llm/secure_box');
  final saved = <String, String>{};
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    final arguments = (call.arguments as Map?) ?? {};
    final key = arguments['key'] as String?;
    if (call.method == 'read') return saved[key];
    if (call.method == 'write') saved[key!] = arguments['value'] as String;
    if (call.method == 'delete') saved.remove(key);
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return saved;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the old login moves into SecureBox once, and the old storage is emptied',
      () async {
    final old = {'server': 'https://kevin.example.com', 'cookie': 'renewal'};
    FlutterSecureStorage.setMockInitialValues(old);
    final box = useSecureBox();
    const memory = SecureMemory();

    expect(await memory.read('server'), 'https://kevin.example.com');
    expect(box['cookie'], 'renewal');
    expect(box['moved-to-secure-box'], '1');
    expect(old, isEmpty);

    await memory.write('cookie', null);
    expect(box.containsKey('cookie'), isFalse);
  });
}
