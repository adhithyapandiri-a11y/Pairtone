// Local test by default. Uses only synthetic frames, never system audio.
import assert from 'node:assert/strict';
import {setTimeout as wait} from 'node:timers/promises';
const base=process.argv[2] || 'ws://127.0.0.1:8877';
const until=async f=>{for(let i=0;i<400;i++){if(f())return; await wait(25);}throw Error('Timed out waiting for relay');};
function client(code,token) {
  const ws=code ? new WebSocket(base+'/listen',['pairtone.v1','room.'+code,...(token?['resume.'+token]:[])]) : new WebSocket(base+'/host');
  ws.binaryType='arraybuffer';
  ws.frames=0;
  ws.json=data=>ws.send(JSON.stringify(data));
  ws.onmessage=({data})=>{
    if(typeof data!=='string'){
      const view=new DataView(data);
      assert.equal(view.getInt32(8),ws.frames++);
      assert.ok(view.getFloat64(0,true)>0);
      return;
    }
    const msg=JSON.parse(data);
    if(msg.type==='ping') ws.json({...msg,type:'pong',b:1,c:2});
    else ws[msg.type]=msg;
  };
  ws.onclose=e=>ws.closed=e.code;
  return ws;
}
const host=client();
await until(()=>host.room);
const {code}=host.room;
assert.match(code,/^\d{6}$/);
const peers=Array.from({length:32},()=>client(code));
await until(()=>peers.every(p=>p.joined) && host.room.count===32);
assert.ok(peers.every(p=>!p.joined.live));
const overflow=client(code);
await until(()=>overflow.closed);
assert.equal(overflow.closed,4008);
peers.forEach((p,i)=>p.json({type:'ping',a:i}));
await until(()=>peers.every((p,i)=>p.pong?.a===i));
host.json({type:'state',live:true,gain:.65});
await until(()=>peers.every(p=>p.state?.gain===.65));
const packet=new ArrayBuffer(345);
const view=new DataView(packet);
for(let i=0;i<150;i++){
  view.setFloat64(0,performance.now()/1000+.75,true);
  view.setInt32(8,i);
  host.send(packet);
  await wait(20);
}
await until(()=>peers.every(p=>p.frames===150));
host.json({type:'state',live:false,gain:0});
await until(()=>peers.every(p=>p.state.live===false));
peers[0].close(4010);
await until(()=>host.room.count===31);
host.json({type:'lock',locked:true});
await until(()=>host.room.locked);
const locked=client(code);
await until(()=>locked.closed);
assert.equal(locked.closed,4003);
const resume=peers[1].joined.token;
assert.ok(resume);
peers[1].close(4002);
await until(()=>peers[1].closed);
const restored=client(code,resume);
await until(()=>restored.joined);
assert.equal(restored.joined.session,peers[1].joined.session);
assert.equal(host.room.count,31);
restored.close(4010);
await until(()=>host.room.count===30);
const expired=client(code,resume);
await until(()=>expired.closed);
assert.equal(expired.closed,4003);
console.log('PASS: temporary disconnect survives lock, Leave revokes return.');
host.close();
await until(()=>peers.every(p=>p.closed));
const ended=client(code);
await until(()=>ended.closed);
assert.equal(ended.closed,4004);
console.log('PASS: 32 clients, 4800 ordered frame deliveries, clock routing, pause, capacity, lock, leave and end.');
