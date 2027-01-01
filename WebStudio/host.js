import {RoomDelay,UploadQueue} from './delay.js';
import qr from 'qrcode-generator';
import {OutputClock} from '../WebReceiver/timing.js';
const $=id=>document.getElementById(id);
const now=()=>performance.now()/1000;
const endpoint=STUDIO_RELAY+'/host';
const modes={
  tab:'Pick a Chrome tab with audio. Playback starts after two seconds so this computer can play in time with the room.',
  system:'Choose Entire Screen with system audio. Listeners share one clock. Native apps may play ahead on this computer.',
  file:'Play a local audio file together without screen sharing. Only the audio stream leaves this browser.'
};
let mode='tab',room=null;
function problem(text=''){
  $('problem').textContent=text;
  $('problem').hidden=!text;
}
function choose(next){
  mode=next;
  problem();
  for(const b of document.querySelectorAll('[data-mode]'))b.setAttribute('aria-pressed',b.dataset.mode===mode);
  $('hint').textContent=modes[mode];
  $('file').hidden=mode!=='file';
  $('permission').textContent=mode==='file'?'No screen or microphone access needed.':'For no screen access, choose Audio file.';
}
for(const b of document.querySelectorAll('[data-mode]'))b.onclick=()=>choose(b.dataset.mode);
choose(navigator.mediaDevices?.getDisplayMedia?'system':'file');

const bars=$('bars'),pen=bars.getContext('2d');
function paint(t){
  const quiet=matchMedia('(prefers-reduced-motion:reduce)').matches;
  pen.clearRect(0,0,760,200);
  for(let i=0;i<=72;i++){
    const x=(i-36)/36;
    const env=Math.pow(1-Math.abs(x),.66);
    const level=5+182*env*(.15+.85*Math.cos(8*x+Math.sin(t/1300)*.42)**2)*(.7+.3*Math.cos(i*1.7+t/900)**2);
    pen.lineWidth=6;pen.lineCap='round';pen.strokeStyle='rgba(122,255,218,'+(.22+.78*env)+')';
    pen.beginPath();pen.moveTo(20+10*i,100-level/2);pen.lineTo(20+10*i,100+level/2);pen.stroke();
  }
  if(!quiet&&!room)requestAnimationFrame(paint);
}
paint(0);
function send(r,msg){
  if(room===r&&r.ws.readyState===1)r.ws.send(JSON.stringify(msg));
}
function stop(r){
  const a=r.audio;
  r.audio=null;
  if(!a)return;
  r.timing=new RoomDelay();
  if(a.windowOnly)$('privacy').textContent='Native apps and alerts are included. Native apps can play ahead of listeners. Anyone with the code can listen.';
  send(r,{type:'state',live:false,gain:1});
  for(const track of a.stream?.getTracks()||[])track.stop();
  clearInterval(a.watch);
  if(a.node)a.node.port.onmessage=null;
  if(a.url){
    a.player.pause();a.player.removeAttribute('src');a.player.load();
    URL.revokeObjectURL(a.url);a.player.hidden=true;
    const fresh=a.player.cloneNode(false);
    a.player.replaceWith(fresh);
  }
  a.ctx.close().catch(()=>{});
  $('meter').firstElementChild.style.transform='scaleX(0)';
  $('share').textContent='Start sharing';
  $('state').textContent='Ready to share';
  $('share').disabled=false;
}
function end(message=''){
  const r=room;
  if(!r)return;
  stop(r);room=null;
  clearInterval(r.timer);
  r.ws.close();
  $('live').hidden=true;$('setup').hidden=false;
  $('create').disabled=false;$('create').textContent='Create room';
  $('number').textContent='';$('qr').replaceChildren();
  problem(message);paint(0);
}
$('end').onclick=()=>end();
window.addEventListener('pagehide',()=>end());
$('copy').onclick=async()=>{
  const r=room;
  try{await navigator.clipboard.writeText(r.link);$('copy').textContent='Copied';setTimeout(()=>$('copy').textContent='Copy invite link',1700);}
  catch{problem('Copy this link manually — '+r.link);}
};
$('lock').onclick=()=>send(room,{type:'lock',locked:!room.locked});
$('create').onclick=()=>{
  if(room)return;
  if(mode==='file'&&!$('file').files.length)return $('file').click();
  if(mode!=='file'&&!navigator.mediaDevices?.getDisplayMedia)return problem('Use desktop Chrome for capture, or choose Audio file.');
  problem();
  const r=room={ws:new WebSocket(endpoint),last:now(),mode,timing:new RoomDelay(),file:$('file').files[0]};
  $('create').disabled=true;$('create').textContent='Connecting…';
  r.ws.onclose=()=>{if(room===r)end('Room connection lost. Create a new room to try again.');};
  r.timer=setInterval(()=>{
    if(now()-r.last>15)end('The relay stopped responding. Try creating a new room.');
    else send(r,{type:'keep'});
  },4000);
  r.ws.onmessage=e=>{
    if(room!==r)return;
    r.last=now();
    const m=JSON.parse(e.data);
    if(m.type==='ping'){
      if(r.mode==='system')r.timing.report(m,r.last);
      return send(r,{type:'pong',id:m.id,a:m.a,b:r.last,c:now()});
    }
    if(m.type!=='room'||!/^\d{6}$/.test(m.code))return;
    r.locked=m.locked;r.count=m.count;
    $('lock').textContent=r.locked?'Unlock room':'Lock room';
    $('count').textContent=m.count+' listener'+(m.count===1?'':'s');
    if(r.link)return;
    r.link=location.origin+'/listen/#'+m.code;
    const image=qr(0,'M');image.addData(r.link);image.make();
    $('qr').innerHTML=image.createSvgTag(4,16);
    $('number').textContent=m.code.slice(0,3)+' '+m.code.slice(3);
    $('state').textContent='Ready to share';
    $('privacy').textContent=(r.mode==='system'?'Enable “Share with system audio” before choosing your screen. Includes alerts. Native apps can play ahead of listeners. ':r.mode==='tab'?'Choose another tab with audio enabled. Only audio is sent. ':'Only the playing audio is sent. ' )+'Anyone with the code can listen. Lock to block new joins.';
    $('live').hidden=false;$('setup').hidden=true;
  };
};

