import {StereoResampler} from './resample.js';
import {unpack} from './pcm.js';
import {scanner} from './scanner.js';
import {invitation,readVolume,rememberVolume} from './invite.js';
import {roomRoutes,nextRoute,decodeOpus} from './rooms.js';
import {OpusDecoder} from 'opus-decoder';
import {BassCorrection} from './bass.js';
import {Loudness} from './loudness.js';
import {mediaRoute,startPlayback} from './playback.js';
import {ClockFit,OutputClock,Timeline,Runway,clamp} from './timing.js';

const $=id=>document.getElementById(id);
const studio=typeof STUDIO_RELAY!=='undefined';
const idleNote=$('note').textContent;
let invitePath=location.pathname;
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
const stopScanner=scanner(fillInvite);
function fillInvite(digits,text=''){
  if(session)return;
  invitePath=text.trim().startsWith('https://')?new URL(text.trim()).pathname:location.pathname;
  code.value=digits;
  $('intro').textContent='Your room code is ready. Tap Join room to listen.';
  fail('');
  paintDigits();
}
function receiveInvite(){
  const digits=invitation(location.hash);
  if(!digits)return;
  history.replaceState(null,'',location.pathname+location.search);
  stopScanner();
  fillInvite(digits);
}
window.addEventListener('hashchange',receiveInvite);
receiveInvite();
code.addEventListener('paste',event=>{
  const text=event.clipboardData?.getData('text')||'';
  const digits=invitation(text);
  if(!digits)return;
  event.preventDefault();
  fillInvite(digits,text);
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
  invitePath=location.pathname;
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
  $('scan').disabled=on;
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
    old.decoder?.ready.then(()=>old.decoder.free()).catch(()=>{});
    old.player?.close();
    old.ctx.close().catch(()=>{});
    old.restoreRoute();
    old.wake?.release().catch(()=>{});
  }
  $('resume').hidden=true;
  $('intro').textContent='Enter the six-digit code from your host.';
  $('player').hidden=true;
  $('join').hidden=false;
  $('note').textContent=idleNote;
  busy(false);
  fail(message);
}
$('leave').onclick=()=>{stop();invitePath=location.pathname;code.value='';paintDigits();code.focus();};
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
  s.resampler=null;
  s.margins=[];
  s.recovery=null;
  s.clockReadySince=null;
  s.signalAt=null;
  s.out=new OutputClock();
  s.runway=new Runway();
  s.edge.gain.cancelScheduledValues(0);
  s.edge.gain.setValueAtTime(0,s.ctx.currentTime);
  s.timeline=new Timeline(3.2);
  s.limiter=null;
  s.bass=null;
  s.pending=[];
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
  if(s.player?.paused)s.player.play();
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
  if(!s.live || ctx.state!=='running')return;
  // Decode compressed packets in arrival order, even when their playback
  // deadline has passed. Opus uses history from previous packets.
  const compressed=!studio && s.routes[0].format==='opus';
  const pcm=compressed?decodeOpus(bytes,s.decoder):unpack(bytes);
  if(!pcm){s.late=t;return;}
  if(compressed){
    // The legacy Mac encoder attenuates a 60 Hz signal by about 2.8 dB.
    // Only compensate that encoder. Leave raw PCM and Studio untouched.
    s.bass??=new BassCorrection();
    s.bass.apply(pcm.channelData);
    s.limiter??=new Loudness();
    s.limiter.apply(pcm.channelData);
  }
  const {when,rate}=pcm;
  if(s.resampler?.sourceRate!==rate){
    if(s.resampler)flush(s);
    s.resampler=new StereoResampler(ctx.sampleRate,rate);
    $('note').textContent=compressed?'Opus stereo · 48 kHz':'Lossless stereo · '+rate/1000+' kHz · 32-bit';
  }
  const offset=s.out.sample(ctx,now());
  let target=fit.target(when,t,offset-s.resampler.filterDelay,ctx.currentTime);
  if(target===null)return;
  if(s.system && fit.shift!==null){
    // Include late packets too. Reporting only scheduled frames hides stalls.
    s.margins.push({stamp:when,lead:target-ctx.currentTime});
    if(s.margins.length>100)s.margins.shift();
  }
  s.clockReadySince??=t;
  const lead=target-ctx.currentTime;
  // Keep reporting unmodified room timing while using a private queue.
  // If nothing can be scheduled for 1.5 s, play locally until the path
  // can sustain room timing again. Never drop a healthy clock connection.
  if(!s.recovery && t-Math.max(s.last,s.clockReadySince)>1.5 &&
     (lead<.18 || lead>3.2)){
    s.recovery={base:when,start:ctx.currentTime+.18,stable:0};
  }
  if(s.recovery){
    const q=s.recovery;
    q.stable=lead>.035 && lead<3.1 ? q.stable+1 : Math.max(0,q.stable-5);
    if(q.stable>=75 && lead>.055){
      // Schedule this frame on the room clock. Let the queued tail finish
      // rather than erasing it and adding a fresh startup gap.
      s.recovery=null;
    }else{
      target=q.start+(when-q.base);
      if(target<ctx.currentTime+.012 || target>ctx.currentTime+1){
        q.base=when;
        q.start=target=ctx.currentTime+.18;
      }
    }
  }
  s.signalAt??=t;
  if(pcm.channelData.some(channel=>channel.some(x=>Math.abs(x)>.000001)))s.signalAt=t;
  const continuous=s.timeline.end>ctx.currentTime+.008 && Math.abs(when-s.timeline.rawEnd)<.002;
  if(!s.recovery && !s.runway.ready(when,t,target-ctx.currentTime,continuous)){s.late=t;return;}
  const frame=s.timeline.plan(when,.02,target,ctx.currentTime,ctx.sampleRate);
  if(!frame){s.late=t;return;}
  const audio=s.resampler.convert(pcm.channelData,frame.frames,frame.adjacent);
  const buffer=ctx.createBuffer(2,frame.frames,ctx.sampleRate);
  for(let ch=0;ch<2;ch++) buffer.copyToChannel(audio[ch],ch);
  const source=ctx.createBufferSource();
  source.buffer=buffer;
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
  const suspended=s.ctx.state!=='running' || s.player?.paused===true;
  $('resume').hidden=!suspended;
  if(suspended) status('Tap to resume listening');
  else if(!s.live) status('Waiting for the host');
  else if(t-s.audioAt>2)status('Connected · waiting for host audio');
  else if(s.signalAt!=null && t-s.signalAt>3 && s.master!==0)status('Host audio is silent');
  else if(s.fit.shift===null && s.fit.anchor===null) status('Matching the host clock…');
  else if(s.first===null || s.ctx.currentTime<s.first) status('Buffering audio…');
  else if(s.timeline.end<s.ctx.currentTime || (s.late && t-s.late<1 && s.timeline.end-s.ctx.currentTime<.04)) status('Catching up…');
  else if(s.master===0) status('Muted by the host',true);
  else if(s.recovery)status('Playing with extra delay · restoring sync');
  else if(s.fit.shift===null) status('Playing · still matching timing');
  else if(s.system)status('On room clock · host timing may differ',true);
  else status('Synced to host clock',true);
  if(studio && s.live && s.resampler && s.timeline.end!==null){
    const ms=Math.max(0,Math.round((s.timeline.end-s.ctx.currentTime)*1000/10)*10);
    $('note').textContent='PCM stereo · '+s.resampler.sourceRate/1000+' kHz · '+ms+' ms queued';
  }else if(!s.live)$('note').textContent='Connected · no live stream';

}
function probe(s){
  clearTimeout(s.probe);
  if(session!==s || s.ws?.readyState!==WebSocket.OPEN) return;
  s.sent=now();
  const probeData={type:'ping',a:s.sent};
  if(studio){
    probeData.rtt=s.fit.rtt;
    probeData.output=(s.ctx.baseLatency||0)+(s.ctx.outputLatency||0);
    if(s.system && s.margins.length>=5){
      const batch=s.margins.splice(0).sort((a,b)=>a.lead-b.lead);
      Object.assign(probeData,batch[Math.floor(batch.length*.05)]);
    }
  }
  s.ws.send(JSON.stringify(probeData));
  s.probe=setTimeout(()=>probe(s),s.fit.interval*1000);
}
// Keep the first packets while calibrating. A 2 s scheduled start gives
// the room time to match clocks before the first sample reaches the host.
function drainWarmup(s,t){
  const pending=s.pending;
  s.pending=[];
  for(const bytes of pending){
    // PCM has no decoder history. Skip expired samples on a long startup.
    if(s.routes[0].format==='pcm' && new DataView(bytes).getFloat64(0,true)+s.fit.shift<t+.008)continue;
    play(s,bytes,now());
  }
}
async function connect(s){
  if(session!==s)return;
  const route=s.routes[0];
  if(typeof STUDIO_RELAY==='undefined' && route.format==='opus' && !s.decoder){
    try{
      s.decoder=new OpusDecoder({channels:2});
      await s.decoder.ready;
    }catch{
      if(session===s)stop('This browser could not open the Opus decoder. Try a current browser.');
      return;
    }
    if(session!==s)return;
  }
  const protocols=['pairtone.v1','room.'+s.code];
  if(s.token) protocols.push('resume.'+s.token);
  let ws;
  try{ws=new WebSocket(route.url,protocols);}
  catch{stop('Could not open the room connection.');return;}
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
        if(t-s.sent>s.fit.interval*1.25)probe(s);
        if(t-s.audioAt>2 && !(s.timeline.end>s.ctx.currentTime+.01))flush(s);
        s.audioAt=t;
        if(s.live && s.ctx.state==='running' && s.fit.shift===null && s.fit.anchor===null){
          s.fit.waitingSince??=t;
          if(t-s.fit.waitingSince<2.5){
            if(e.data.byteLength>=9 && e.data.byteLength<=30736){
              if(s.pending.length>=125)s.pending.shift();
              s.pending.push(e.data);
            }
            return;
          }
          s.pending=[];
        }
        play(s,e.data,t);
        return;
      }
      const msg=JSON.parse(e.data);
      if(msg.type==='pulse'){probe(s);return;}
      if(msg.type==='pong'){
        const local=s.fit.shift===null && s.fit.anchor!==null;
        const matched=s.fit.add(msg.a,msg.b,msg.c,t);
        if(matched && s.pending.length)drainWarmup(s,t);
        if(matched && local){
          // Clear only the provisional queue, keeping the new clock fit.
          s.fit.anchor=null;
          flush(s);
        }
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
        s.system=studio && msg.system===true;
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
    if(nextRoute(s,e.code)){
      s.routes.shift();
      connect(s);
      return;
    }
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
  const restoreRoute=mediaRoute();
  try{
    ctx=new AudioContext({latencyHint:'interactive'});
    const ready=ctx.resume();
    const s=session={ctx,restoreRoute,routes:roomRoutes(invitePath,studio?STUDIO_RELAY:null),
      code:code.value,gain:ctx.createGain(),master:0,muted:false,attempts:0,
      sources:new Set(),joined:false,last:0};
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
    await Promise.race([ready,new Promise(r=>setTimeout(r,1500))]);
    if(session!==s)return;
    connect(s);
    s.watch=setInterval(()=>{
      report(s);
      if(s.joined && s.ws.readyState===WebSocket.OPEN &&
         now()-s.health>20)s.ws.close(4002,'Stalled');
    },250);
  }catch{
    if(!session){ctx?.close().catch(()=>{});restoreRoute();}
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
