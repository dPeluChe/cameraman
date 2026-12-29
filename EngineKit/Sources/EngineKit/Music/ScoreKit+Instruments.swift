//
//  ScoreKit+Instruments.swift
//  EngineKit
//
//  Engine part 2: the Kit's instruments (pads, keys, drums, effects). Joined by ScoreKit.engine.
//

extension ScoreKit {
    static let engineInstruments = #"""
      // Instruments: pitch is 'A3' or a MIDI number, a chord an array of them. All take { vel, bus }.

      pad(chord, t, dur, { vel = 0.5, bus = this.mix, attack = 1.6, release = 2.4, cutoff = 900, wave = 'sawtooth', spread = 7 } = {}) {
        this.later(t, t => {
          const end = t + dur + release;
          const amp = this.envelope(t, attack, 0, 1, dur, release, vel / Math.sqrt(chord.length) * 0.5);
          amp.connect(bus);
          for (const [cents, pan] of [[-spread, -0.6], [0, 0], [spread, 0.6]]) {
            const filter = this.filter('lowpass', cutoff, 0.5);
            filter.frequency.setValueAtTime(cutoff * 0.6, t);
            filter.frequency.linearRampToValueAtTime(cutoff, t + dur * 0.6);
            filter.frequency.linearRampToValueAtTime(cutoff * 0.7, end);
            filter.connect(this.panned(amp, pan, end));
            for (const pitch of chord) this.oscillator(wave, hz(this.midi(pitch)), t, end, cents).connect(filter);
            this.retire(end, filter);
          }
          this.retire(end, amp);
        });
      }

      strings(chord, t, dur, { vel = 0.5, bus = this.mix, attack = 0.7, release = 1.6, cutoff = 2200 } = {}) {
        this.later(t, t => {
          const end = t + dur + release;
          const filter = this.filter('lowpass', cutoff, 0.4);
          const amp = this.envelope(t, attack, 0, 1, dur, release, vel / Math.sqrt(chord.length) * 0.4);
          filter.connect(amp).connect(bus);
          const lfo = this.oscillator('sine', 4.6, t, end);
          const depth = this.ctx.createGain();
          depth.gain.value = 5;
          lfo.connect(depth);
          for (const pitch of chord) {
            for (const cents of [-11, -4, 4, 11]) {
              const voice = this.oscillator('sawtooth', hz(this.midi(pitch)), t, end, cents);
              depth.connect(voice.detune);
              voice.connect(filter);
            }
          }
          this.retire(end, filter, amp, depth);
        });
      }

      /** Electric piano: two FM pairs, a soft body and a short bright tine. */
      keys(pitch, t, dur, { vel = 0.5, bus = this.mix, decay = 1.8, pan = 0 } = {}) {
        this.later(t, t => {
          const frequency = hz(this.midi(pitch));
          const end = t + dur + 0.3;
          const amp = this.envelope(t, 0.004, decay, 0.15, dur, 0.3, vel * 0.42);
          amp.connect(this.panned(bus, pan, end));
          const fm = (ratio, index, fall, level) => {
            const carrier = this.oscillator('sine', frequency, t, end);
            const modulator = this.oscillator('sine', frequency * ratio, t, end);
            const depth = this.ctx.createGain();
            depth.gain.setValueAtTime(frequency * index, t);
            depth.gain.exponentialRampToValueAtTime(Math.max(0.01, frequency * index * 0.02), t + fall);
            const gain = this.ctx.createGain();
            gain.gain.value = level;
            modulator.connect(depth).connect(carrier.frequency);
            carrier.connect(gain).connect(amp);
            this.retire(end, depth, gain);
          };
          fm(1, 0.9, 0.9, 1);
          fm(14, 0.5, 0.12, 0.22);
          this.retire(end, amp);
        });
      }

      /** Plucked string (Karplus-Strong): guitar or harp depending on the register. */
      pluck(pitch, t, { vel = 0.5, bus = this.mix, damping = 0.5, pan = 0 } = {}) {
        this.later(t, t => {
          const midi = Math.round(this.midi(pitch));
          const source = this.ctx.createBufferSource();
          source.buffer = this.pluckBuffer(midi, damping);
          const gain = this.ctx.createGain();
          gain.gain.value = vel * 1.1;
          // Its period is a whole number of samples, and averaging takes half a sample off it: this puts it in tune.
          const frequency = hz(midi), rate = this.ctx.sampleRate;
          source.playbackRate.value = frequency * (Math.max(2, Math.round(rate / frequency)) - 0.5) / rate;
          const end = t + source.buffer.duration / source.playbackRate.value;
          source.connect(gain).connect(this.panned(bus, pan, end));
          source.start(t);
          this.retire(end, source, gain);
        });
      }

