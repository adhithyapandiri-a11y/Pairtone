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
