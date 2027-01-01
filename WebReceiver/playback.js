// Request a media playback session before opening the device. Some browsers
// choose their output route when the AudioContext is constructed.
export function mediaRoute(){
  let previous;
  try{
    previous=navigator.audioSession?.type;
    if(previous!==undefined)navigator.audioSession.type='playback';
  }catch{}
  return ()=>{
    try{
      if(previous!==undefined && navigator.audioSession.type==='playback')
        navigator.audioSession.type=previous;
    }catch{}
  };
}

// Keep a single, timestamped stereo output even when the page is hidden.
// A MediaStream/HTMLAudioElement bridge adds its own unmeasured playout queue.
export function startPlayback(ctx,source,onChange,resume){
  const controls=navigator.mediaSession;
  let closed=false,paused=false;
  source.connect(ctx.destination);
  function state(){
    try{if(controls)controls.playbackState=paused?'paused':'playing';}catch{}
    onChange();
  }
  function pause(){
    if(closed || paused)return;
    paused=true;
    source.disconnect(ctx.destination);
    state();
  }
  function play(){
    if(closed || !paused)return;
    paused=false;
    source.connect(ctx.destination);
    state();
  }
  if(controls){
    try{controls.metadata=new MediaMetadata({title:'Pairtone',artist:'Live room'});}catch{}
    try{controls.setActionHandler('pause',pause);}catch{}
    try{controls.setActionHandler('play',resume);}catch{}
    state();
  }
  function close(){
    if(closed)return;
    closed=true;
    if(!paused)source.disconnect(ctx.destination);
    if(controls){
      for(const action of ['play','pause'])try{controls.setActionHandler(action,null);}catch{}
      try{controls.metadata=null;controls.playbackState='none';}catch{}
    }
  }
  return {close,play,get paused(){return paused;}};
}
