// All timestamps are seconds. Map the host's monotonic clock to this browser's
// performance clock using four timestamps, excluding processing on the Mac.
class ClockFit {
  samples = [];
  shift = null;
  rtt = null;
  last = null;
  waitingSince = null;
  anchor = null;

  // Take extra measurements as the initial burst of connection traffic clears.
  // Bound the cadence even when pongs are missing or a tab is backgrounded.
  get interval(){
    if(this.shift===null)return this.anchor===null ? .1 : .5;
    return this.samples.length<20 ? .25 : 1;
  }

  // With no usable probes, preserve the audio timeline locally while we
  // continue measuring. Never treat packet arrival as a host clock sample.
  target(when, arrival, offset, current) {
    if (![when,arrival,offset,current].every(Number.isFinite)) return null;
    if (this.shift!==null) return when+this.shift+offset;
    this.waitingSince ??= arrival;
    if (arrival-this.waitingSince<2.5) return null;
    if (this.anchor===null || when+this.anchor<current+.008 || when+this.anchor>current+1.6)
      this.anchor=current+.22-when;
    return when+this.anchor;
  }

  add(a, b, c, d) {
    const rtt = d - a - (c - b);
    if (![a,b,c,d].every(Number.isFinite) || b > c || d < a || d-a > 1.5 || rtt < 0 || rtt > 1.2) return false;
    const elapsed=this.last===null?0:clamp(d-this.last,0,1);
    this.last = d;
    this.samples.push({rtt, lower:a-b, upper:d-c, time:d});
    while(this.samples.length>24 || this.samples[0].time<d-16)this.samples.shift();
    if (this.samples.length < 7) return false;
    // Each exchange bounds the true offset from below (outgoing leg)
    // and above (return leg). The least queued legs may be different probes.
    // Allow for clock drift so old bounds do not pin a slowly moving clock.
    this.rtt=Math.min(...this.samples.map(x=>x.rtt));
    let lower=-Infinity,upper=Infinity;
    for(const x of this.samples){
      const drift=Math.max(0,d-x.time-1)*.00015;
      lower=Math.max(lower,x.lower-drift);
      upper=Math.min(upper,x.upper+drift);
    }
    const target=(lower+upper)/2;
    if(this.shift===null)this.shift=target;
    else{
      // Slew more slowly than the sample-rate controller can follow. Multiple
      // delayed pongs arriving together must not produce a clock jump.
      const step=.002*elapsed;
      this.shift+=clamp((target-this.shift)*.35,-step,step);
    }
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
  constructor(horizon=1.6){this.horizon=horizon;}
  end = null;
  rawEnd = null;
  fraction = 0;
  plan(when, duration, target, current, rate) {
    if (![when,duration,target,current,rate].every(Number.isFinite) ||
        duration <= 0 || duration > 0.1 || rate <= 0 || target < current + 0.008 ||
        target > current + this.horizon || (this.rawEnd !== null && when < this.rawEnd - duration * 0.5)) return null;
    const error = target - this.end;
    const adjacent = this.end !== null && Math.abs(when - this.rawEnd) < Math.min(0.002, duration * 0.5)
      && Math.abs(error) < 0.018 && this.end >= current + 0.005;
    const start = adjacent ? this.end : Math.round(target * rate) / rate;
    if (!adjacent) this.fraction = 0;
    // Do not resample for tiny timestamp fluctuations. Ramp toward the
    // clock only outside the dead band to avoid needless pitch modulation.
    const adjust=Math.sign(error)*Math.max(0,Math.abs(error)-.00035);
    const ideal = duration * rate * (adjacent ? 1 + clamp(adjust / 0.5, -0.003, 0.003) : 1) + this.fraction;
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
