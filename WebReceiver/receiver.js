import {invitation,readVolume,rememberVolume} from './invite.js';
import {startPlayback} from './playback.js';
import {Loudness} from './loudness.js';
import {OpusDecoder} from 'opus-decoder';
import {ClockFit,OutputClock,Timeline,Runway,clamp} from './timing.js';

const $=id=>document.getElementById(id);
const server='wss://pairtone-live.pairtone-live.workers.dev/listen';
const now=()=>performance.now()/1000;
const code=$('code');
let session=null;
$('volume').value=readVolume();
if('serviceWorker' in navigator)navigator.serviceWorker.register('/sw.js').catch(()=>{});
let installPrompt;
window.addEventListener('beforeinstallprompt',event=>{
  event.preventDefault();
  installPrompt=event;
  $('install').hidden=false;
});
$('install').onclick=async()=>{
  $('install').hidden=true;
  const prompt=installPrompt;
  installPrompt=null;
  await prompt?.prompt();
};
window.addEventListener('appinstalled',()=>{$('install').hidden=true;});
function receiveInvite(){
  const digits=invitation(location.hash);
  if(!digits)return;
  history.replaceState(null,'',location.pathname+location.search);
  if(session)return;
  code.value=digits;
  $('intro').textContent='Your room code is ready. Tap Join room to listen.';
  fail('');
  paintDigits();
}
window.addEventListener('hashchange',receiveInvite);
receiveInvite();
code.addEventListener('paste',event=>{
  const digits=invitation(event.clipboardData?.getData('text')||'');
  if(!digits)return;
  event.preventDefault();
  code.value=digits;
  code.oninput();
});

$('help').onclick=()=>$('guide').showModal();
$('close').onclick=()=>$('guide').close();
$('guide').onclick=e=>{if(e.target===$('guide') && !e.target.matches(':hover')) e.target.close();};
function paintDigits() {
  const cursor=Math.min(5,code.selectionStart ?? code.value.length);
  Array.from($('cells').children).forEach((el,i)=>{
    el.textContent=code.value[i] || '';
    el.classList.toggle('cursor',i===cursor);
  });
}
code.oninput=()=>{
  $('intro').textContent='Enter the six-digit code from your host.';
  const clean=code.value.replace(/\D/g,'').slice(0,6);
  if(code.value!==clean) code.value=clean;
  $('error').hidden=true;
  paintDigits();
};
code.onclick=()=>{
  if(code.value.length===6) code.select();
  else code.setSelectionRange(code.value.length,code.value.length);
  paintDigits();
};
code.onkeyup=code.onfocus=paintDigits;
paintDigits();

function status(text,good=false){
  if($('status').textContent!==text) $('status').textContent=text;
  $('status').classList.toggle('good',good);
}
function fail(text){
  $('error').textContent=text;
  $('error').hidden=!text;
}
function busy(on){
  $('submit').disabled=on;
  $('submit').firstElementChild.textContent=on?'Connecting…':'Join room';
  code.readOnly=on;
}
function stop(message=''){
  const old=session;
  session=null;
  if(old){
    clearInterval(old.watch);
    clearTimeout(old.deadline);
    clearTimeout(old.probe);
    clearTimeout(old.retry);
    old.ws?.close(4010,'Leave');
    if(old.audioType) try { navigator.audioSession.type=old.audioType; } catch {}
    old.player?.close();
    old.ctx.close().catch(()=>{});
    old.decoder.ready.then(()=>old.decoder.free()).catch(()=>{});
    old.wake?.release().catch(()=>{});
  }
  $('resume').hidden=true;
  $('intro').textContent='Enter the six-digit code from your host.';
  $('player').hidden=true;
  $('join').hidden=false;
  $('note').textContent='Listen in your browser. No app required.';
  busy(false);
  fail(message);
}
$('leave').onclick=()=>{stop();code.value='';paintDigits();code.focus();};
window.addEventListener('pagehide',event=>{
  if(!event.persisted) stop();
});
function gain(){
  const s=session;
  if(!s) return;
  const v=Number($('volume').value);
  const muted=s.muted || !v;
  $('mute').setAttribute('aria-label',muted?'Unmute':'Mute');
  $('mute').setAttribute('aria-pressed',String(muted));
  $('sound').setAttribute('d',muted?'M16 10l5 5m0-5-5 5':'M16 9q3 3 0 6m3-9q5 6 0 12');
  $('percent').textContent=(muted?0:v)+'%';
  s.gain.gain.setTargetAtTime(muted?0:s.master*v/100,s.ctx.currentTime,0.008);
}
$('mute').onclick=()=>{
  if(!session) return;
  if(Number($('volume').value)===0){$('volume').value='65';rememberVolume('65');session.muted=false;}
  else session.muted=!session.muted;
  gain();
};
$('volume').oninput=()=>{rememberVolume($('volume').value);if(session)session.muted=false;gain();};

