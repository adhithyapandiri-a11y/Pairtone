const assert=require('node:assert/strict');
const {startPlayback}=require('./playback.js');
const actions={};
const mediaSession={setActionHandler(name,handler){actions[name]=handler;}};
Object.defineProperty(globalThis,'navigator',{value:{userAgent:'Desktop',mediaSession}});
globalThis.MediaMetadata=class{};
let element;
globalThis.Audio=class{
  constructor(){element=this;}
  play(){this.paused=false;return Promise.resolve();}
  pause(){this.paused=true;}
};
const outputs=new Set();
const source={connect(node){outputs.add(node);},disconnect(node){outputs.delete(node);}};
let stopped=false;
const sink={stream:{getTracks:()=>[{stop(){stopped=true;}}]}};
const ctx={destination:{},createMediaStreamDestination:()=>sink};
assert.equal(startPlayback(ctx,source),null);
assert.deepEqual([...outputs],[ctx.destination]);
outputs.clear();
navigator.userAgent='Android';
const stream=startPlayback(ctx,source,()=>{},()=>stream.play());
assert.deepEqual([...outputs],[sink]);
assert.equal(element.srcObject,sink.stream);
actions.pause();
assert.ok(stream.paused && stream.stopped);
actions.play();
assert.ok(!stream.paused && !stream.stopped);
stream.close();
assert.ok(stopped && !element.srcObject && !actions.play && !actions.pause && !outputs.size);
startPlayback(ctx,source,()=>{},()=>{}).play();
element.onerror();
assert.deepEqual([...outputs],[ctx.destination]);
console.log('PASS: single audio path, pause, resume, track cleanup and direct fallback');
