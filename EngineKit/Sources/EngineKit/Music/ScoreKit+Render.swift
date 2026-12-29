//
//  ScoreKit+Render.swift
//  EngineKit
//
//  Engine part 3: the Kit's building blocks and scheduling, and the segmented render. Joined by ScoreKit.engine.
//

extension ScoreKit {
    static let engineRender = #"""
      // Building blocks

      oscillator(type, frequency, start, stop, cents = 0) {
        const node = this.ctx.createOscillator();
        node.type = type;
        node.frequency.value = frequency;
        node.detune.value = cents;
        node.start(start);
        node.stop(stop);
        this.retire(stop, node);
        return node;
      }

      envelope(t, attack, decay, sustain, hold, release, peak) {
        const node = this.ctx.createGain();
        node.gain.setValueAtTime(0, t);
        node.gain.linearRampToValueAtTime(peak, t + attack);
        if (decay > 0) node.gain.setTargetAtTime(peak * sustain, t + attack, decay / 3);
        node.gain.setValueAtTime(peak * sustain, Math.max(t + attack, t + hold));
        node.gain.linearRampToValueAtTime(0, t + hold + release);
        return node;
      }

      decay(t, end, peak, floor = 0.001, attack = 0) {
        const node = this.ctx.createGain();
        node.gain.setValueAtTime(attack ? 0 : peak, t);
        if (attack) node.gain.linearRampToValueAtTime(peak, t + attack);
        node.gain.exponentialRampToValueAtTime(floor, end);
        return node;
      }

      noiseSource(start, stop) {
        const node = this.ctx.createBufferSource();
        node.buffer = this.noiseBuffer;
        node.loop = true;
        node.start(start, this.random() * 1.5);
        node.stop(stop);
        this.retire(stop, node);
        return node;
      }

      burst(t, length, filter, level, bus, attack = 0) {
        const end = t + length;
        const amp = this.ctx.createGain();
        amp.gain.setValueAtTime(attack ? 0.0001 : level, t);
        if (attack) amp.gain.linearRampToValueAtTime(level, t + attack);
        amp.gain.exponentialRampToValueAtTime(0.001, end);
        this.noiseSource(t, end).connect(filter).connect(amp).connect(bus);
        this.retire(end, filter, amp);
      }

      buffer(seconds, channels, fill) {
        const buffer = this.ctx.createBuffer(channels, Math.round(seconds * this.ctx.sampleRate), this.ctx.sampleRate);
        for (let c = 0; c < channels; c++) fill(buffer.getChannelData(c), c);
        return buffer;
      }

      impulse(seconds) {
        const rate = this.ctx.sampleRate;
        return this.buffer(seconds, 2, data => {
          let low = 0;
          for (let i = 0; i < data.length; i++) {
            const time = i / rate;
            low += ((this.random() * 2 - 1) - low) * Math.max(0.08, 0.5 * Math.exp(-time * 1.4));
            data[i] = low * Math.exp(-time * 6.9 / seconds) * Math.min(1, time / 0.012);
          }
        });
      }

      pluckBuffer(midi, damping) {
        const id = `${midi}/${damping}`;
        if (this.plucks.has(id)) return this.plucks.get(id);
        const rate = this.ctx.sampleRate;
        const period = Math.max(2, Math.round(rate / hz(midi)));
        const ring = new Float32Array(period);
        // Its own dice: a string must sound the same in every segment.
        const random = seeded(this.seed * 131 + midi);
        let last = 0;
        for (let i = 0; i < period; i++) { last += ((random() * 2 - 1) - last) * 0.6; ring[i] = last; }
        const loss = 0.5 * (1 - 0.0016 * (1 - damping) - 0.008 * damping);
        const seconds = Math.min(3.5, 1.2 + 110 / hz(midi) * 4);
        const buffer = this.buffer(seconds, 1, data => {
          for (let i = 0; i < data.length; i++) {
            const at = i % period, next = (at + 1) % period;
            data[i] = ring[at] * Math.min(1, (data.length - i) / (rate * 0.05));
            ring[at] = (ring[at] + ring[next]) * loss * (1 + 0.0005);
          }
        });
        this.plucks.set(id, buffer);
        return buffer;
      }

      // Scheduling: thousands of idle nodes slow every render quantum, so a voice exists only near its time.

      /** `held` keeps a voice that began before this segment and still sounds in it. */
      later(t, build, held = false) {
        const at = t - this.offset;
        if (t < this.duration && (at >= 0 || held)) this.queue.push({ t: at, build: () => build(at) });
      }

      retire(end, ...nodes) { for (const node of nodes) this.live.push({ end, node }); }

