const assert=require('node:assert/strict');
const {Loudness}=require('./loudness.js');
const meter=new Loudness();
for(const amplitude of [0,0.001,0.06,0.5,0.99,0.06]){
  for(const hz of [60,1000,16000]){
    const wave=Float32Array.from({length:960},(_,i)=>amplitude*Math.sin(2*Math.PI*hz*i/48000));
    const left=wave.slice(),right=wave.map(x=>-x/2);
    meter.apply([left,right]);
    assert.deepEqual(left,wave);
    assert.deepEqual(right,wave.map(x=>-x/2));
  }
}
const left=new Float32Array(960).fill(.6);
left[0]=-1.4;left[560]=1.3;
const right=left.map(x=>-x/2);
meter.apply([left,right]);
assert.ok(left.every((v,i)=>Math.abs(v)<=1 && right[i]===-v/2));
console.log('PASS: transparent bass, midrange, high frequencies and stereo peak protection');
const {BassCorrection}=require('./bass.js');
for(const [hz,loss] of [[60,-2.82],[100,-.49],[1000,-.01],[16000,-.04]]){
  const bass=new BassCorrection();
  let energy=0;
  for(let k=0;k<50;k++){
    const l=Float32Array.from({length:960},(_,i)=>.25*10**(loss/20)*Math.sin(2*Math.PI*hz*(i+k*960)/48000));
    const r=new Float32Array(960);
    bass.apply([l,r]);
    assert.ok(r.every(x=>x===0));
    if(k>=25)for(const x of l)energy+=x*x;
  }
  assert.ok(Math.abs(10*Math.log10(energy/(25*960)*32))<.6);
}
console.log('PASS: bounded correction of measured Mac bass loss, no channel bleed');
