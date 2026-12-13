// A real TLS connection, so no widget binding here: it would replace every
// HttpClient with one that answers 400.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/kevin_api.dart';

// test/certs: a test CA whose key was thrown away, and a localhost server
// certificate it signed.
final testCaPem = File('test/certs/test_ca.crt').readAsBytesSync();

/// An https server on localhost with the test CA's certificate, answering
/// like Kevin's /health.
Future<HttpServer> startTestServer() async {
  final context = SecurityContext()
    ..useCertificateChain('test/certs/test_server.crt')
    ..usePrivateKey('test/certs/test_server.key');
  final server = await HttpServer.bindSecure('localhost', 0, context);
  server.listen((request) {
    request.response.statusCode = 200;
    request.response.write('OK');
    request.response.close();
  });
  return server;
}

void main() {
  late HttpServer server;
  late String address;

  setUp(() async {
    server = await startTestServer();
    address = 'https://localhost:${server.port}';
  });
  tearDown(() => server.close(force: true));

  test('with no CA, a server signed by its own CA is untrusted', () async {
    final api = KevinApi(address, http: homeHttpClient(null));
    await expectLater(
      api.login('me@example.com', 'secret'),
      throwsA(isA<UntrustedServer>()),
    );
  });

  test('an untrusted server still counts as not at home', () async {
    final api = KevinApi(address, http: homeHttpClient(null));
    expect(await api.reachable(), isFalse);
  });

  test('with the server\'s CA trusted, the server is reached', () async {
    final api = KevinApi(address, http: homeHttpClient(testCaPem));
    expect(await api.reachable(), isTrue);
  });
}
