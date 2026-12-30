// All timestamps are seconds. Map the host's monotonic clock to this browser's
// performance clock using four timestamps, excluding processing on the Mac.
class ClockFit {
  samples = [];
  shift = null;
  rtt = null;
  last = null;

  add(a, b, c, d) {
    const rtt = d - a - (c - b);
    const shift = (a - b + d - c) / 2;
    if (![a,b,c,d].every(Number.isFinite) || b > c || rtt < 0 || rtt > 0.3) return false;
    this.last = d;
    this.samples.push({rtt, shift});
    if (this.samples.length > 16) this.samples.shift();
    if (this.samples.length < 7) return false;
    const best = [...this.samples].sort((x,y) => x.rtt - y.rtt).slice(0,3);
    this.rtt = best[0].rtt;
    const target = best.map(x => x.shift).sort((x,y) => x - y)[1];
    if (this.shift === null) this.shift = target;
    else this.shift += clamp((target - this.shift) * 0.25, -0.0005, 0.0005);
    return true;
  }
}

function clamp(value, min, max) { return Math.max(min, Math.min(value, max)); }

// Estimate the audio frame actually reaching the output device at performance
// time zero. Filter noisy browser readouts; never add the latency twice.
class OutputClock {
  offset = null;
  sample(context, now) {
    const stamp = context.getOutputTimestamp?.();
    const latency = (context.baseLatency || 0) + (context.outputLatency || 0);
    let value = context.currentTime - now - latency;
    if (stamp?.contextTime > 0 && stamp.performanceTime > 0 &&
        Math.abs(now - stamp.performanceTime / 1000) < 0.5) {
      value = stamp.contextTime - stamp.performanceTime / 1000;
    }
    if (this.offset === null || Math.abs(value - this.offset) > 0.08) this.offset = value;
    else this.offset += clamp((value - this.offset) * 0.04, -0.0001, 0.0001);
    return this.offset;
  }
}

// Keep consecutive packets on one sample timeline. A clock adjustment changes
// the rate slightly instead of introducing a silent gap or overlapping samples.
class Timeline {
  end = null;
  rawEnd = null;
  fraction = 0;
  plan(when, duration, target, current, rate) {
    if (![when,duration,target,current,rate].every(Number.isFinite) ||
        duration <= 0 || duration > 0.1 || rate <= 0 || target < current + 0.008 ||
        target > current + 1.6 || (this.rawEnd !== null && when < this.rawEnd - duration * 0.5)) return null;
    const error = target - this.end;
    const adjacent = this.end !== null && Math.abs(when - this.rawEnd) < Math.min(0.002, duration * 0.5)
      && Math.abs(error) < 0.018 && this.end >= current + 0.005;
    const start = adjacent ? this.end : Math.round(target * rate) / rate;
    if (!adjacent) this.fraction = 0;
    const ideal = duration * rate * (adjacent ? 1 + clamp(error / 0.25, -0.003, 0.003) : 1) + this.fraction;
    const frames = Math.round(ideal);
    this.fraction = ideal - frames;
    this.end = start + frames / rate;
    this.rawEnd = when + duration;
    return {start, frames, adjacent};
  }
}

if (typeof module !== 'undefined') module.exports = {ClockFit, OutputClock, Timeline, clamp};

// Increase the restart runway after packet bursts, without moving an individual
// listener off the shared host timeline. Stable playback uses the whole queue.
class Runway {
  previous=null;
  jitter=0;
  ready(when,arrival,lead,continuous){
    const transit=arrival-when;
    if(this.previous!==null){
      const change=Math.min(0.25,Math.abs(transit-this.previous));
      this.jitter=Math.max(this.jitter*0.97,change);
    }
    this.previous=transit;
    return continuous || lead>=clamp(0.025+this.jitter,0.025,0.18);
  }
}
if(typeof module!=='undefined')module.exports.Runway=Runway;
