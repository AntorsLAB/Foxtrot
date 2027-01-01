import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

/// Windows adapter. macOS continues using the existing native Keychain channel.
class WindowsSupport {
  static const _storage = FlutterSecureStorage();
  static const _loginKey = 'com.antorslab.foxtrot.navidrome.saved-login';
  static Future<String?> readLogin() => _storage.read(key: _loginKey);
  static Future<void> saveLogin(String value) =>
      _storage.write(key: _loginKey, value: value);
  static Future<void> forgetLogin() => _storage.delete(key: _loginKey);

  static final _window = _WindowMemory();
  static Timer? _memoryTimer;

  /// Use Windows' available physical memory rather than installed RAM alone.
  /// If the API cannot be loaded, the shared conservative cache remains.
  static void configureMemory(void Function(int, int) update) {
    try {
      final getStatus = DynamicLibrary.open('kernel32.dll').lookupFunction<
          Int32 Function(Pointer<_MemoryStatus>),
          int Function(Pointer<_MemoryStatus>)>('GlobalMemoryStatusEx');
      void sample() {
        final status = calloc<_MemoryStatus>();
        try {
          status.ref.length = sizeOf<_MemoryStatus>();
          if (getStatus(status) != 0 && status.ref.totalPhysical > 0) {
            update(status.ref.totalPhysical, status.ref.availablePhysical);
          }
        } catch (_) {
          // A resource query must not disrupt playback.
        } finally {
          calloc.free(status);
        }
      }
      _memoryTimer?.cancel();
      sample();
      _memoryTimer = Timer.periodic(const Duration(seconds: 15), (_) => sample());
    } catch (_) {}
  }


  static Future<void> initializeWindow() async {
    // A window-management failure must not stop music or prevent login.
    try {
      await windowManager.ensureInitialized();
      final size = await _window.load();
      unawaited(windowManager.waitUntilReadyToShow(
        WindowOptions(size: size, center: true, title: 'Foxtrot'),
        () async {
          await windowManager.show();
          windowManager.addListener(_window);
          await windowManager.focus();
        },
      ).catchError((Object _) {}));
    } catch (_) {
      // The standard Flutter runner still shows its default window.
    }
  }
}

class _WindowMemory with WindowListener {
  static const _key = 'foxtrot.window.normal-size.v1';
  final _prefs = SharedPreferencesAsync();
  Timer? _timer;
  bool _saving = false;
  bool _pending = false;

  Future<Size> load() async {
    try {
      final raw = await _prefs.getString(_key);
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is Map && data['w'] is num && data['h'] is num) {
          final w = (data['w'] as num).toDouble();
          final h = (data['h'] as num).toDouble();
          if (w.isFinite && h.isFinite && w >= 640 && h >= 420 &&
              w <= 7680 && h <= 4320) {
            return Size(w, h);
          }
        }
      }
    } catch (_) {}
    return const Size(1280, 800);
  }

  @override
  void onWindowResize() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 350), () {
      unawaited(_save());
    });
  }

  @override
  void onWindowResized() {
    _timer?.cancel();
    unawaited(_save());
  }

  Future<void> _save() async {
    if (_saving) {
      _pending = true;
      return;
    }
    _saving = true;
    try {
      do {
        _pending = false;
        if (await windowManager.isMaximized() ||
            await windowManager.isMinimized() ||
            await windowManager.isFullScreen()) {
          continue;
        }
        final size = await windowManager.getSize();
        if (size.width >= 640 && size.height >= 420) {
          await _prefs.setString(_key, jsonEncode({
            'w': size.width, 'h': size.height,
          }));
        }
      } while (_pending);
    } catch (_) {
      // Window geometry is non-critical, and never holds login data.
    } finally {
      _saving = false;
    }
  }
}

// MEMORYSTATUSEX layout, per the Win32 API. Both DWORD fields are 32-bit.
final class _MemoryStatus extends Struct {
  @Uint32()
  external int length;
  @Uint32()
  external int memoryLoad;
  @Uint64()
  external int totalPhysical;
  @Uint64()
  external int availablePhysical;
  @Uint64()
  external int totalPageFile;
  @Uint64()
  external int availablePageFile;
  @Uint64()
  external int totalVirtual;
  @Uint64()
  external int availableVirtual;
  @Uint64()
  external int availableExtendedVirtual;
}
