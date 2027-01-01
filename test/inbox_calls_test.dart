// The calls to Kevin's inbox go over a real connection, so no widget binding
// here: it would replace every HttpClient with one that answers 400.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/kevin_api.dart';

/// The home server and its errands server in one, for the calls to the inbox.
class InboxServer {
  late HttpServer _server;
  bool hasInbox = true;
  bool hasLoginEnded = false;
  int status = 200;
  Object answer = {'result': 'kept'};
  final calls = <String>[];

  Future<void> start() async {
    final context = SecurityContext()
      ..useCertificateChain('test/certs/test_server.crt')
      ..usePrivateKey('test/certs/test_server.key');
    _server = await HttpServer.bindSecure('localhost', 0, context);
    _server.listen(_serve);
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _serve(HttpRequest request) async {
    final path = request.uri.path;
    final body = await utf8.decodeStream(request);
    var status = 200;
    Object answer = {};
    if (path == discoveryPath) {
      answer = {if (hasInbox) 'errands': 'https://errands.example.com'};
    } else if (path == '/api/auth/refresh' && hasLoginEnded) {
      status = 401;
    } else if (path == '/api/user') {
      answer = {'email': 'jane@example.com'};
    } else if (path == '/api/auth/refresh') {
      answer = {'token': 'token'};
    } else {
      calls.add('${request.method} ${request.headers.host} $path $body');
      status = this.status;
      answer = this.answer;
    }
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(answer));
    await request.response.close();
  }

  /// Every host name leads to this server, so its certificate does not fit.
  KevinApi api() {
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (_, _, _) => SecureSocket.startConnect(
        'localhost',
        _server.port,
        onBadCertificate: (_) => true,
      );
    return KevinApi(
      'https://kevin.example.com',
      refreshCookie: 'saved',
      http: client,
    );
  }
}

void main() {
  late InboxServer server;
  setUp(() async {
    server = InboxServer();
    await server.start();
  });
  tearDown(() => server.stop());

  test('the switch is read and changed on the errands server', () async {
    final api = server.api();
    server.answer = {'text': false, 'chat': true};
    expect(await api.memorySwitch(), isFalse);
    server.answer = {'text': true};
    expect(await api.setMemorySwitch(true), isTrue);
    expect(server.calls, [
      'GET errands.example.com /api/switches ',
      'POST errands.example.com /api/switches {"source":"text","on":true}',
    ]);
  });

  test('a server with no inbox has no switch', () async {
    server.hasInbox = false;
    expect(await server.api().memorySwitch(), isNull);
    server
      ..hasInbox = true
      ..status = 404;
    expect(await server.api().memorySwitch(), isNull);
  });

  test('a shared login gets the reason in words', () async {
    server.status = 403;
    await expectLater(
      server.api().setMemorySwitch(true),
      throwsA(
        isA<KevinError>().having(
          (error) => error.message,
          'message',
          contains('Several people use this login'),
        ),
      ),
    );
  });

  test('an item is sent, refused for good, or tried again later', () async {
    final api = server.api();
    expect(await api.sendForMemory({}), isTrue);
    server.answer = {'result': 'off'};
    expect(await api.sendForMemory({}), isFalse);
    server.status = 400;
    expect(await api.sendForMemory({}), isTrue);
    for (final status in [429, 503]) {
      server.status = status;
      await expectLater(api.sendForMemory({}), throwsA(isA<KevinError>()));
    }
  });

  test('a debug log goes to the errands server', () async {
    final api = server.api();
    await api.sendDebugLog('Errors');
    expect(server.calls, [
      'POST errands.example.com /api/debug-logs '
          '{"app":"Kevin Texts","log":"Errors"}',
    ]);
  });

  test('a server that takes no debug logs is told apart from a busy one',
      () async {
    final api = server.api();
    for (final status in [400, 401, 404]) {
      server.status = status;
      await expectLater(
        api.sendDebugLog('Errors'),
        throwsA(
          isA<KevinError>().having(
            (error) => error.message,
            'message',
            contains('may need an update'),
          ),
        ),
      );
    }
    expect(api.hasLogin, isTrue);
    for (final (status, words) in [(413, 'code 413'), (503, 'busy')]) {
      server.status = status;
      await expectLater(
        api.sendDebugLog('Errors'),
        throwsA(
          isA<KevinError>().having(
            (error) => error.message,
            'message',
            contains(words),
          ),
        ),
      );
    }
  });

  test('a debug log with an ended login asks for a new sign-in', () async {
    server.hasLoginEnded = true;
    await expectLater(
      server.api().sendDebugLog('Errors'),
      throwsA(isA<SignedOut>()),
    );
    expect(server.calls, isEmpty);
  });

  test('a "no login" from the inbox does not sign the person out', () async {
    final api = server.api();
    server.status = 401;
    await expectLater(
      api.sendForMemory({}),
      throwsA(isA<KevinError>().having((e) => e is SignedOut, 'out', false)),
    );
    expect(api.hasLogin, isTrue);
  });
}
