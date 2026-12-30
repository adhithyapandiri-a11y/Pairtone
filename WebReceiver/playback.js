// Use one audible path. On mobile the media element carries the room audio
// so Chrome can manage audio focus and transport controls in the background.
export function startPlayback(ctx,source,onChange,resume){
  const mobile=/Android|iPhone|iPad|iPod/i.test(navigator.userAgent) ||
    (navigator.platform==='MacIntel' && navigator.maxTouchPoints>1);
  if(!mobile || !ctx.createMediaStreamDestination){
    source.connect(ctx.destination);
    return null;
  }
  const player=new Audio();
  let sink,closed=false,paused=false;
  const controls=navigator.mediaSession;
  function state(){
    if(closed)return;
    try{if(controls)controls.playbackState=player.paused?'paused':'playing';}catch{}
    onChange();
  }
  function close(){
    if(closed)return;
    closed=true;
    player.onpause=player.onplaying=player.onerror=null;
    player.pause();
    player.srcObject=null;
    if(sink){
      try{source.disconnect(sink);}catch{}
      for(const track of sink.stream.getTracks())track.stop();
    }
    if(controls){
      for(const action of ['play','pause'])try{controls.setActionHandler(action,null);}catch{}
      try{controls.metadata=null;controls.playbackState='none';}catch{}
    }
  }
  function fallback(){
    if(closed)return;
    close();
    source.connect(ctx.destination);
    onChange();
  }
  function play(){
    if(closed)return;
    paused=false;
    player.play().catch(error=>{
      if(closed || paused || error?.name==='AbortError')return;
      fallback();
    });
  }
  try{
    sink=ctx.createMediaStreamDestination();
    source.connect(sink);
    player.setAttribute?.('playsinline','');
    player.srcObject=sink.stream;
    player.onpause=player.onplaying=state;
    player.onerror=fallback;
    play();
  }catch{fallback();return null;}
  if(controls){
    try{controls.metadata=new MediaMetadata({title:'Pairtone',artist:'Live room'});}catch{}
    try{controls.setActionHandler('pause',()=>{paused=true;player.pause();state();});}catch{}
    try{controls.setActionHandler('play',resume);}catch{}
  }
  return {close,play,get stopped(){return !closed && player.paused;},get paused(){return !closed && paused;}};
}