function flush(s,clock=false) {
  for(const source of s.sources){source.stop();source.disconnect();}
  s.sources.clear();
  s.loudness=new Loudness();
  s.out=new OutputClock();
  s.runway=new Runway();
  s.edge.gain.cancelScheduledValues(0);
  s.edge.gain.setValueAtTime(0,s.ctx.currentTime);
  s.timeline=new Timeline();
  s.first=null;
  s.late=0;
  if(clock) s.fit=new ClockFit();
}
async function stayAwake(s){
  if(!navigator.wakeLock || document.hidden || s.wake || session!==s) return;
  try {
    const wake=await navigator.wakeLock.request('screen');
    if(s!==session){await wake.release();return;}
    s.wake=wake;
    wake.onrelease=()=>{if(s.wake===wake)s.wake=null;};
  } catch {}
}
function resume(s){
  if(!s || s!==session)return;
  if(s.player?.stopped)s.player.play();
  if(s.ctx.state==='running')return;
  s.ctx.resume().catch(()=>{if(session===s)$('resume').hidden=false;});
}
$('resume').onclick=()=>resume(session);
function foreground(){
  const s=session;
  if(!s || document.hidden) return;
  stayAwake(s);
  if(!s.player?.paused)resume(s);
  if(s.ws?.readyState===WebSocket.CLOSED){
    if(!s.id)return;
    clearTimeout(s.retry);
    connect(s);
  }else if(s.joined){
    if(now()-s.health>25 && s.ws.readyState===WebSocket.OPEN){
      s.ws.close(4002,'Stalled');
      return;
    }
    if(now()-s.last>3 && s.live)flush(s,true);
    s.health=now();
    probe(s);
  }
}
document.addEventListener('visibilitychange',foreground);
window.addEventListener('pageshow',foreground);
window.addEventListener('online',()=>{
  if(document.hidden && session?.id && session.ws?.readyState===WebSocket.CLOSED){
    clearTimeout(session.retry);
    connect(session);
  }else foreground();
});
document.addEventListener('resume',foreground);

function play(s,bytes,t){
  const {ctx,fit}=s;
  if(!s.live || fit.shift===null || ctx.state!=='running' || bytes.byteLength<9 || bytes.byteLength>1284) return;
  const when=new DataView(bytes).getFloat64(0,true);
  const offset=s.out.sample(ctx,t);
  const target=when+fit.shift+offset;
  const continuous=s.timeline.end>ctx.currentTime+.008 && Math.abs(when-s.timeline.rawEnd)<.002;
  if(!s.runway.ready(when,t,target-ctx.currentTime,continuous)){s.late=t;return;}
  const frame=s.timeline.plan(when,.02,target,ctx.currentTime,ctx.sampleRate);
  if(!frame){s.late=t;return;}
  const pcm=s.decoder.decodeFrame(new Uint8Array(bytes,8));
  if(pcm.errors.length || pcm.samplesDecoded!==960){
    s.timeline=new Timeline();s.late=t;return;
  }
  s.loudness.apply(pcm.channelData);
  const buffer=ctx.createBuffer(2,960,48000);
  for(let ch=0;ch<2;ch++) buffer.copyToChannel(pcm.channelData[ch],ch);
  const source=ctx.createBufferSource();
  source.buffer=buffer;
  source.playbackRate.value=.020*ctx.sampleRate/frame.frames;
  source.connect(s.edge);
  source.onended=()=>{s.sources.delete(source);source.disconnect();};
  s.sources.add(source);
  if(!frame.adjacent){
    for(const old of s.sources) if(old!==source && old.end>frame.start) old.stop(frame.start);
    s.first=frame.start;
    s.edge.gain.cancelScheduledValues(frame.start);
    s.edge.gain.setValueAtTime(0,frame.start);
    s.edge.gain.linearRampToValueAtTime(1,frame.start+.006);
  }else{
    // Remove the pending tail only when its successor is already scheduled.
    s.edge.gain.cancelScheduledValues(frame.start-.005);
  }
  s.edge.gain.setValueAtTime(1,s.timeline.end-.004);
  s.edge.gain.linearRampToValueAtTime(0,s.timeline.end);
  source.end=s.timeline.end;
  source.start(frame.start);
  source.stop(source.end);
  s.last=t;
}

