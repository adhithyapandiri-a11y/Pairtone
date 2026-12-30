const assert=require('node:assert/strict');
const {Boost}=require('./boost.js');
const boost=new Boost();
function run(value,on){
  const channels=[new Float32Array(960).fill(value),new Float32Array(960).fill(-value/2)];
  boost.apply(channels,on);
  for(let i=0;i<960;i++){
    assert.ok(Math.abs(channels[0][i])<=0.941);
    assert.equal(channels[0][i],-2*channels[1][i]);
  }
  return channels[0][959];
}
assert.equal(run(0.125,false),0.125);
for(let i=0;i<110;i++)run(0.125,true);
assert.equal(run(0.125,true),0.5);
assert.equal(run(0,true),0);
for(const value of [1.2,-1,0.88,0.1])run(value,true);
for(let i=0;i<110;i++)run(0.125,false);
assert.equal(run(0.125,false),0.125);
console.log('PASS: unity bypass, quiet signal +12 dB, silence, stereo and peak control');
