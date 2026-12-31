// Runs in every frame of the web player's page before the frame's own scripts,
// to keep the times on the lock screen right.
//
// Spotify's SDK sets them from its own frame, in milliseconds, while the Media
// Session API takes seconds. The page tells the frame how long the track is.
// Times that match that length in milliseconds are turned into seconds, and
// times that match it in seconds are passed on as they are, whatever the SDK
// does by then. See docs/web-player.md.
(function () {
  if (window === window.top || !('MediaSession' in window)) return;

  var set = MediaSession.prototype.setPositionState;

  // How long to wait for the length of a new track, in milliseconds.
  var patience = 1000;

  // The current track's length, in seconds.
  var length = null;

  // The last times that fit no known length yet.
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

  function settle(isLate) {
    if (!waiting) return;
    var unit = unitOf(waiting.state);
    // Without a length to compare with, the times stay as they were given.
    if (unit === null && !isLate) return;
    clearTimeout(waiting.timer);
    var held = waiting;
    waiting = null;
    pass(held.session, held.state, unit || 1, performance.now() - held.since);
  }

  MediaSession.prototype.setPositionState = function (state) {
    if (waiting) clearTimeout(waiting.timer);
    waiting = null;
    // No state clears the times.
    if (!state || !(state.duration > 0) || !isFinite(state.duration)) {
      return set.apply(this, arguments);
    }
    waiting = {
      session: this,
      state: state,
      since: performance.now(),
      timer: setTimeout(function () { settle(true); }, patience)
    };
    settle(false);
  };

  window.addEventListener('message', function (event) {
    var data = event.data;
    if (event.source !== window.parent || !data || data.type !== 'rotor_length') return;
    length = data.milliseconds / 1000;
    settle(false);
  });
})();
