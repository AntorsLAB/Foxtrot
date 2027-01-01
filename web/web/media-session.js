(() => {
  const actions = {nexttrack:'next',previoustrack:'previous',seekto:'seek',seekforward:'forward',seekbackward:'rewind'};
  let callback = null, metadataKey = null;
  const installed = new Set();
  const session = () => navigator.mediaSession;
  function set(action, enabled) {
    if (!session() || installed.has(action) === enabled) return;
    try {
      session().setActionHandler(action, enabled ? details => {
        if (!callback) return;
        const seconds = action === 'seekto' ? details.seekTime : details.seekOffset;
        if (action === 'seekto' && !Number.isFinite(seconds)) return;
        callback(actions[action], Number.isFinite(seconds) ? seconds : null);
      } : null);
      if (enabled) installed.add(action); else installed.delete(action);
    } catch (_) {}
  }
  window.foxtrotMediaInstall = fn => { callback = fn; };
  window.foxtrotMediaHasHandler = action => Object.keys(actions).some(key => actions[key] === action && installed.has(key));
  window.foxtrotMediaUpdate = (title, artist, album, duration, position, playing, previous, next) => {
    const s = session();
    if (!s || !callback) return;
    const key = JSON.stringify([title, artist, album]);
    if (metadataKey !== key) {
      try { s.metadata = new MediaMetadata({title, artist, album}); metadataKey = key; } catch (_) {}
    }
    set('nexttrack', next);
    set('previoustrack', previous);
    const seekable = Number.isFinite(duration) && duration > 0;
    for (const action of ['seekto','seekforward','seekbackward']) set(action, seekable);
    try { s.playbackState = playing ? 'playing' : 'paused'; } catch (_) {}
    try {
      if (seekable) s.setPositionState({duration, position: Math.max(0, Math.min(duration, position)), playbackRate:1});
      else s.setPositionState();
    } catch (_) {}
  };
  window.foxtrotMediaClear = () => {
    const s = session();
    for (const action of Object.keys(actions)) set(action, false);
    metadataKey = null;
    if (s) {
      try { s.metadata = null; s.playbackState = 'none'; s.setPositionState(); } catch (_) {}
    }
  };
})();
