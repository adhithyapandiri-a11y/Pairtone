const assert=require('node:assert/strict');
const {startPlayback,mediaRoute}=require('./playback.js');
const actions={};
const mediaSession={setActionHandler(name,handler){actions[name]=handler;}};
Object.defineProperty(globalThis,'navigator',{value:{mediaSession,audioSession:{type:'auto'}}});
globalThis.MediaMetadata=class{};
globalThis.document=new EventTarget();
const ctx={destination:{},createMediaStreamDestination(){assert.fail('Unexpected stream bridge');}};
for(const ua of ['Android','iPhone','Desktop']){
  navigator.userAgent=ua;
  const restore=mediaRoute();
  assert.equal(navigator.audioSession.type,'playback');
  const outputs=[];
  const source={connect(node){outputs.push(node);},disconnect(node){assert.equal(outputs.pop(),node);}};
  const player=startPlayback(ctx,source,()=>{},()=>player.play());
  for(let i=0;i<10;i++){
    document.hidden=!document.hidden;
    document.dispatchEvent(new Event('visibilitychange'));
    assert.deepEqual(outputs,[ctx.destination]);
  }
  actions.pause();actions.pause();
  assert.ok(player.paused && !outputs.length);
  actions.play();actions.play();
  assert.deepEqual(outputs,[ctx.destination]);
  player.close();player.close();restore();
  assert.equal(navigator.audioSession.type,'auto');
  assert.ok(!actions.play && !actions.pause && !outputs.length);
}
console.log('PASS: direct stereo route retained across visibility changes, media controls and cleanup');
