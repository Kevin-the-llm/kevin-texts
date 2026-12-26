// The phone's encrypted storage. Each value is sealed with AES-256-GCM by a
// key that lives in Android's Keystore (android/.../SecureBox.java).
import 'package:flutter/services.dart';

/// Saved values, sealed on the phone. A value that cannot be opened throws
/// a PlatformException; it is never quietly returned as empty.
class SecureBox {
  const SecureBox();

  static const _channel = MethodChannel('io.github.kevin_the_llm/secure_box');

  /// The value saved under [key], or null when nothing is saved.
  Future<String?> read({required String key}) {
    return _channel.invokeMethod<String>('read', {'key': key});
  }

  /// Saves [value] under [key], replacing what was there.
  Future<void> write({required String key, required String value}) {
    return _channel.invokeMethod<void>('write', {'key': key, 'value': value});
  }

  /// Forgets the value under [key].
  Future<void> delete({required String key}) {
    return _channel.invokeMethod<void>('delete', {'key': key});
  }

  /// Forgets every saved value.
  Future<void> deleteAll() {
    return _channel.invokeMethod<void>('deleteAll');
  }

  /// Runs [work] while no other part of the app runs its own: the app, the
  /// spam check, the rescan and the lending of the login each have their own
  /// Flutter engine. Never call it inside [work], which would wait for itself.
  Future<T> alone<T>(Future<T> Function() work) async {
    await _channel.invokeMethod<void>('takeTurn');
    try {
      return await work();
    } finally {
      await _channel.invokeMethod<void>('endTurn');
    }
  }
}
