//
//  ScoreKit.swift
//  EngineKit
//
//  The music library a score is written against, in JS because it renders through Web Audio.
//  No dependencies: the page has no base URL to load one from. API in docs/FEATURES/MUSIC.md.
//

enum ScoreKit {
    static let script = engine + "\n" + styles

    /// The JS engine is one script, kept in three files to stay short; the parts join on line boundaries.
    static var engine: String { [engineCore, engineInstruments, engineRender].joined(separator: "\n") }

    static let engineCore = #"""
    (() => {
    const NOTES = { C: 0, 'C#': 1, Db: 1, D: 2, 'D#': 3, Eb: 3, E: 4, F: 5, 'F#': 6, Gb: 6, G: 7, 'G#': 8, Ab: 8, A: 9, 'A#': 10, Bb: 10, B: 11 };
    const SCALES = {
      major: [0, 2, 4, 5, 7, 9, 11], minor: [0, 2, 3, 5, 7, 8, 10], dorian: [0, 2, 3, 5, 7, 9, 10],
      mixolydian: [0, 2, 4, 5, 7, 9, 10], lydian: [0, 2, 4, 6, 7, 9, 11],
      pentatonic: [0, 2, 4, 7, 9], minorPentatonic: [0, 3, 5, 7, 10],
    };
    const CHORDS = { '': [0, 4, 7], m: [0, 3, 7], 7: [0, 4, 7, 10], m7: [0, 3, 7, 10], maj7: [0, 4, 7, 11], sus2: [0, 2, 7], sus4: [0, 5, 7], add9: [0, 4, 7, 14], madd9: [0, 3, 7, 14] };
    const hz = midi => 440 * 2 ** ((midi - 69) / 12);

    function seeded(seed) {
      let a = seed >>> 0;
      return () => {
        a = (a + 0x6D2B79F5) | 0;
        let t = Math.imul(a ^ (a >>> 15), 1 | a);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
      };
    }

    class Kit {
      constructor(ctx, options) {
        this.ctx = ctx;
        this.duration = options.duration;
        this.offset = options.offset ?? 0;
        this.intensity = options.intensity ?? 0.5;
        this.seed = Math.abs(options.seed ?? 1);
        this.random = seeded(options.seed ?? 1);
        this.queue = [];
        this.live = [];
        this.plucks = new Map();
        this.previous = null;

        const limiter = ctx.createDynamicsCompressor();
        limiter.threshold.value = -14;
        limiter.ratio.value = 4;
        limiter.attack.value = 0.01;
        limiter.release.value = 0.25;
        this.master = ctx.createGain();
        this.master.connect(limiter).connect(ctx.destination);

        this.noiseBuffer = this.buffer(2, 1, data => { for (let i = 0; i < data.length; i++) data[i] = this.random() * 2 - 1; });
        this.reverbSend = ctx.createConvolver();
        this.reverbSend.normalize = true;
        this.reverbSend.buffer = this.impulse(3.2);
        this.reverbSend.connect(this.master);
        this.delaySend = ctx.createDelay(2);
        const feedback = ctx.createGain();
        feedback.gain.value = 0.32;
        this.delaySend.connect(feedback).connect(this.delaySend);
        this.delaySend.connect(this.master);
        this.mix = this.bus();
        this.tempo(90);
        this.key('A minor');
      }

      // Time and arrangement

      tempo(bpm) { this.beat = 60 / bpm; this.bar = this.beat * 4; this.delaySend.delayTime.value = this.beat * 0.75; return this; }

      /** Calls fn(t, index) at the start of every bar that fits. */
      bars(fn, every = 1) { for (let i = 0, t = 0; t < this.duration; i += every, t = i * this.bar) fn(t, i); }

      /** Calls fn(time, index) on `count` steps of `beats` from t. `swing` delays the off steps, 0-0.5. */
      steps(t, count, beats, fn, swing = 0) {
        for (let i = 0; i < count; i++) fn(t + (i + (i % 2 ? swing : 0)) * beats * this.beat, i);
      }

      /** Snares on beats 2 and 4 of the bar starting at t. */
      backbeat(t, options) { this.snare(t + this.beat, options); this.snare(t + this.beat * 3, options); }

      /** `hits` onsets spread evenly over `steps`, as booleans. */
      euclid(hits, steps) { return Array.from({ length: steps }, (_, i) => (i * hits) % steps < hits); }

      /** The arc of the piece at time t, 0-1: builds from the start and settles at the end. */
      energy(t) {
        const edge = Math.min(8, this.duration * 0.15);
        const ends = Math.min(1, Math.min(t, this.duration - t) / edge);
        return ends * (0.72 + 0.28 * Math.sin(Math.PI * t / this.duration));
      }

      /** True when the arc and the intensity allow a layer that enters at `level`, 0-1. */
      active(t, level) { return this.energy(t) * (0.55 + 0.9 * this.intensity) >= level; }

      pick(list) { return list[Math.floor(this.random() * list.length)]; }
      chance(p) { return this.random() < p; }
      vary(value, amount = 0.1) { return value * (1 + (this.random() * 2 - 1) * amount); }

      // Pitch

      key(name) {
        const [root, scale = 'minor'] = name.trim().split(/\s+/);
        if (!(root in NOTES) || !SCALES[scale]) throw new Error(`Unknown key '${name}'`);
        this.root = NOTES[root];
        this.scale = SCALES[scale];
        return this;
      }

      /** 'A3' to a MIDI number; numbers pass through. */
      midi(pitch) {
        if (typeof pitch === 'number') return pitch;
        const match = /^([A-G][#b]?)(-?\d)$/.exec(pitch);
        if (!match) throw new Error(`Unknown note '${pitch}'`);
        return NOTES[match[1]] + (Number(match[2]) + 1) * 12;
      }

      /** Scale degree from 0, in the current key. Runs past the octave and below 0. */
      degree(degree, octave = 4) {
        const size = this.scale.length;
        const wrapped = ((degree % size) + size) % size;
        return 12 * (octave + 1 + Math.floor(degree / size)) + this.root + this.scale[wrapped];
      }

      /** Chord stacked in thirds on a scale degree, so it stays in key. */
      triad(degree, octave = 3, size = 3) {
        return Array.from({ length: size }, (_, i) => this.degree(degree + i * 2, octave));
      }

      /** A chord by name: 'Am7', 'Fmaj7', 'Csus2'. */
      chord(name, octave = 3) {
        const match = /^([A-G][#b]?)(.*)$/.exec(name);
        if (!match || !(match[2] in CHORDS)) throw new Error(`Unknown chord '${name}'`);
        return CHORDS[match[2]].map(step => 12 * (octave + 1) + NOTES[match[1]] + step);
      }

      /** This chord in the inversion closest to the last one, so voices move as little as possible. */
      voiced(chord) {
        let best = chord;
        if (this.previous) {
          const center = this.previous.reduce((a, b) => a + b) / this.previous.length;
          let lowest = Infinity;
          for (let octave = -2; octave <= 2; octave++) {
            for (let turn = 0; turn < chord.length; turn++) {
              const candidate = chord.map((note, i) => note + 12 * (octave + (i < turn ? 1 : 0)));
              const distance = Math.abs(candidate.reduce((a, b) => a + b) / candidate.length - center);
              if (distance < lowest) { lowest = distance; best = candidate; }
            }
          }
        }
        this.previous = best;
        return best;
      }

      // Routing

      /** A mix channel. gain, pan -1..1, lowpass and highpass in Hz, reverb and delay sends 0-1.
          warmth 0-1 rounds peaks like tape; wow 0-1 drifts the pitch like a worn one. */
      bus({ gain = 1, pan = 0, lowpass, highpass, reverb = 0, delay = 0, warmth = 0, wow = 0 } = {}) {
        const ctx = this.ctx;
        const input = ctx.createGain();
        input.gain.value = gain;
        let tail = input;
        if (wow) tail = tail.connect(this.drift(wow));
        if (warmth) tail = tail.connect(this.saturator(warmth));
        if (highpass) tail = tail.connect(this.filter('highpass', highpass));
        if (lowpass) tail = tail.connect(this.filter('lowpass', lowpass));
        const panner = ctx.createStereoPanner();
        panner.pan.value = pan;
        tail.connect(panner).connect(this.master);
        const send = (amount, target) => {
          if (amount <= 0) return;
          const level = ctx.createGain();
          level.gain.value = amount;
          tail.connect(level).connect(target);
        };
        send(reverb, this.reverbSend);
        send(delay, this.delaySend);
        return input;
      }

      saturator(amount) {
        const node = this.ctx.createWaveShaper();
        const drive = 1 + amount * 3;
        node.curve = Float32Array.from({ length: 2049 }, (_, i) => Math.tanh((i / 1024 - 1) * drive) / drive);
        node.oversample = '2x';
        return node;
      }

      /** Rates divide SEAM, so the drift is at the same point in every segment. */
      drift(amount) {
        const node = this.ctx.createDelay(0.05);
        node.delayTime.value = 0.012;
        for (const [rate, seconds] of [[0.5, 0.0011], [1.25, 0.00025]]) {
          const lfo = this.ctx.createOscillator();
          const depth = this.ctx.createGain();
          lfo.frequency.value = rate;
          depth.gain.value = seconds * amount;
          lfo.connect(depth).connect(node.delayTime);
          lfo.start();
        }
        return node;
      }

      /** A bus input offset in the stereo field, for one voice. */
      panned(bus, pan, end) {
        if (!pan) return bus;
        const node = this.ctx.createStereoPanner();
        node.pan.value = pan;
        node.connect(bus);
        this.retire(end, node);
        return node;
      }

      filter(type, frequency, q = 0.7) {
        const node = this.ctx.createBiquadFilter();
        node.type = type;
        node.frequency.value = frequency;
        node.Q.value = q;
        return node;
      }

    """#
}
