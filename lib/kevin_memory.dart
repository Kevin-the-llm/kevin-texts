// Where Kevin's login is kept: SecureBox, AES-256-GCM with a key in Android's
// Keystore (packages/secure_box). The password is never stored; only the
// server's own renewal key is.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:secure_box/secure_box.dart';

import 'kevin.dart';

class SecureMemory implements KevinMemory {
  const SecureMemory();
  static const _box = SecureBox();

  /// Where older versions kept the login. Read once, to move it over.
  static const _oldStorage = FlutterSecureStorage();
  static const _moved = 'moved-to-secure-box';

  /// The move runs once per start, before the first read or write.
  static Future<void>? _moving;

  @override
  Future<String?> read(String key) async {
    await _moveOnce();
    return _box.read(key: key);
  }

  @override
  Future<void> write(String key, String? value) async {
    await _moveOnce();
    if (value == null) {
      await _box.delete(key: key);
    } else {
      await _box.write(key: key, value: value);
    }
  }

  @override
  Future<T> alone<T>(Future<T> Function() work) => _box.alone(work);

  static Future<void> _moveOnce() {
    _moving ??= _moveOldValues();
    return _moving!;
  }

  /// Copies the old login into SecureBox, then empties the old storage.
  static Future<void> _moveOldValues() async {
    try {
      if (await _box.read(key: _moved) == '1') return;
      final oldValues = await _oldStorage.readAll();
      for (final entry in oldValues.entries) {
        await _box.write(key: entry.key, value: entry.value);
      }
      await _box.write(key: _moved, value: '1');
      await _oldStorage.deleteAll();
    } catch (_) {
      // Tried again at the next start; nothing old is deleted until all moved.
    }
  }
}
