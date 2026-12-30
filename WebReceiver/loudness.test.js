const assert=require('node:assert/strict');
const {Loudness}=require('./loudness.js');
function packet(meter,value){
  const channels=[new Float32Array(960).fill(value),new Float32Array(960).fill(-value)];
  meter.apply(channels);
  for(let i=0;i<960;i++){
    assert.ok(Math.abs(channels[0][i])<=0.941);
    assert.equal(channels[0][i],-channels[1][i]);
  }
  return channels[0][959];
}
for(const [input,expected] of [[0,0],[0.001,0.001],[0.0125,0.1],[0.11,0.316],[0.4,0.4]]){
  const meter=new Loudness();
  for(let i=0;i<150;i++)packet(meter,input);
  assert.ok(Math.abs(packet(meter,input)-expected)<0.001);
  assert.equal(packet(meter,0),0);
  for(const value of [1.2,-1,0.88,0.1])packet(meter,value);
}
console.log('PASS: automatic level, noise floor, silence, full-level bypass, stereo and peak ceiling');
