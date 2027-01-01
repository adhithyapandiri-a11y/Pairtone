const assert = require('node:assert/strict');
const {ClockFit, OutputClock, Timeline} = require('./timing.js');

let worst=0;
for(let peer=0;peer<32;peer++){
  const fit=new ClockFit(),out=new OutputClock(),plan=new Timeline();
  const hz=peer%2===0?48000:44100;
  const local=t=>100+peer*20+t*(1+(peer-16)*0.000005);
  function probe(t,i){
    const up=.025+(i%5)*.0005+(i%7===0?.12:0);
    const down=.025+(i%4)*.0005;
    fit.add(local(t),t+up,t+up+.002,local(t+up+.002+down));
  }
  for(let i=0;i<10;i++)probe(i*.09,i);
  assert.notEqual(fit.shift,null);
  const latency=(peer+1)*.005;
  let previous=null;
  for(let k=0;k<9000;k++){
    const at=1+k*.02;
    if(k%50===0)probe(at,k/50);
    const arrival=local(at+.10+(k%90===0?.16:0));
    const context={currentTime:arrival-100,baseLatency:latency,getOutputTimestamp:()=>({
      contextTime:arrival-100-latency,performanceTime:arrival*1000
    })};
    const shift=out.sample(context,arrival);
    const frame=plan.plan(at+.8,.02,at+.8+fit.shift+shift,context.currentTime,hz);
    assert.ok(frame);
    if(previous!==null)assert.equal(previous,frame.start);
    previous=plan.end;
    worst=Math.max(worst,Math.abs(frame.start-(local(at+.8)-100-latency)));
  }
  assert.equal(plan.plan(182,.02,0,1,hz),null);
  assert.equal(plan.plan(NaN,.02,1,0,hz),null);
  assert.equal(plan.plan(185,.02,3,0,hz),null);
}
assert.ok(worst<.005);
console.log('PASS: 32 simulated receivers over 180 seconds, 44.1 and 48 kHz, drift, jitter and stale packet rejection. Worst scheduling error '+(worst*1000).toFixed(2)+' ms.');

const {Runway}=require('./timing.js');
const runway=new Runway();
assert.ok(runway.ready(0,0,.04,false));
assert.ok(!runway.ready(.02,.17,.04,false));
assert.ok(runway.ready(.04,.19,.04,true));
for(let i=0;i<150;i++)runway.ready(i*.02,.15+i*.02,.6,true);
assert.ok(runway.ready(3,3.15,.04,false));
console.log('PASS: adaptive restart after bursts, steady playback stays on the host timeline');

const delayed=new ClockFit();
for(const [i,rtt] of [.328,.444,.35,.358,.36,.37,.34].entries()){
  const mid=i+10+rtt/2;
  delayed.add(i,mid,mid,i+rtt);
}
assert.ok(Math.abs(delayed.shift+10)<1e-6);
assert.equal(delayed.add(0,0,0,5),false);
assert.equal(delayed.add(1,2,1,1.1),false);
assert.equal(delayed.add(NaN,1,1,1),false);
const missing=new ClockFit();
assert.equal(missing.target(100,0,0,0),null);
assert.equal(missing.target(102,2,0,2),null);
const first=missing.target(103,3,0,3);
assert.ok(Math.abs(first-3.22)<1e-6);
assert.ok(Math.abs(missing.target(103.02,3.08,0,3.08)-first-.02)<1e-6);
assert.equal(missing.shift,null);
for(let i=0;i<7;i++)missing.add(i,i+10.2,i+10.2,i+.4);
assert.ok(Math.abs(missing.target(20.8,10,0,10)-10.8)<1e-6);
console.log('PASS: 328–444 ms clock replies, invalid samples, missing replies and recovery');

const studioTimeline=new Timeline(3.2);
for(let i=0;i<400;i++){
  const when=2+i/50;
  const arrival=Math.max(.8,i/50+.12,i>=120?3.72:0);
  const frame=studioTimeline.plan(when,.02,when+(i%2)*.0003,arrival,48000);
  assert.ok(frame);
  assert.equal(frame.adjacent,i>0);
  assert.equal(frame.frames,960);
  assert.ok(Math.abs(frame.start-when)<1e-8);
}
assert.equal(studioTimeline.plan(15,.02,15,10,48000),null);
assert.equal(new Timeline().plan(2,.02,2,0,48000),null);
console.log('PASS: two-second Studio start, clock warm-up, network stall and sub-millisecond jitter with no rate changes.');

const burst=new ClockFit();
for(let i=0;i<7;i++){
  const a=i*.1, up=i===4?.025:.095;
  burst.add(a,a+up,a+up,a+up+.025);
}
assert.ok(Math.abs(burst.shift)<1e-8);
const startShift=burst.shift;
for(let i=0;i<12;i++)burst.add(.9,.91,.91,.94);
assert.ok(Math.abs(burst.shift-startShift)<.0005);
console.log('PASS: one-sided startup congestion and batched clock replies');

const asymmetry=new ClockFit();
for(let i=0;i<12;i++){
  const a=i*.1,up=.03+(i%3===0?.016:0),down=.03+(i%3!==0?.016:0);
  asymmetry.add(a,a+up,a+up,a+up+down);
}
assert.ok(Math.abs(asymmetry.shift)<.00003,'independent delay spikes must cancel across probes');
console.log('PASS: independent delays on outbound and inbound clock probes');
