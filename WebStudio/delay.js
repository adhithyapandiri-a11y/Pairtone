// One schedule per room. Feedback references a sent frame, so old reports
// cannot accidentally add the same delay again after a network change.
export class RoomDelay {
  delay=.24;
  target=.24;
  sent=new Map();
  peers=new Map();
  report({id,stamp,lead,rtt,output=0},now){
    let previous=this.peers.get(id);
    if(previous && now-previous.at>6)previous=null;
    if(previous?.stamp!==undefined && stamp<=previous.stamp)return;
    const original=this.sent.get(stamp);
    let need;
    if(original!==undefined && Number.isFinite(lead)){
      // Leave 120 ms beyond the slow end of the observed arrival distribution.
      need=original-lead+.12;
    }else if((!previous || !this.sent.size) && Number.isFinite(rtt)){
      need=rtt/2+.105+output;
    }else return;
    need=Math.min(1.6,Math.max(.105,need));
    // Do not move every speaker to match one temporary stall. Confirm large
    // increases with two of the last three independent arrival reports.
    const history=previous && now-previous.at<5 ? previous.history.slice(-2) : [];
    let confirmed=need;
    if(original!==undefined && Number.isFinite(lead)){
      history.push(need);
      const baseline=previous?.need??this.delay;
      if(need>baseline+.10){
        const supported=[...history,baseline].sort((a,b)=>b-a)[1];
        confirmed=Math.max(baseline+.08,supported);
      }
    }
    this.peers.set(id,{need:confirmed,at:now,history,stamp,rtt:rtt??previous?.rtt});
  }
  tick(now,hostLatency=0){
    const elapsed=Math.max(0,Math.min(.05,now-(this.last??now)));
    this.last=now;
    for(const [id,p] of this.peers)if(now-p.at>6)this.peers.delete(id);
    // System audio is captured independently of the output device. The
    // estimated device latency overlaps network transit rather than adding
    // to it. Never schedule earlier than the listener budget permits.
    const hostFloor=Number.isFinite(hostLatency)?Math.min(.74,Math.max(0,hostLatency)):0;
    const next=Math.max(hostFloor,this.peers.size?Math.max(...Array.from(this.peers.values(),p=>p.need)):.24);
    if(next>this.target+.012 || next<this.target-.022)this.target=next;
    // Before the first frame we only have round trips, not the audio
    // path. Reserve space for startup jitter and mobile output queues.
    // Once playing, never jump the whole room forward for a slow peer.
    if(!this.sent.size){
      // A distant relay can take several round trips to clear an upload
      // burst. Keep the short start for low-latency rooms.
      const rtts=Array.from(this.peers.values(),p=>p.rtt).filter(Number.isFinite);
      const initial=rtts.length?Math.max(...rtts)*3+.18:1.3;
      this.delay=Math.min(1.6,Math.max(.36,initial,this.target+.22));
    }
    else this.delay+=Math.sign(this.target-this.delay)*Math.min(Math.abs(this.target-this.delay),elapsed*.002);
    return this.delay;
  }
  remember(stamp,delay=this.delay){
    this.sent.set(stamp,delay);
    if(this.sent.size>300)this.sent.delete(this.sent.keys().next().value);
  }
}

// AudioWorklet messages may arrive in one burst after a busy main thread.
// Keep unsent frames here, where stale ones can expire before TCP blocks
// fresher audio. The Studio relay accepts at most 100 audio frames/second.
export class UploadQueue {
  frames=[];
  credit=10;
  push(frame,now,socket,send){
    this.credit=Math.min(10,this.credit+Math.max(0,now-(this.last??now))*75);
    this.last=now;
    this.frames.push(frame);
    let dropped=false;
    while(this.frames.length){
      const next=this.frames[0];
      if(next.when<now+.025 || this.frames.length>120){
        this.frames.shift();
        dropped=true;
        continue;
      }
      if(this.credit<1 || socket.bufferedAmount>=next.data.byteLength*6)break;
      this.credit--;
      send(this.frames.shift());
    }
    return dropped;
  }
}
