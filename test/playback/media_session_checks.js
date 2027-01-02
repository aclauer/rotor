// Runs the script given as the first argument in a made-up frame, over a
// Media Session that records the times it gets. Run by
// media_session_test.dart.
const assert = require('assert');
const fs = require('fs');
const vm = require('vm');

const source = fs.readFileSync(process.argv[2], 'utf8');

function frame() {
  let now = 0;
  let timers = [];
  let listener;
  const got = [];
  class MediaSession {
    playbackState = 'playing';
    setPositionState(state) { got.push(state && { ...state }); }
  }
  const parent = {};
  vm.runInNewContext(source, {
    window: {
      parent, top: {}, MediaSession,
      addEventListener: (name, listen) => { listener = listen; }
    },
    MediaSession,
    performance: { now: () => now },
    setTimeout: (run, wait) => {
      const timer = { run, at: now + wait };
      timers.push(timer);
      return timer;
    },
    clearTimeout: (timer) => { timers = timers.filter((other) => other !== timer); }
  });
  const session = new MediaSession();
  return {
    session,
    got,
    play: (position, duration) => session.setPositionState({ position, duration }),
    tellLength: (milliseconds, from = parent) =>
      listener({ source: from, data: { type: 'rotor_length', milliseconds } }),
    wait: (milliseconds) => {
      now += milliseconds;
      const due = timers.filter((timer) => timer.at <= now);
      timers = timers.filter((timer) => timer.at > now);
      due.forEach((timer) => timer.run());
    }
  };
}

const checks = {
  'milliseconds become seconds': (f) => {
    f.tellLength(355200);
    f.play(38500, 355200);
    assert.deepEqual(f.got, [{ position: 38.5, duration: 355.2 }]);
  },
  'seconds stay as they are': (f) => {
    f.tellLength(355200);
    f.play(38.5, 355.2);
    assert.deepEqual(f.got, [{ position: 38.5, duration: 355.2 }]);
  },
  'an item of many hours, in either unit': (f) => {
    f.tellLength(36000000);
    f.play(3600000, 36000000);
    f.play(3600, 36000);
    const times = { position: 3600, duration: 36000 };
    assert.deepEqual(f.got, [times, times]);
  },
  'a new song waits for its length, and moves on meanwhile': (f) => {
    f.tellLength(355200);
    f.play(0, 200000);
    f.wait(500);
    assert.deepEqual(f.got, []);
    f.tellLength(200000);
    assert.deepEqual(f.got, [{ position: 0.5, duration: 200 }]);
    f.wait(5000);
    assert.equal(f.got.length, 1);
  },
  'without a length, no times show': (f) => {
    f.play(5000, 200000);
    f.wait(60000);
    assert.deepEqual(f.got, [undefined]);
  },
  'a late length still brings the right times': (f) => {
    f.play(5000, 200000);
    f.wait(3000);
    f.tellLength(200000);
    assert.deepEqual(f.got, [undefined, { position: 8, duration: 200 }]);
  },
  'while paused, the position stands still': (f) => {
    f.session.playbackState = 'paused';
    f.play(5000, 200000);
    f.wait(3000);
    f.tellLength(200000);
    assert.deepEqual(f.got.pop(), { position: 5, duration: 200 });
  },
  'only the newest times count': (f) => {
    f.play(0, 100000);
    f.play(0, 200000);
    f.tellLength(100000);
    f.tellLength(200000);
    assert.deepEqual(f.got, [{ position: 0, duration: 200 }]);
  },
  'cleared times stay cleared': (f) => {
    f.play(5000, 200000);
    f.session.setPositionState();
    f.tellLength(200000);
    f.wait(5000);
    assert.deepEqual(f.got, [undefined]);
  },
  'cleared playback gets no times': (f) => {
    f.play(5000, 200000);
    f.session.playbackState = 'none';
    f.tellLength(200000);
    f.wait(5000);
    assert.deepEqual(f.got, []);
  },
  'only the page around the frame is listened to': (f) => {
    f.tellLength(200000, {});
    f.play(5000, 200000);
    assert.deepEqual(f.got, []);
  }
};

for (const [name, check] of Object.entries(checks)) {
  try {
    check(frame());
  } catch (error) {
    console.error(`${name}: ${error.message}`);
    process.exitCode = 1;
  }
}
console.log(`${Object.keys(checks).length} checks ran`);