function report(s){
  if(session!==s || !s.joined) return;
  const t=now();
  const suspended=s.ctx.state!=='running' || s.player?.stopped===true;
  $('resume').hidden=!suspended;
  if(suspended) status('Tap to resume listening');
  else if(!s.live) status('Waiting for the host');
  else if(s.fit.shift===null) status('Matching the host clock…');
  else if(s.first===null || s.ctx.currentTime<s.first) status('Buffering audio…');
  else if(t-s.last>.6 || (s.late && t-s.late<2)) status('Catching up…');
  else if(s.master===0) status('Muted by the host',true);
  else status('Synced to host clock',true);
}
function probe(s){
  clearTimeout(s.probe);
  if(session!==s || s.ws?.readyState!==WebSocket.OPEN) return;
  s.sent=now();
  s.ws.send(JSON.stringify({type:'ping',a:s.sent}));
  s.probe=setTimeout(()=>probe(s),s.fit.shift===null?100:1000);
}
function connect(s){
  if(session!==s)return;
  const protocols=['pairtone.v1','room.'+s.code];
  if(s.token) protocols.push('resume.'+s.token);
  const ws=new WebSocket(server,protocols);
  ws.binaryType='arraybuffer';
  s.ws=ws;
  clearTimeout(s.deadline);
  s.deadline=setTimeout(()=>{
    if(session===s && s.ws===ws && !s.joined)ws.close(4002,'Timeout');
  },12000);
  s.health=now();
  ws.onmessage=e=>{
    if(session!==s || ws!==s.ws) return;
    const t=now();
    s.health=t;
    try{
      if(typeof e.data!=='string'){
        // Hidden tabs can throttle timers. Use arriving audio to drive clock
        // sampling too, especially during a background reconnect.
        if(t-s.sent>(s.fit.shift===null ? 0.12 : 1.5))probe(s);
        s.audioAt=t;
        play(s,e.data,t);
        return;
      }
      const msg=JSON.parse(e.data);
      if(msg.type==='pulse'){probe(s);return;}
      if(msg.type==='pong'){
        s.fit.add(msg.a,msg.b,msg.c,t);
        s.health=t;
        return;
      }
      if(msg.type==='joined'){
        if(s.id && s.id!==msg.session){stop('That room has ended. Ask for a new code.');return;}
        clearTimeout(s.deadline);
        s.id=msg.session;
        s.token=msg.token;
        s.joined=true;
        s.attempts=0;
        $('room').textContent='Room '+s.code.slice(0,3)+' '+s.code.slice(3);
        $('join').hidden=true;
        $('player').hidden=false;
        $('note').textContent='Stay connected until you leave the room.';
        stayAwake(s);
        probe(s);
      }
      if(msg.type==='joined' || msg.type==='state'){
        s.master=clamp(msg.gain,0,1);
        if(!msg.live) flush(s);
        if(!s.live && msg.live)s.audioAt=t;
        s.live=msg.live;
        gain();
        report(s);
      }
    }catch {stop('Couldn’t play this stream. Try joining again.');}
  };
  ws.onclose=e=>{
    if(session!==s || ws!==s.ws)return;
    clearTimeout(s.deadline);
    const messages={4009:'This session moved to another connection.',4000:'The host ended this room.',4003:'The room is locked. Ask the host to unlock it.',
      4004:'Room not found. Check the code with your host.',4008:'All 32 listening spots are taken.'};
    if(messages[e.code]){stop(messages[e.code]);return;}
    if(!s.id){stop('Can’t reach the room. Check your connection and try again.');return;}
    s.joined=false;
    s.live=false;
    flush(s,true);
    $('resume').hidden=true;
    status(navigator.onLine?'Reconnecting…':'Offline · waiting for internet');
    s.retry=setTimeout(()=>connect(s),500*2**Math.min(5,s.attempts++));
  };
}
$('join').onsubmit=async e=>{
  e.preventDefault();
  if(session) return;
  if(!/^\d{6}$/.test(code.value)){fail('Enter all six digits to join.');code.focus();return;}
  busy(true);fail('');
  let ctx;
  try{
    ctx=new AudioContext({latencyHint:'interactive'});
    const ready=ctx.resume();
    const decoder=new OpusDecoder({channels:2});
    const s=session={ctx,decoder,code:code.value,gain:ctx.createGain(),master:0,muted:false,attempts:0,
      sources:new Set(),joined:false,last:0};
    try{
      if(navigator.audioSession){
        s.audioType=navigator.audioSession.type;
        navigator.audioSession.type='playback';
      }
    }catch{}
    s.edge=ctx.createGain();
    s.edge.connect(s.gain);
    s.gain.gain.value=0;
    s.player=startPlayback(ctx,s.gain,()=>report(s),()=>resume(s));
    s.analyser=ctx.createAnalyser();
    s.analyser.fftSize=256;
    s.gain.connect(s.analyser);
    flush(s,true);
    ctx.onstatechange=()=>{
      if(session!==s)return;
      if(ctx.state!=='running'){flush(s,true);probe(s);}
      report(s);
    };
    ctx.onsinkchange=()=>{if(session===s){flush(s,true);probe(s);}};
    await Promise.all([decoder.ready,Promise.race([ready,new Promise(r=>setTimeout(r,1500))])]);
    if(session!==s)return;
    connect(s);
    s.watch=setInterval(()=>{
      report(s);
      if(s.joined && s.ws.readyState===WebSocket.OPEN &&
         (now()-s.health>20 || (s.live && now()-s.audioAt>8)))s.ws.close(4002,'Stalled');
    },250);
  }catch{
    if(!session && ctx)ctx.close().catch(()=>{});
    stop('Audio is unavailable. Try a current version of Safari or Chrome.');
  }
};

