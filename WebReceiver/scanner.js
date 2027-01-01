import jsQR from 'jsqr';
import {invitation} from './invite.js';

export function scanner(onInvite){
  const dialog=document.getElementById('scanner');
  const video=dialog.querySelector('video');
  const message=dialog.querySelector('p');
  const canvas=document.createElement('canvas');
  const ctx=canvas.getContext('2d',{willReadFrequently:true});
  let run=0,timer;
  function stop(){
    run++;
    clearTimeout(timer);
    for(const track of video.srcObject?.getTracks()||[])track.stop();
    video.srcObject=null;
    canvas.width=0;
    if(dialog.open)dialog.close();
  }
  function scan(id){
    if(id!==run)return;
    if(video.readyState>=2 && video.videoWidth){
      const size=Math.min(video.videoWidth,video.videoHeight);
      const w=Math.min(640,size);
      if(canvas.width!==w)canvas.width=canvas.height=w;
      ctx.drawImage(video,(video.videoWidth-size)/2,(video.videoHeight-size)/2,size,size,0,0,w,w);
      const qr=jsQR(ctx.getImageData(0,0,w,w).data,w,w,{inversionAttempts:'dontInvert'});
      if(qr){
        const digits=invitation(qr.data);
        if(digits){stop();onInvite(digits,qr.data);return;}
        message.textContent='Use the QR code shown in the host’s Pairtone room.';
      }
    }
    timer=setTimeout(()=>scan(id),160);
  }
  dialog.querySelector('button').onclick=stop;
  dialog.oncancel=stop;
  dialog.onclose=()=>{if(!dialog.open)stop();};
  window.addEventListener('pagehide',stop);
  document.addEventListener('visibilitychange',()=>{if(document.hidden && dialog.open)stop();});
  document.getElementById('scan').onclick=async()=>{
    const id=++run;
    dialog.showModal();
    message.textContent='Point your camera at the host’s QR code.';
    try{
      const stream=await navigator.mediaDevices.getUserMedia({
        video:{facingMode:{ideal:'environment'},width:{ideal:1280}},audio:false
      });
      if(id!==run){stream.getTracks().forEach(track=>track.stop());return;}
      video.srcObject=stream;
      await video.play();
      scan(id);
    }catch(error){
      if(id!==run)return;
      stop();
      document.getElementById('error').textContent=error.name==='NotAllowedError'
        ?'Camera access is off. Enter the six digits or allow the camera in site settings.'
        :'Camera unavailable. Enter the six digits from the host.';
      document.getElementById('error').hidden=false;
    }
  };
  return stop;
}