async function start(r){
  const ctx=new AudioContext({latencyHint:'interactive',sampleRate:48000});
  const a=r.audio={ctx,player:$('track')};
  const tab=r.mode==='tab';
  const resume=ctx.resume();
  resume.catch(()=>{});
  if(r.mode!=='file'){
    const stream=await navigator.mediaDevices.getDisplayMedia({
      video:{displaySurface:tab?'browser':'monitor',frameRate:{ideal:1}},
      audio:{channelCount:{ideal:2},sampleRate:{ideal:48000},suppressLocalAudioPlayback:tab,echoCancellation:false,noiseSuppression:false,autoGainControl:false},
      selfBrowserSurface:'exclude',systemAudio:tab?'exclude':'include',windowAudio:tab?'exclude':'system',surfaceSwitching:'exclude'
    });
    if(r.audio!==a){stream.getTracks().forEach(t=>t.stop());return;}
    a.stream=stream;
    const video=stream.getVideoTracks()[0],sound=stream.getAudioTracks()[0];
    if(!sound)throw Error('Turn on “Share with system audio” or tab audio in Chrome, then share again.');
    const surface=video?.getSettings().displaySurface;
    if(tab?surface!=='browser':!['monitor','window'].includes(surface))throw Error(tab?'Select another Chrome tab.':'Select Entire Screen with system audio enabled.');
    if(tab&&sound.getSettings().suppressLocalAudioPlayback!==true)throw Error('Chrome didn’t confirm tab silencing. Use Audio file for timed playback.');
    video.enabled=false;
    if(!tab){
      video.stop();
      if(sound.readyState!=='live')throw Error('This browser ended audio along with video. Try desktop Chrome.');
      a.windowOnly=surface==='window';
      if(a.windowOnly)$('privacy').textContent='Window selected. Chrome may share just this app or all system sounds. Choose Entire Screen for the full mix. Anyone with the code can listen.';
    }
    for(const track of stream.getTracks())track.onended=()=>{if(r.audio===a)stop(r);};
    if(sound.readyState==='ended')throw Error('Audio capture ended. Choose a source again.');
    a.source=ctx.createMediaStreamSource(new MediaStream([sound]));
  }else{
    a.url=URL.createObjectURL(r.file);
    a.player.src=a.url;a.player.hidden=false;
    a.source=ctx.createMediaElementSource(a.player);
  }
  await resume;
  await ctx.audioWorklet.addModule('/capture.js');
  if(r.audio!==a)return;
  if(ctx.sampleRate!==48000)throw Error('This browser could not start at 48 kHz.');
  const node=a.node=new AudioWorkletNode(ctx,'capture',{numberOfOutputs:0,channelCount:2,channelCountMode:'explicit'});
  const clock=new OutputClock(),upload=new UploadQueue(),delay=2;
  if(r.mode!=='system'){
    const buffer=ctx.createDelay(3);
    buffer.delayTime.value=delay;
    a.source.connect(buffer).connect(ctx.destination);
  }
  node.onprocessorerror=()=>{if(r.audio===a){stop(r);problem('Capture stopped. Try sharing again.');}};
  const label=r.mode==='system'?(a.windowOnly?'Window':'System')+' · host timing estimated':'Timed '+(tab?'tab':'file')+' · 2 s start delay';
  let meter=0,signal=now(),lastPacket=now(),announced=false;
  function announce(live){
    if(live===announced)return;
    announced=live;
    send(r,{type:'state',live,gain:1,system:r.mode==='system'});
  }
  // Keep the room open during a capture stall, without advertising silence
  // as a live feed. Resume on the first valid audio packet.
  a.watch=setInterval(()=>{
    if(r.audio!==a || now()-lastPacket<3)return;
    announce(false);
    $('state').textContent='Audio paused · check the source or restart sharing';
    if(ctx.state==='suspended')ctx.resume().catch(()=>{});
  },1000);
  node.port.onmessage=({data})=>{
    if(r.audio!==a||r.ws.readyState!==1)return;
    const view=new DataView(data),time=now();
    const system=r.mode==='system';
    const hostLatency=ctx.outputLatency||0;
    const buffer=system?r.timing.tick(time,hostLatency):delay;
    // System capture isn't monitored on this device. Use its input timeline,
    // without adding a second copy of the host speaker output latency.
    const source=view.getFloat64(0,true);
    if(system){
      // A busy main thread can deliver many old packets in one callback
      // burst. Estimate the origin using the current render head in that case.
      const observed=time-Math.max(source+.02,ctx.currentTime);
      a.origin??=observed;
      if(Math.abs(observed-a.origin)>.5)a.origin=observed;
      else a.origin+=Math.max(-.00001,Math.min(.000002,observed-a.origin));
    }
    const when=source+buffer+(system?a.origin:-clock.sample(ctx,time));
    view.setFloat64(0,when,true);
    if(!r.count){
      upload.frames.length=0;
      lastPacket=time;
      announce(true);
    }else{
      const dropped=upload.push({when,data,buffer},time,r.ws,frame=>{
        lastPacket=time;
        announce(true);
        if(system)r.timing.remember(frame.when,frame.buffer);
        r.ws.send(frame.data);
      });
      if(dropped)a.dropped=time;
    }
    if(time-meter>.08){
      meter=time;
      let peak=0;
      for(const x of new Float32Array(data,16))peak=Math.max(peak,Math.abs(x));
      $('meter').firstElementChild.style.transform='scaleX('+Math.min(1,Math.sqrt(peak))+')';
      if(peak>.000001)signal=time;
      $('state').textContent=time-(a.dropped??-Infinity)<1?'Upload is falling behind':time-signal>3?
        (a.url?'No sound · check the player':'No sound · check the source and audio sharing'):system?label+' · '+Math.round(buffer*1000)+' ms buffer':label;
    }
  };
  a.source.connect(node);
  $('share').textContent='Stop sharing';$('share').disabled=false;
  $('state').textContent=label;
  if(a.url){
    try{await a.player.play();}
    catch(e){if(r.audio===a)throw e;}
  }
}
$('share').onclick=async()=>{
  problem();
  const r=room;
  if(r.audio)return stop(r);
  $('share').disabled=true;
  try{await start(r);}
  catch(e){
    if(room!==r)return;
    stop(r);$('share').disabled=false;
    problem(e.name==='NotAllowedError'?'Sharing was cancelled or blocked. Allow screen sharing and include audio.':e.message);
  }
};
