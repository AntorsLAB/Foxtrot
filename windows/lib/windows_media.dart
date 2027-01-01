import 'dart:async';
import 'package:smtc_windows/smtc_windows.dart';

/// No URLs or authentication tokens are sent to the Windows media session.
String? mediaButtonAction(String button) => switch (button) {
  'play' => 'play',
  'pause' => 'pause',
  'next' => 'next',
  'previous' => 'previous',
  'stop' => 'stop',
  'fastForward' => 'forward',
  'rewind' => 'rewind',
  _ => null,
};

/// Deduplicate only deliveries of a skip command through different paths.
class WindowsSkipGuard {
  String? _lastAction;
  String? _lastSource;
  int _lastMs = -1000;
  bool accept(String action,{required String source,required int nowMs}) {
    if(action!='next'&&action!='previous')return true;
    if(action==_lastAction&&source!=_lastSource&&
        nowMs>=_lastMs&&nowMs-_lastMs<200){
      // Suppress a paired event without suppressing a later intentional press.
      return false;
    }
    _lastAction=action;
    _lastSource=source;
    _lastMs=nowMs;
    return true;
  }
}

class WindowsMedia {
  WindowsMedia(this.onCommand);
  final void Function(String) onCommand;
  static bool available = false;

  static Future<void> initialize() async {
    try {
      await SMTCWindows.initialize();
      available = true;
    } catch (_) {
      // The player remains usable through Flutter's foreground shortcuts.
      available = false;
    }
  }

  SMTCWindows? _session;
  StreamSubscription<PressedButton>? _buttons;
  Map<String, dynamic>? _pending;
  bool _dirty = false, _busy = false, _closed = false;
  bool active = false;
  String? _metadataKey;
  String? _configKey;

  void update(Map<String, dynamic>? data) {
    if (_closed) return;
    _pending = data;
    _dirty = true;
    if (!_busy) unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_busy) return;
    _busy = true;
    try {
      while (_dirty && !_closed) {
        final data = _pending;
        _dirty = false;
        try {
          if (data == null) {
            active = false;
            await _session?.disableSmtc();
            await _session?.clearMetadata();
            _metadataKey = null;
            continue;
          }
          final session = _session ??= SMTCWindows(
            enabled: false,
            config: SMTCConfig(
              playEnabled: true, pauseEnabled: true, stopEnabled: true,
              nextEnabled: data['next'] == true,
              prevEnabled: data['previous'] == true,
              fastForwardEnabled: data['seekable'] == true,
              rewindEnabled: data['seekable'] == true,
            ),
          );
          _buttons ??= session.buttonPressStream.listen((button) {
            if (_closed || !active) return;
            final action = mediaButtonAction(button.name);
            if (action != null) onCommand(action);
          }, onError: (Object _) { active = false; });
          final title = data['title'] as String;
          final artist = data['artist'] as String;
          final album = data['album'] as String;
          final key = '$title\u0000$artist\u0000$album';
          if (_metadataKey != key) {
            await session.updateMetadata(MusicMetadata(
              title: title, artist: artist, album: album,
            ));
            _metadataKey = key;
          }
          final previous = data['previous'] == true;
          final next = data['next'] == true;
          final seekable = data['seekable'] == true;
          final configKey = '$previous:$next:$seekable';
          if (_configKey != configKey) {
            await session.updateConfig(SMTCConfig(
              playEnabled: true, pauseEnabled: true, stopEnabled: true,
              nextEnabled: next, prevEnabled: previous,
              fastForwardEnabled: seekable, rewindEnabled: seekable,
            ));
            _configKey = configKey;
          }
          final duration = ((data['duration'] as num) * 1000).round().clamp(0, 0x7fffffffffffffff).toInt();
          final position = ((data['position'] as num) * 1000).round().clamp(0, duration).toInt();
          await session.updateTimeline(PlaybackTimeline(
            startTimeMs: 0, endTimeMs: duration, positionMs: position,
            minSeekTimeMs: 0, maxSeekTimeMs: seekable ? duration : 0,
          ));
          await session.setPlaybackStatus(switch (data['state']) {
            'playing' => PlaybackStatus.playing,
            'stopped' => PlaybackStatus.stopped,
            _ => PlaybackStatus.paused,
          });
          if (!_closed && !active) {
            await session.enableSmtc();
            active = !_closed;
          }
        } catch (_) {
          active = false;
          _metadataKey = null;
          _configKey = null;
          try { await _session?.disableSmtc(); } catch (_) {}
        }
      }
    } finally {
      _busy = false;
      if (_closed) await _release();
    }
  }

  void dispose() {
    _closed = true;
    active = false;
    _dirty = false;
    _pending = null;
    if (!_busy) unawaited(_release());
  }

  Future<void> _release() async {
    final buttons = _buttons;
    _buttons = null;
    try { await buttons?.cancel(); } catch (_) {}
    final session = _session;
    _session = null;
    try { await session?.disableSmtc(); } catch (_) {}
    try { await session?.dispose(); } catch (_) {}
  }
}
