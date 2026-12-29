// Run against an isolated synthetic host. No capture or speaker access.
import {OpusDecoder} from 'opus-decoder';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {setTimeout as wait} from 'node:timers/promises';
import assert from 'node:assert/strict';
import {ClockFit, Timeline} from './timing.js';
const count=32;
const host=spawn(process.argv[2],[process.argv[3]||'48000']);
const now=()=>performance.now()/1000;
const timeout=setTimeout(()=>{host.kill();process.exit(1);},30000);
const peers=[];
try{
  const [line]=await once(host.stdout,'data');
  const code=line.toString().trim().split('\n')[0];
  assert.match(code,/^\d{6}$/);
  for(let i=0;i<count;i++){
    const decoder=new OpusDecoder({channels:2});
    await decoder.ready;
    const socket=new WebSocket('wss://pairtone-live.pairtone-live.workers.dev/listen',['pairtone.v1','room.'+code]);
    socket.binaryType='arraybuffer';
    const fit=new ClockFit(),plan=new Timeline();
    const peer={socket,decoder,times:new Map(),peak:0,drops:0};
    peers.push(peer);
    socket.onmessage=({data})=>{
      const current=now();
      if(typeof data==='string'){
        const msg=JSON.parse(data);
        if(msg.type==='pong') fit.add(msg.a,msg.b,msg.c,current);
        return;
      }
      if(fit.shift===null)return;
      const when=new DataView(data).getFloat64(0,true);
      const block=plan.plan(when,.02,when+fit.shift,current,i%2?48000:44100);
      if(!block){peer.drops++;return;}
      const packet=decoder.decodeFrame(new Uint8Array(data,8));
      assert.equal(packet.samplesDecoded,960);
      assert.equal(packet.errors.length,0);
      peer.peak=Math.max(peer.peak,...packet.channelData[0]);
      peer.times.set(when,block.start);
    };
    socket.onopen=()=>{
      const probe=()=>{
        if(socket.readyState!==1)return;
        socket.send(JSON.stringify({type:'ping',a:now()}));
        peer.timer=setTimeout(probe,fit.shift===null?100:1000);
      };
      probe();
    };
  }
  await wait(8500);
  const spreads=[];
  for(const stamp of peers[0].times.keys()){
    const times=peers.map(p=>p.times.get(stamp));
    if(times.every(Number.isFinite))spreads.push(1000*(Math.max(...times)-Math.min(...times)));
  }
  spreads.sort((a,b)=>a-b);
  console.log({listeners:peers.length,commonFrames:spreads.length,late:peers.reduce((n,p)=>n+p.drops,0),
    medianMs:spreads[Math.floor(spreads.length/2)],p95Ms:spreads[Math.floor(spreads.length*.95)],maxMs:spreads.at(-1)});
  assert.ok(spreads.length>150);
  assert.ok(peers.every(p=>p.peak>.035 && p.peak<.1));
}finally{
  clearTimeout(timeout);
  host.kill();
  for(const p of peers){clearTimeout(p.timer);p.socket.close();p.decoder.free();}
}
