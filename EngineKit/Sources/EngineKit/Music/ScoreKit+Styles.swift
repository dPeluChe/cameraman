//
//  ScoreKit+Styles.swift
//  EngineKit
//
//  Ready-made background scores, written against the same Kit a custom score uses. They sit under
//  a voice: little melody, nothing bright in the speech range. Add a case to MusicStyle with each.
//

extension ScoreKit {
    static let styles = #"""
    (() => {
    const setup = (m, options, bpm, keys, progressions) => {
      // Seeds in a row must sound apart, so these step with the seed instead of being left to chance.
      const feel = [1, 0.86, 1.14][m.seed % 3];
      m.tempo(options.bpm ?? Math.round(bpm * feel)).key(options.key ?? m.pick(keys));
      return m.pick(progressions);
    };

    /** A quiet figure over the chords: voice, shape and pace depend on the seed. One seed in four has none. */
    const motif = (m) => {
      const beats = [1, 0.5, 2, 0.5, 1, 2, 1][m.seed % 7];
      const shape = [[0, 2, 1, 3], [3, 1, 2, 0], [0, 1, 2, 1], [2, 0, 3, 1], [0, 3, 1, 2]][m.seed % 5];
      const side = (i, width) => (i % 2 ? width : -width);
      const play = [
        (pitch, at, i, bus) => m.bell(pitch, at, { vel: 0.3, bus, decay: 2.5 }),
        (pitch, at, i, bus) => m.pluck(pitch, at, { vel: 0.34, bus, pan: side(i, 0.3) }),
        (pitch, at, i, bus) => m.keys(pitch, at, m.beat * beats * 0.8, { vel: 0.3, bus, pan: side(i, 0.2) }),
        null,
      ][m.seed % 4];
      if (!play) return () => {};
      const bus = m.bus({ gain: 0.5, highpass: 250, lowpass: 3200, reverb: 0.35, delay: 0.2 });
      return (t, chord) => {
        if (!m.active(t, 0.25)) return;
        m.steps(t, 4 / beats, beats, (at, i) => play(chord[shape[i % shape.length] % chord.length] + 12, at, i, bus));
      };
    };

    /** Where a bar falls in a plan of sections of `length` bars. The plan repeats. */
    const form = (plan, length = 8) => bar => {
      const index = Math.floor(bar / length);
      return { index, place: bar % length, part: plan[index % plan.length], next: plan[(index + 1) % plan.length], last: length - 1 };
    };

    const roll = (m, t, beats, options) => beats.forEach((beat, i) => m.snare(t + m.beat * beat, { ...options, vel: options.vel * (0.6 + 0.4 * i / beats.length) }));

    Score.styles.ambient = (m, options) => {
      const home = setup(m, options, 60, ['D major', 'F lydian', 'A minor', 'E minor'], [[0, 3, 5, 4], [0, 5, 3, 4], [0, 4, 5, 3]]);
      const away = m.pick([[3, 0, 5, 1], [5, 4, 3, 4], [1, 3, 5, 3]]);
      const pads = m.bus({ gain: 0.9, reverb: 0.55, highpass: 140, warmth: 0.25, wow: 0.5 });
      const air = m.bus({ gain: 0.5, reverb: 0.8, highpass: 400, lowpass: 3000 });
      const bells = m.bus({ gain: 0.5, reverb: 0.8, delay: 0.35, highpass: 500, lowpass: 3800, pan: 0.15 });
      const low = m.bus({ gain: 0.7, lowpass: 200 });
      const figure = motif(m);
      // A short piece has no time to wait for the melody.
      const at = form(m.duration < m.bar * 16 ? ['open', 'away'] : ['still', 'open', 'away', 'open']);
      let phrase = [];
      m.bars((t, bar) => {
        const { place, part } = at(bar);
        // A phrase comes back through its section, so the bells read as a tune and not as chance.
        if (place === 0) {
          const pace = m.pick([1, 1.5, 2]);
          phrase = m.pick([[0, 4, 2], [4, 2, 7], [7, 4, 8, 2], [2, 4, 9]]).map((step, i) => [step, i * pace]);
        }
        const degree = (part === 'away' ? away : home)[(place / 2) % 4];
        const chord = m.voiced(m.triad(degree, 4, place === 6 ? 5 : 4));
        const cutoff = (part === 'still' ? 620 : part === 'open' ? 860 : 740) + 450 * m.energy(t);
        m.pad(chord, t, m.bar * 2, { vel: 0.42, bus: pads, attack: 3, release: 4, cutoff, wave: 'triangle', spread: 3 });
        if (part !== 'still') figure(t, chord);
        // The upper layer breathes in on every other chord, or carries the section away from home.
        if (m.active(t, 0.35) && (part === 'away' || (part === 'open' && place % 4 === 2))) {
          m.strings(chord.slice(-2).map(note => note + 12), t + m.beat, m.bar * 1.6, { vel: part === 'away' ? 0.24 : 0.17, bus: air, attack: 3, release: 3, cutoff: 1600 });
        }
        if (m.active(t, 0.3)) m.bass(m.degree(part === 'away' && place < 4 ? 0 : degree, 2), t, m.bar * 2, { vel: 0.4, bus: low });
        if (m.active(t, 0.45) && (part !== 'away' || place > 3)) {
          if (place % 4 === 0) phrase.forEach(([step, beat], i) => m.bell(m.degree(step, 5), t + m.beat * (1 + beat), { vel: m.vary(0.34 - i * 0.04, 0.15), bus: bells, decay: 4 }));
          else if (m.chance(0.5)) m.bell(m.degree(m.pick([0, 4, 7]), 5), t + m.beat * m.pick([2, 3, 5]), { vel: m.vary(0.24, 0.3), bus: bells, decay: 4 });
        }
      }, 2);
    };

    Score.styles.lofi = (m, options) => {
      const loops = [[0, 3, 5, 4], [1, 4, 0, 5], [0, 5, 3, 4]];
      const verse = setup(m, options, 74, ['D dorian', 'A minor', 'G dorian', 'F major'], loops);
      const bridge = m.pick([[3, 4, 2, 5], [5, 4, 3, 1], [3, 2, 1, 4]]);
      const keys = m.bus({ gain: 0.9, lowpass: 2600, highpass: 140, reverb: 0.22, pan: -0.08, warmth: 0.5, wow: 1 });
      const drums = m.bus({ gain: 0.72, lowpass: 5600, reverb: 0.05, warmth: 0.4 });
      const low = m.bus({ gain: 0.8, lowpass: 340, warmth: 0.3 });
      const air = m.bus({ gain: 0.6 });
      const figure = motif(m);
      m.vinyl(0, m.duration, { vel: 0.5, bus: air, crackle: 0.5 });
      const swing = 0.17;
      const late = () => m.random() * 0.012;
      // Second chord of the bar and second kick, in beats.
      const comps = [[2.5, 0.3], [1.5, 0.4], [3.5, 0.12]];
      const kicks = [[0, 2.5], [0, 1.75, 2.5], [0, 2.25, 3.5]];
      let comp = comps[0], kick = kicks[0], hush = false;
      m.bars((t, bar) => {
        // Eight-bar sections: verse, verse, bridge, verse. The bridge opens without drums and they come back with a fill.
        const place = bar % 8, section = Math.floor(bar / 8) % 4;
        if (place === 0) { comp = m.pick(comps); kick = m.pick(kicks); }
        const steps = section === 2 ? bridge : verse;
        const degree = steps[bar % 4], next = steps[(bar + 1) % 4];
        hush = section === 2 && place < 4;
        const chord = m.voiced(m.triad(degree, 4, bar % 4 === 3 ? 5 : 4));
        if (section % 2 || place > 3) figure(t, chord);
        chord.forEach((note, i) => m.keys(note, t + i * 0.014 + late(), m.bar * 0.72, { vel: m.vary(0.42, 0.14), bus: keys, pan: [-0.3, 0.2, -0.1, 0.3, 0][i] }));
        if (bar % 2 || m.chance(0.25)) {
          chord.slice(1, 4).forEach((note, i) => m.keys(note, t + m.beat * comp[0] + late(), m.bar * comp[1], { vel: m.vary(0.26, 0.15), bus: keys, pan: 0.25 - i * 0.25 }));
        }
        if (m.active(t, 0.3)) {
          const root = m.degree(degree, 2);
          m.bass(root, t + late(), m.beat * (hush ? 3.4 : 1.4), { vel: 0.55, bus: low });
          if (!hush) {
            m.bass(m.degree(degree + (m.chance(0.35) ? 4 : 0), 2), t + m.beat * 2.5, m.beat * 0.9, { vel: 0.45, bus: low });
            // Walks into the next chord.
            if (bar % 4 === 3 || m.chance(0.2)) m.bass(m.degree(next + (next > degree ? -1 : 1), 2), t + m.beat * 3.5, m.beat * 0.45, { vel: 0.36, bus: low });
          }
        }
        if (m.active(t, 0.4) && !hush) {
          kick.forEach((beat, i) => m.kick(t + m.beat * beat, { vel: i ? 0.4 : 0.55, bus: drums }));
          m.steps(t + m.beat, 2, 2, at => m.snare(at + 0.01 + late(), { vel: m.vary(0.3, 0.1), bus: drums, tone: 1300 }));
          m.steps(t, 8, 0.5, (at, i) => m.hat(at + late() / 2, { vel: m.vary(i % 2 ? 0.13 : 0.22, 0.2), bus: drums, open: i === 7 && place % 4 === 1 }), swing);
          if (m.chance(0.3)) m.snare(t + m.beat * 3.75, { vel: 0.1, bus: drums, tone: 1500 });
          if (place === 7) [3.25, 3.5, 3.75].forEach((beat, i) => m.snare(t + m.beat * beat, { vel: 0.12 + i * 0.05, bus: drums, tone: 1200 + i * 200 }));
        } else if (m.active(t, 0.4)) {
          m.steps(t, 4, 1, at => m.hat(at, { vel: 0.12, bus: drums }));
          if (place === 3) [2.5, 3, 3.25, 3.5, 3.75].forEach((beat, i) => m.snare(t + m.beat * beat, { vel: 0.1 + i * 0.04, bus: drums, tone: 1300 }));
        }
      });
    };

    Score.styles.corporate = (m, options) => {
      const verse = setup(m, options, 104, ['C major', 'G major', 'D major', 'F major'], [[0, 4, 5, 3], [5, 3, 0, 4], [0, 3, 5, 4]]);
      const bridge = m.pick([[3, 4, 5, 5], [1, 3, 5, 4], [3, 0, 1, 4]]);
      const plucks = m.bus({ gain: 0.75, highpass: 200, lowpass: 4200, reverb: 0.25, delay: 0.16, pan: 0.12, warmth: 0.15 });
      const pads = m.bus({ gain: 0.55, reverb: 0.4, highpass: 160 });
      const piano = m.bus({ gain: 0.6, highpass: 180, lowpass: 3400, reverb: 0.3, warmth: 0.2 });
      const low = m.bus({ gain: 0.75, lowpass: 340, warmth: 0.2 });
      const drums = m.bus({ gain: 0.55, lowpass: 7000, reverb: 0.06 });
      const figure = motif(m);
      const at = form(['verse', 'lift', 'bridge', 'lift']);
      const lines = [[0, 2, 1, 3, 2, 4, 3, 2], [0, 1, 2, 3, 4, 3, 2, 1], [2, 0, 3, 1, 4, 2, 3, 1]];
      const basses = [[[0, 0.8], [1, 0.8], [2, 0.8], [3, 0.8]], [[0, 1.3], [1.5, 0.4], [2, 1.3], [3.5, 0.4]], [[0, 0.8], [1.5, 0.8], [2.5, 1.2]]];
      let line = lines[0], groove = basses[0];
      m.bars((t, bar) => {
        const { place, part, last } = at(bar);
        if (place === 0) { line = m.pick(lines); groove = m.pick(basses); }
        const steps = part === 'bridge' ? bridge : verse;
        const degree = steps[bar % 4], next = steps[(bar + 1) % 4];
        const lift = part === 'lift', open = part === 'bridge' && place < 4;
        const chord = m.voiced(m.triad(degree, 4, 3));
        m.pad(lift ? [...chord, chord[0] + 12] : chord, t, m.bar, { vel: lift ? 0.38 : 0.32, bus: pads, attack: 0.4, release: 0.9, cutoff: lift ? 2100 : 1500 });
        if (lift || part === 'verse' && place > 3) figure(t, chord);
        if (part === 'bridge') chord.forEach((note, i) => m.keys(note, t + i * 0.01, m.bar * 0.8, { vel: m.vary(0.4, 0.1), bus: piano, pan: i * 0.2 - 0.2 }));
        if (!open) {
          const notes = [...chord, chord[0] + 12, chord[1] + 12];
          m.steps(t, 8, 0.5, (when, i) => m.pluck(notes[line[i]], when + m.random() * 0.006, { vel: m.vary(i % 4 ? 0.33 : 0.48, 0.12), bus: plucks, pan: i % 2 ? 0.35 : -0.35 }));
        }
        if (m.active(t, 0.3)) {
          const root = m.degree(degree, 2);
          if (open) m.bass(root, t, m.bar * 0.9, { vel: 0.42, bus: low });
          else groove.forEach(([beat, length], i) => m.bass(root, t + m.beat * beat, m.beat * length, { vel: i ? 0.4 : 0.48, bus: low }));
          if (!open && bar % 4 === 3) m.bass(m.degree(next + (next > degree ? -1 : 1), 2), t + m.beat * 3.5, m.beat * 0.4, { vel: 0.34, bus: low });
        }
        if (!m.active(t, 0.42)) return;
        if (open) {
          m.steps(t, 8, 0.5, (when, i) => m.shaker(when, { vel: i % 2 ? 0.22 : 0.12, bus: drums }));
          return;
        }
        const fill = place === last;
        m.steps(t, 4, 1, (when, i) => { if (lift || i % 2 === 0 || part === 'bridge') m.kick(when, { vel: lift ? 0.38 : 0.34, bus: drums }); });
        if (lift) m.steps(t, 4, 1, when => m.hat(when + m.beat / 2, { vel: m.vary(0.2, 0.15), bus: drums, open: true }));
        else m.steps(t, 8, 0.5, (when, i) => m.shaker(when, { vel: m.vary(i % 2 ? 0.3 : 0.18, 0.15), bus: drums }));
        if (part !== 'bridge') m.backbeat(t, { vel: lift ? 0.26 : 0.18, bus: drums, tone: 2200 });
        if (fill) roll(m, t, part === 'bridge' ? [2, 2.5, 3, 3.25, 3.5, 3.75] : [3.25, 3.5, 3.75], { vel: 0.22, bus: drums, tone: 1900 });
        if (fill && part === 'bridge') m.riser(t, m.bar, { vel: 0.12, bus: pads });
      });
    };

    Score.styles.tech = (m, options) => {
      const main = setup(m, options, 118, ['A minor', 'E minor', 'F# minor'], [[0, 5, 2, 6], [0, 3, 5, 4], [0, 6, 5, 6]]);
      const turn = m.pick([[5, 5, 6, 6], [3, 3, 5, 6], [5, 6, 0, 0]]);
      const pulse = m.bus({ gain: 0.6, highpass: 220, lowpass: 2600, reverb: 0.16, delay: 0.3, warmth: 0.2 });
      const pads = m.bus({ gain: 0.5, reverb: 0.5, highpass: 200 });
      const low = m.bus({ gain: 0.8, lowpass: 300, warmth: 0.35 });
      const drums = m.bus({ gain: 0.62, lowpass: 9000, warmth: 0.15 });
      const figure = motif(m);
      const at = form(['groove', 'full', 'break', 'full']);
      // Octave of each eighth note of the bass; null rests.
      const basses = [[0, 0, 0, 0, 0, 0, 0, 0], [0, null, 0, 1, 0, null, 0, 1], [0, 0, null, 0, 0, null, 1, 0]];
      let hits = m.euclid(5, 16), line = basses[0], order = [0, 1, 2];
      m.bars((t, bar) => {
        const { place, part, last } = at(bar);
        if (place === 0) {
          hits = m.euclid(m.pick([5, 6, 7]), 16);
          line = m.pick(basses);
          order = m.pick([[0, 1, 2], [0, 2, 1], [2, 1, 0], [0, 2, 1, 2]]);
        }
        const steps = part === 'break' ? turn : main;
        const degree = steps[bar % 4];
        const full = part === 'full', bare = part === 'break' && place < 4, fill = place === last;
        const chord = m.voiced(m.triad(degree, 4, 3));
        m.pad(chord, t, m.bar, { vel: bare ? 0.36 : 0.3, bus: pads, attack: 0.9, release: 1.2, cutoff: part === 'groove' ? 1200 : 1600 + (part === 'break' ? place * 90 : 0), wave: 'square' });
        if (full) figure(t, chord);
        let played = 0;
        m.steps(t, 16, 0.25, (when, i) => {
          const note = chord[order[played % order.length]] + 12;
          if (hits[i]) { played++; m.keys(note, when, m.beat * 0.2, { vel: m.vary(i % 4 ? 0.28 : 0.36, 0.1), bus: pulse, decay: 0.3, pan: played % 2 ? 0.3 : -0.3 }); }
          else if (full && place > 3 && i % 4 === 2) m.keys(note + 12, when, m.beat * 0.12, { vel: 0.13, bus: pulse, decay: 0.2 });
        });
        if (m.active(t, 0.28)) {
          if (bare) m.bass(m.degree(degree, 2), t, m.bar * 0.95, { vel: 0.4, bus: low });
          else m.steps(t, 8, 0.5, (when, i) => { if (line[i] !== null) m.bass(m.degree(degree, 2) + 12 * line[i], when, m.beat * 0.4, { vel: i % 2 ? 0.44 : 0.52, bus: low }); });
        }
        if (m.active(t, 0.42)) {
          if (bare) {
            m.steps(t, 8, 0.5, (when, i) => m.hat(when, { vel: i % 2 ? 0.13 : 0.07, bus: drums }));
          } else {
            // The last beat before a new section stays empty, so its first kick lands.
            m.steps(t, fill ? 3 : 4, 1, when => m.kick(when, { vel: 0.62, bus: drums, low: 50 }));
            m.steps(t, full ? 16 : 8, full ? 0.25 : 0.5, (when, i) => m.hat(when, { vel: m.vary(full ? [0.1, 0.06, 0.2, 0.07][i % 4] : i % 2 ? 0.2 : 0.1, 0.15), bus: drums, open: full && i % 8 === 6 }));
            if (part !== 'break') m.backbeat(t, { vel: 0.2, bus: drums, tone: 2600 });
          }
          if (fill) roll(m, t, part === 'break' ? [2, 2.5, 3, 3.25, 3.5, 3.75] : [3, 3.5, 3.75], { vel: 0.2, bus: drums, tone: 2200 });
        }
        if (fill && m.active(t, 0.35)) m.riser(t, m.bar, { vel: part === 'break' ? 0.26 : 0.16, bus: pads });
      });
    };

    Score.styles.cinematic = (m, options) => {
      const theme = setup(m, options, 66, ['D minor', 'C minor', 'A minor'], [[0, 5, 2, 6], [0, 3, 5, 4], [0, 5, 3, 4]]);
      const dark = m.pick([[3, 0, 5, 4], [5, 6, 3, 4], [1, 5, 3, 4]]);
      const strings = m.bus({ gain: 0.85, reverb: 0.5, highpass: 110, warmth: 0.2 });
      const low = m.bus({ gain: 0.8, lowpass: 240, reverb: 0.1 });
      const drums = m.bus({ gain: 0.65, reverb: 0.3, lowpass: 1600 });
      const bells = m.bus({ gain: 0.42, reverb: 0.8, delay: 0.25, lowpass: 3600 });
      const piano = m.bus({ gain: 0.5, reverb: 0.6, highpass: 160, lowpass: 2600 });
      const figure = motif(m);
      // Shorter pieces climb faster, so they reach the full part too.
      const total = m.duration / m.bar;
      const plan = total < 10 ? ['pulse', 'full'] : ['calm', 'pulse', 'full', 'dark', 'pulse', 'full'];
      const at = form(plan, total < 5 ? 2 : total < 24 ? 4 : 8);
      m.impact(0.1, { vel: 0.6, bus: drums });
      m.bars((t, bar) => {
        const { index, place, part, next, last } = at(bar);
        const full = part === 'full', closing = place + 1 === last;
        const breath = closing && next === 'full' && m.active(t, 0.42);
        // Everything lets go for a beat and a half before the full part.
        const span = m.bar * 2 - (breath ? m.beat * 1.5 : 0);
        const degree = (part === 'dark' ? dark : theme)[(bar / 2) % 4];
        const chord = m.voiced(m.triad(degree, 3, 3));
        if (part !== 'calm') figure(t, chord.map(note => note + 12));
        const vel = { calm: 0.34, pulse: 0.42, full: 0.52, dark: 0.36 }[part] + 0.24 * m.energy(t);
        m.strings(chord, t, breath ? span - 0.3 : span, { vel, bus: strings, attack: full ? 0.8 : 1.4, release: breath ? 0.5 : 2, cutoff: full ? 2600 : 1900 });
        if (full) m.strings(chord.slice(-2).map(note => note + 12), t, span, { vel: 0.28, bus: strings, attack: 1.2, release: 1.6, cutoff: 2400 });
        if (m.active(t, 0.3)) m.strings([m.degree(degree, 2)], t, breath ? span - 0.3 : span, { vel: 0.5, bus: low, attack: 0.9, release: breath ? 0.5 : 1.6 });
        if (part === 'calm' || part === 'dark') {
          [0, 1, 2, 1].forEach((voice, i) => m.keys(chord[voice] + 12, t + m.beat * (i * 2 + m.random() * 0.03), m.beat * 1.8, { vel: m.vary(0.3, 0.15), bus: piano, decay: 3, pan: i % 2 ? 0.25 : -0.25 }));
        } else if (m.active(t, 0.42) || m.active(t + m.bar, 0.42)) {
          const accents = index % 2 ? 4 : 3;
          m.steps(t, breath ? 13 : 16, 0.5, (when, i) => m.bass(m.degree(degree + (i % 8 === 6 ? 4 : 0), 2), when, m.beat * 0.34, { vel: (i % 8) % accents ? 0.27 : 0.43, bus: low }));
        }
        if (part === 'pulse' && m.active(t, 0.42)) m.kick(t, { vel: 0.45, bus: drums, low: 42 });
        if (full && m.active(t, 0.42)) {
          if (place === 0) m.impact(t, { vel: 0.55, bus: drums });
          const beats = closing ? [0, 3, 4, 5, 6, 6.5, 7, 7.5] : m.pick([[0, 3, 4, 7], [0, 2.5, 4, 6.5, 7], [0, 3, 4, 6, 7]]);
          beats.forEach((beat, i) => m.kick(t + m.beat * beat, { vel: i ? 0.46 : 0.58, bus: drums, low: 42 }));
          m.steps(t, 4, 2, when => m.bell(m.degree(m.pick([0, 2, 4]), 5), when, { vel: 0.24, bus: bells, decay: 3 }));
        }
        if (breath) m.riser(t + m.bar, m.bar, { vel: 0.16, bus: strings });
      }, 2);
    };

    Score.styles.acoustic = (m, options) => {
      const verse = setup(m, options, 92, ['G major', 'D major', 'A major', 'C major'], [[0, 4, 5, 3], [0, 3, 0, 4], [5, 3, 0, 4]]);
      const bridge = m.pick([[5, 4, 3, 3], [1, 4, 5, 3], [3, 4, 5, 4]]);
      const guitar = m.bus({ gain: 0.95, highpass: 120, lowpass: 5200, reverb: 0.28, warmth: 0.2 });
      const strums = m.bus({ gain: 0.6, highpass: 160, lowpass: 4400, reverb: 0.22, warmth: 0.2, pan: -0.18 });
      const low = m.bus({ gain: 0.7, lowpass: 300, warmth: 0.2 });
      const hand = m.bus({ gain: 0.5, lowpass: 8000, reverb: 0.12, pan: 0.2 });
      const box = m.bus({ gain: 0.5, lowpass: 2400, reverb: 0.12 });
      const figure = motif(m);
      const at = form(['pick', 'strum', 'bridge', 'strum']);
      // Order the fingers take the strings: 0 is the root, 4 an octave above the second voice.
      const fingers = [[0, 1, 2, 3, 4, 3, 2, 1], [0, 2, 1, 3, 0, 4, 2, 3], [0, 3, 2, 1, 4, 2, 3, 2]];
      // Beat, then whether the hand comes back up.
      const rhythms = [[[0], [1], [1.5, 1], [2.5, 1], [3], [3.5, 1]], [[0], [1.5, 1], [2], [3], [3.5, 1]], [[0], [0.5, 1], [1], [2.5, 1], [3], [3.5, 1]]];
      const strum = (t, voices, up, vel) => (up ? voices.slice(-3).reverse() : voices).forEach((note, i) =>
        m.pluck(note, t + i * (up ? 0.009 : 0.013), { vel: m.vary(vel, 0.12), bus: strums, damping: 0.55, pan: i * 0.12 - 0.2 }));
      let finger = fingers[0], rhythm = rhythms[0];
      m.bars((t, bar) => {
        const { place, part, last } = at(bar);
        if (place === 0) { finger = m.pick(fingers); rhythm = m.pick(rhythms); }
        const steps = part === 'bridge' ? bridge : verse;
        const degree = steps[bar % 4], next = steps[(bar + 1) % 4];
        const chord = m.voiced(m.triad(degree, 4, 3));
        const root = m.degree(degree, 3);
        const full = part === 'strum', bare = part === 'bridge' && place < 4, fill = place === last;
        const late = () => m.random() * 0.01;
        if (part !== 'bridge' && place > 1) figure(t, chord);
        const strings = [root, ...chord, chord[1] + 12];
        if (bare) {
          strum(t, strings, false, 0.4);
          [2, 3, 1].forEach((voice, i) => m.pluck(chord[voice % 3] + (i === 1 ? 12 : 0), t + m.beat * (2 + i * 0.5) + late(), { vel: m.vary(0.32, 0.15), bus: guitar, damping: 0.3, pan: i * 0.2 - 0.2 }));
        } else {
          m.steps(t, 8, 0.5, (when, i) => {
            if (full && i % 2 && m.chance(0.3)) return;
            m.pluck(strings[finger[i]], when + late(), { vel: m.vary((i % 4 ? 0.42 : 0.56) * (full ? 0.8 : 1), 0.12), bus: guitar, damping: 0.35, pan: [-0.25, -0.1, 0.1, 0.3, 0.2, 0, -0.2, -0.3][i] });
          });
          if (full && m.active(t, 0.35)) rhythm.forEach(([beat, up], i) => strum(t + m.beat * beat + late(), strings, up, up ? 0.2 : i ? 0.27 : 0.34));
        }
        if (m.active(t, 0.32)) {
          m.bass(root - 12, t, m.beat * (bare ? 3.6 : 1.8), { vel: 0.4, bus: low });
          if (!bare) m.bass(root - (bar % 2 ? 12 : 5), t + m.beat * 2, m.beat * 1.4, { vel: 0.32, bus: low });
          if (!bare && bar % 4 === 3) m.bass(m.degree(next + (next > degree ? -1 : 1), 2), t + m.beat * 3.5, m.beat * 0.45, { vel: 0.28, bus: low });
        }
        if (!m.active(t, 0.42) || bare) return;
        m.steps(t, 8, 0.5, (when, i) => m.shaker(when, { vel: m.vary(i % 2 ? 0.34 : 0.2, 0.15), bus: hand }), 0.08);
        if (full) {
          [0, 2.5].forEach((beat, i) => m.kick(t + m.beat * beat, { vel: i ? 0.26 : 0.36, bus: box, low: 62 }));
          m.backbeat(t, { vel: 0.17, bus: box, tone: 1100 });
        }
        if (fill) roll(m, t, part === 'bridge' ? [2.5, 3, 3.25, 3.5, 3.75] : [3.25, 3.5, 3.75], { vel: 0.17, bus: box, tone: 900 });
      });
    };
    })();
    """#
}
