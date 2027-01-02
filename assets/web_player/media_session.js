// Runs in every frame of the web player's page before the frame's own scripts,
// to keep the times on the lock screen right.
//
// Spotify's SDK sets them from its own frame, in milliseconds, while the Media
// Session API takes seconds. The page tells the frame how long the track is.
// Times that match that length in milliseconds are turned into seconds, and
// times that match it in seconds are passed on as they are, whatever the SDK
// does by then. Until the length is known, no times show, rather than ones
// that may be wrong. See docs/web-player.md.
(function () {
  if (window === window.top || !('MediaSession' in window)) return;

  var set = MediaSession.prototype.setPositionState;

  // How long the times before may stay while the length of a new track is
  // awaited, in milliseconds.
  var patience = 1000;

  // The current track's length, in seconds.
  var length = null;

  // The last times given, while they fit no known length.
  var waiting = null;

  function isLength(seconds) {
    return length !== null && Math.abs(seconds - length) <= Math.max(1, length / 100);
  }

  // What to divide the times of `state` by, or null when that isn't known.
  function unitOf(state) {
    if (isLength(state.duration)) return 1;
    if (isLength(state.duration / 1000)) return 1000;
    return null;
  }

  function pass(session, state, unit, waited) {
    var duration = state.duration / unit;
    var position = (state.position || 0) / unit;
    if (session.playbackState !== 'paused') {
      position += waited / 1000 * (state.playbackRate || 1);
    }
    set.call(session, Object.assign({}, state, {
      duration: duration,
      position: Math.min(position, duration)
    }));
  }

  function settle() {
    if (!waiting) return;
    // Playback has been cleared since, so there is nothing to show times of.
    var isCleared = waiting.session.playbackState === 'none' && waiting.playbackState !== 'none';
    var unit = unitOf(waiting.state);
    if (unit === null && !isCleared) return;
    var held = waiting;
    drop();
    if (!isCleared) pass(held.session, held.state, unit, performance.now() - held.since);
  }

  function drop() {
    if (waiting) clearTimeout(waiting.timer);
    waiting = null;
  }

  MediaSession.prototype.setPositionState = function (state) {
    drop();
    // No state clears the times.
    if (!state || !(state.duration > 0) || !isFinite(state.duration)) {
      return set.apply(this, arguments);
    }
    var session = this;
    waiting = {
      session: session,
      state: state,
      playbackState: session.playbackState,
      since: performance.now(),
      timer: setTimeout(function () { set.call(session); }, patience)
    };
    settle();
  };

  window.addEventListener('message', function (event) {
    var data = event.data;
    if (event.source !== window.parent || !data || data.type !== 'rotor_length') return;
    length = data.milliseconds / 1000;
    settle();
  });
})();
