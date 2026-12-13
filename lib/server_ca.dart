// The CAs of the person's own server, from Android (ServerCa.kt): a CA
// bundled in the build, or the CA certificates installed on the phone once
// the person turns that on. Kevin's connection and the relay then trust only
// those; with none, they trust the public CAs.
import 'dart:convert';

import 'package:flutter/services.dart';

/// What Kevin's connection trusts now.
class ServerCas {
  const ServerCas({
    this.pems = const [],
    this.names = const [],
    this.bundled = false,
    this.phoneCas = false,
  });

  /// The CA certificates to trust, as PEM. Empty means the public CAs.
  final List<String> pems;

  /// Each CA's subject, like CN=Home CA.
  final List<String> names;

  /// True when the build has its own CA, so the person can't change it.
  final bool bundled;

  /// True when the person turned on "trust the phone's certificates".
  final bool phoneCas;

  /// Reads the answer of the Android side.
  static ServerCas fromMap(Map<Object?, Object?>? answer) {
    if (answer == null) return const ServerCas();
    final pems = <String>[];
    for (final pem in answer['pems'] as List? ?? const []) {
      if (pem is String) pems.add(pem);
    }
    final names = <String>[];
    for (final name in answer['names'] as List? ?? const []) {
      names.add('$name');
    }
    return ServerCas(
      pems: pems,
      names: names,
      bundled: answer['bundled'] == true,
      phoneCas: answer['phoneCas'] == true,
    );
  }
}

/// Reads the server's CAs and turns the phone's certificates on or off.
class ServerCaChannel {
  const ServerCaChannel();

  static const _methods = MethodChannel(
    'io.github.kevin_the_llm.kevintexts/server_ca',
  );

  /// What new connections to Kevin trust. [load] and [usePhoneCas] keep it
  /// up to date.
  static ServerCas current = const ServerCas();

  /// The CAs' bytes for homeHttpClient, or null for the public CAs.
  static List<int>? currentBytes() {
    if (current.pems.isEmpty) return null;
    return utf8.encode(current.pems.join());
  }

  Future<ServerCas> load() async {
    final answer = await _methods.invokeMapMethod<Object?, Object?>('read');
    return current = ServerCas.fromMap(answer);
  }

  Future<ServerCas> usePhoneCas(bool on) async {
    final answer = await _methods.invokeMapMethod<Object?, Object?>(
      'usePhoneCas',
      {'on': on},
    );
    return current = ServerCas.fromMap(answer);
  }
}
