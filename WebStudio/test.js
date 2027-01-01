import vm from 'node:vm';
import fs from 'node:fs';
import assert from 'node:assert/strict';
import {unpack} from '../WebReceiver/pcm.js';
const packets=[];
const env={sampleRate:48000,currentFrame:0,AudioWorkletProcessor:class{
  port={postMessage:b=>packets.push(structuredClone(b,{transfer:[b]}))};
},registerProcessor:(_,ctor)=>env.node=new ctor()};
vm.runInNewContext(fs.readFileSync('capture.js','utf8'),env);
const sample=i=>Math.fround(Math.sin(i*.2)*(i%2?.31:1e-9));
for(let j=0;j<375;j++){
  env.currentFrame=j*128;
  const l=Float32Array.from({length:128},(_,i)=>sample(env.currentFrame+i));
  env.node.process([[l,l.map(v=>-v)]]);
}
assert.equal(packets.length,50);
packets.forEach((b,j)=>{
  const p=unpack(b);
  assert.equal(p.when,j/50);
  for(let i=0;i<960;i++){
    const v=sample(j*960+i);
    assert.equal(p.channelData[0][i],v);
    assert.equal(p.channelData[1][i],-v);
  }
});
console.log('PASS: all 96,000 channel samples and timestamps across worklet packet boundaries.');

import {RoomDelay} from './delay.js';
const room=new RoomDelay();
for(let id=1;id<=32;id++)room.report({id,rtt:.04,output:id===32?.18:.02},0);
const initial=room.tick(0);
assert.ok(Math.abs(initial-.525)<1e-6);
room.remember(initial);
for(let id=1;id<=32;id++)room.report({id,stamp:initial,lead:id===32?-.11:.15},1);
const afterSpike=room.tick(1);
assert.ok(Math.abs(afterSpike-initial)<=.000101);
room.remember(1+afterSpike);
room.report({id:32,stamp:1+afterSpike,lead:-.03},1.05);
const confirmed=room.tick(1.05);
assert.ok(confirmed>afterSpike && confirmed-afterSpike<=.000101);
const saved=room.peers.get(32);
room.report({id:32,stamp:initial,lead:-.11},1.1);
assert.equal(room.peers.get(32),saved);
room.tick(1.1);
for(let i=56;i<500;i++){
  const t=i/50;
  if(i%50===0)room.report({id:1,stamp:room.delay+t-.02,lead:.25},t);
  const prev=room.delay;
  room.tick(t);
  room.remember(room.delay+t);
  assert.ok(Math.abs(room.delay-prev)<=.00004001);
}
assert.ok(!room.peers.has(32)&&room.target<.5);
console.log('PASS: 32 listeners, slow output, delayed feedback, bounded drift and stale peer removal.');
const slow=new RoomDelay();
for(let j=0;j<12;j++){
  slow.remember(j);
  slow.report({id:1,stamp:j,lead:-1},j);
  assert.ok(slow.tick(j)<=1.6);
}

const outputFloor=new RoomDelay();
outputFloor.report({id:4,rtt:.03,output:.02},0);
assert.equal(outputFloor.tick(0,.21),.43);
assert.equal(outputFloor.target,.21);
outputFloor.remember(2,.27);
outputFloor.report({id:4,stamp:2,lead:.16},1);
const firstReport=outputFloor.peers.get(4);
outputFloor.report({id:4,stamp:2,lead:-.75},2);
assert.equal(outputFloor.peers.get(4),firstReport);
assert.ok(Math.abs(firstReport.need-.23)<1e-6);
console.log('PASS: device latency floor, original queued delay and duplicate feedback.');

// Skip six render quanta while assembling a packet, then resume both channels.
packets.length=0;
const write=(frame,n,value)=>{
  env.currentFrame=frame;
  const left=new Float32Array(n).fill(value);
  env.node.process([[left,left.map(x=>-x)]]);
};
write(48000,128,.25);
write(48896,1024,.75);
assert.equal(packets.length,2);
for(const [i,b] of packets.entries()){
  const p=unpack(b);
  assert.equal(p.when,1+i/50);
  for(let j=0;j<960;j++){
    const n=i*960+j;
    const v=n<128?.25:n<896?0:.75;
    assert.equal(p.channelData[0][j],v);
    assert.equal(p.channelData[1][j],v===0?0:-v);
  }
}
write(49920,128,.5);
write(96000,960,.125);
assert.equal(packets.length,3);
assert.equal(unpack(packets[2]).when,2);
assert.ok(unpack(packets[2]).channelData[0].every(x=>x===.125));
console.log('PASS: capture startup gaps, stereo sample positions and long suspensions.');

import {UploadQueue} from './delay.js';
const queue=new UploadQueue(),sock={bufferedAmount:0},times=[];
for(let i=0;i<400;i++){
  const t=i/50;
  const now=t>=1&&t<2.3?2.3:t;
  sock.bufferedAmount=t>=5&&t<5.6?200000:0;
  const dropped=queue.push({when:t+2,data:{byteLength:7696},index:i},now,sock,p=>{
    assert.equal(p.index,times.length);
    assert.ok(p.when>now+.02);
    times.push(now);
  });
  assert.ok(!dropped);
}
assert.equal(times.length,400);
for(const t of times)assert.ok(times.filter(x=>x>=t&&x<t+1).length<100);
assert.ok(queue.push({when:7,data:{byteLength:7696}},8,sock,()=>assert.fail()));
console.log('PASS: 1.3 s capture stall and 600 ms socket backlog, all 400 frames sent in order below relay cap, expired frames discarded.');

const far=new RoomDelay();
far.report({id:1,rtt:.4,output:.02},0);
assert.ok(Math.abs(far.tick(0)-1.38)<1e-6);
far.remember(1.38);
for(let i=1;i<=500;i++){
  const old=far.delay;
  far.tick(i*.02);
  assert.ok(Math.abs(far.delay-old)<=.0000401);
}
console.log('PASS: high-latency rooms start with extra space and adapt without a sudden jump.');