// Draw a quiet, mirrored field of bars. Once listening, the analyser drives it.
const canvas=$('wave'),pen=canvas.getContext('2d'),spectrum=new Uint8Array(128);
const reduce=matchMedia('(prefers-reduced-motion: reduce)');
let lastPaint=0;
function draw(t){
  requestAnimationFrame(draw);
  if(t-lastPaint<(reduce.matches?500:33))return;
  lastPaint=t;
  const w=canvas.clientWidth,h=canvas.clientHeight,dpr=Math.min(2,devicePixelRatio);
  if(canvas.width!==Math.round(w*dpr)||canvas.height!==Math.round(h*dpr)){
    canvas.width=Math.round(w*dpr);canvas.height=Math.round(h*dpr);
  }
  pen.setTransform(dpr,0,0,dpr,0,0);
  pen.clearRect(0,0,w,h);
  if(session?.joined)session.analyser.getByteFrequencyData(spectrum);
  const phase=reduce.matches?0:t*.0013;
  const n=61;
  for(let i=0;i<n;i++){
    const x=(i-30)/30;
    const env=Math.pow(1-Math.abs(x),.78);
    const ripple=Math.abs(Math.cos(x*8-.5+Math.sin(phase)*.45))**2;
    const level=session?.joined ? spectrum[Math.floor(Math.abs(x)*70)]/255 : .78;
    const height=3+h*.89*env*(.08+.9*ripple)*(.65+.35*Math.cos(i*1.99+phase)**2)*(.18+level);
    pen.lineWidth=Math.min(3.7,w/n*.6);
    pen.lineCap='round';
    pen.strokeStyle='rgba(122,255,218,'+(.18+.82*env)+')';
    pen.beginPath(); pen.moveTo((i+.5)*w/n,(h-height)/2);pen.lineTo((i+.5)*w/n,(h+height)/2);pen.stroke();
  }
}
requestAnimationFrame(draw);