      flush(now, until) {
        this.queue = this.queue.filter(event => (event.t < until ? (event.build(), false) : true));
        this.live = this.live.filter(voice => (voice.end < now ? (voice.node.disconnect(), false) : true));
      }
    }

    const WINDOW = 4;
    /** Segments start on multiples of this many seconds. */
    const SEAM = 4;
    const CROSSFADE = 0.05;

    /** Renders `from` to `to` in whole seconds, after `lead` seconds that settle the reverb and the notes still sounding. */
    async function segment({ code, style, options, sampleRate }, from, to, lead) {
      const offset = Math.max(0, from - lead);
      const length = to - offset;
      const ctx = new OfflineAudioContext(2, Math.round(length * sampleRate), sampleRate);
      const kit = new Kit(ctx, { ...options, offset });
      Math.random = kit.random;
      if (style) {
        if (!Score.styles[style]) throw new Error(`Unknown style '${style}'`);
        Score.styles[style](kit, options);
      } else {
        new Function('m', 'options', code)(kit, options);
      }
      kit.queue.sort((a, b) => a.t - b.t);
      kit.flush(0, WINDOW * 2);
      for (let at = WINDOW; at < length - 0.1; at += WINDOW) {
        ctx.suspend(at).then(() => { kit.flush(at, at + WINDOW * 2); ctx.resume(); });
      }
      const rendered = await ctx.startRendering();
      const skip = Math.round((from - offset) * sampleRate);
      return { channels: [0, 1].map(c => rendered.getChannelData(c).subarray(skip)) };
    }

    /** Each segment renders on its own thread. A custom score can hold a note for any time, so it stays whole. */
    async function render(request) {
      const { style, options, sampleRate } = request;
      const { duration } = options;
      const count = style ? Math.max(1, Math.min(4, Math.floor((navigator.hardwareConcurrency || 4) / 2), Math.floor(duration / 45))) : 1;
      const starts = Array.from({ length: count }, (_, i) => Math.round(i * duration / count / SEAM) * SEAM);
      // The longest voice in the styles is two bars and its release. None goes below 48 bpm unless asked to.
      const lead = Math.ceil((480 / (options.bpm ?? 48) + 8) / SEAM) * SEAM;
      const parts = await Promise.all(starts.map((from, i) =>
        segment(request, from, i + 1 < count ? starts[i + 1] + CROSSFADE : duration, lead)));

      const total = Math.round(duration * sampleRate);
      const overlap = Math.round(CROSSFADE * sampleRate);
      const channels = [0, 1].map(c => {
        if (count === 1) return parts[0].channels[c];
        const out = new Float32Array(total);
        parts.forEach((part, p) => {
          const data = part.channels[c], at = Math.round(starts[p] * sampleRate);
          const head = p ? overlap : 0, end = Math.min(data.length, total - at);
          for (let i = 0; i < head; i++) out[at + i] = out[at + i] * (1 - i / head) + data[i] * (i / head);
          out.set(data.subarray(head, end), at + head);
        });
        return out;
      });
      finish(channels, duration, sampleRate);
      Score.channels = channels;
      return channels[0].length;
    }

    /** Fades the ends and sets the level: same loudness for every score, so one clip volume suits them all. */
    function finish(channels, duration, sampleRate) {
      const fadeIn = Math.min(0.8, duration * 0.1) * sampleRate, fadeOut = Math.min(3, duration * 0.1) * sampleRate;
      let peak = 0;
      for (const data of channels) {
        const length = data.length;
        for (let i = 0; i < fadeIn; i++) data[i] *= i / fadeIn;
        for (let i = Math.max(0, Math.ceil(length - fadeOut)); i < length; i++) data[i] *= (length - i) / fadeOut;
        for (let i = 0; i < length; i++) peak = Math.max(peak, Math.abs(data[i]));
      }
      if (!isFinite(peak)) throw new Error('The score produced invalid audio.');
      if (peak <= 0.0005) throw new Error('The score made no sound.');
      const scale = Math.min(0.84 / peak, 10 ** ((TARGET_LUFS - loudness(channels, sampleRate)) / 20));
      for (const data of channels) for (let i = 0; i < data.length; i++) data[i] *= scale;
    }

    const TARGET_LUFS = -16;

    /** Integrated loudness (BS.1770, coefficients for 48 kHz), in blocks of 400 ms that do not overlap. */
    function loudness(channels, sampleRate) {
      const size = Math.round(sampleRate * 0.4);
      const blocks = new Float64Array(Math.ceil(channels[0].length / size));
      for (const data of channels) {
        let a1 = 0, a2 = 0, b1 = 0, b2 = 0, block = 0, left = size, sum = 0;
        for (let i = 0; i < data.length; i++) {
          const a = data[i] + 1.69065929318241 * a1 - 0.73248077421585 * a2;
          const shelf = 1.53512485958697 * a - 2.69169618940638 * a1 + 1.19839281085285 * a2;
          a2 = a1; a1 = a;
          const b = shelf + 1.99004745483398 * b1 - 0.99007225036621 * b2;
          const out = b - 2 * b1 + b2;
          b2 = b1; b1 = b;
          sum += out * out;
          if (--left === 0) { blocks[block++] += sum / size; sum = 0; left = size; }
        }
        if (block < blocks.length) blocks[block] += sum / (size - left || size);
      }
      const level = power => -0.691 + 10 * Math.log10(power);
      const mean = list => list.reduce((a, b) => a + b, 0) / list.length;
      const heard = Array.from(blocks).filter(power => power > 0 && level(power) > -70);
      if (!heard.length) return level(mean(Array.from(blocks)) || 1e-9);
      const gate = level(mean(heard)) - 10;
      return level(mean(heard.filter(power => level(power) > gate)));
    }

    /** One stretch of the rendered audio as base64: left samples then right, Float32. */
    function chunk(start, count) {
      const [left, right] = Score.channels;
      const samples = new Float32Array(count * 2);
      samples.set(left.subarray(start, start + count), 0);
      samples.set(right.subarray(start, start + count), count);
      const bytes = new Uint8Array(samples.buffer);
      let binary = '';
      for (let i = 0; i < bytes.length; i += 32768) binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
      return btoa(binary);
    }

    window.Score = { render, chunk, styles: {} };
    })();
    """#
}