      bass(pitch, t, dur, { vel = 0.5, bus = this.mix, cutoff = 420 } = {}) {
        this.later(t, t => {
          const frequency = hz(this.midi(pitch));
          const end = t + dur + 0.08;
          const filter = this.filter('lowpass', cutoff);
          const amp = this.envelope(t, 0.008, 0.2, 0.75, dur, 0.08, vel * 0.32);
          filter.connect(amp).connect(bus);
          this.oscillator('triangle', frequency, t, end).connect(filter);
          this.oscillator('sine', frequency, t, end).connect(filter);
          this.retire(end, filter, amp);
        });
      }

      bell(pitch, t, { vel = 0.5, bus = this.mix, decay = 3 } = {}) {
        this.later(t, t => {
          const frequency = hz(this.midi(pitch));
          const end = t + decay;
          const amp = this.decay(t, end, vel * 0.16, 0.0001, 0.004);
          const carrier = this.oscillator('sine', frequency, t, end);
          const modulator = this.oscillator('sine', frequency * 3.01, t, end);
          const depth = this.ctx.createGain();
          depth.gain.setValueAtTime(frequency * 1.4, t);
          depth.gain.exponentialRampToValueAtTime(1, t + decay * 0.5);
          modulator.connect(depth).connect(carrier.frequency);
          carrier.connect(amp).connect(bus);
          this.retire(end, amp, depth);
        });
      }

      kick(t, { vel = 0.8, bus = this.mix, low = 54 } = {}) {
        this.later(t, t => {
          const end = t + 0.34;
          const voice = this.oscillator('sine', 130, t, end);
          voice.frequency.exponentialRampToValueAtTime(low, t + 0.1);
          const amp = this.decay(t, end, vel * 0.5);
          voice.connect(amp).connect(bus);
          this.burst(t, 0.012, this.filter('bandpass', 2600, 0.7), vel * 0.18, bus);
          this.retire(end, amp);
        });
      }

      snare(t, { vel = 0.5, bus = this.mix, tone = 1700 } = {}) {
        this.later(t, t => {
          this.burst(t, 0.18, this.filter('bandpass', tone, 0.8), vel * 0.8, bus);
          const end = t + 0.1;
          const amp = this.decay(t, end, vel * 0.3);
          this.oscillator('triangle', 190, t, end).connect(amp).connect(bus);
          this.retire(end, amp);
        });
      }

      hat(t, { vel = 0.3, bus = this.mix, open = false } = {}) {
        this.later(t, t => this.burst(t, open ? 0.22 : 0.05, this.filter('highpass', 7500), vel * 0.5, bus));
      }

      shaker(t, { vel = 0.3, bus = this.mix } = {}) {
        this.later(t, t => this.burst(t, 0.07, this.filter('bandpass', 5200, 1.2), vel * 0.5, bus, 0.018));
      }

      /** A low hit to mark a moment. */
      impact(t, { vel = 0.8, bus = this.mix } = {}) {
        this.later(t, t => {
          const end = t + 2.2;
          const voice = this.oscillator('sine', 72, t, end);
          voice.frequency.exponentialRampToValueAtTime(34, t + 1.1);
          const amp = this.decay(t, end, vel * 0.8);
          voice.connect(amp).connect(bus);
          this.burst(t, 0.5, this.filter('lowpass', 900), vel * 0.4, bus);
          this.retire(end, amp);
        });
      }

      /** Filtered noise that swells over `dur`, to lead into a section. */
      riser(t, dur, { vel = 0.3, bus = this.mix } = {}) {
        this.later(t, t => {
          const end = t + dur;
          const filter = this.filter('bandpass', 300, 1.5);
          filter.frequency.exponentialRampToValueAtTime(6000, end);
          const amp = this.ctx.createGain();
          amp.gain.setValueAtTime(0.0001, t);
          amp.gain.exponentialRampToValueAtTime(vel * 0.5, end - 0.05);
          amp.gain.linearRampToValueAtTime(0, end);
          this.noiseSource(t, end).connect(filter).connect(amp).connect(bus);
          this.retire(end, filter, amp);
        });
      }

      /** Vinyl surface: hiss with optional `crackle` clicks, over a whole span. */
      vinyl(t, dur, { vel = 0.5, bus = this.mix, crackle = 0 } = {}) {
        this.later(t, t => {
          const end = t + dur;
          const source = this.ctx.createBufferSource();
          source.buffer = this.buffer(6, 2, data => {
            for (let i = 0; i < data.length; i++) {
              const click = this.random() < 0.00012 * crackle ? (this.random() - 0.5) * 3 : 0;
              data[i] = (this.random() - 0.5) * 0.012 + click;
            }
          });
          source.loop = true;
          const filter = this.filter('bandpass', 2400, 0.4);
          const gain = this.ctx.createGain();
          gain.gain.value = vel * 0.25;
          source.connect(filter).connect(gain).connect(bus);
          source.start(Math.max(0, t));
          source.stop(end);
          this.retire(end, source, filter, gain);
        }, true);
      }

    """#
}
