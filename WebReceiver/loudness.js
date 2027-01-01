// Preserve the host's dynamics. Limit only peaks outside the playback range
// (Opus can overshoot full scale). No makeup gain or packet delay.
export class Loudness {
  gain=1;
  ceiling=new Float32Array(960);
  apply([left,right]){
    if(this.ceiling.length<left.length)this.ceiling=new Float32Array(left.length);
    let limit=1;
    for(let i=left.length-1;i>=0;i--){
      limit=Math.min(1,limit+0.005,1/Math.max(Math.abs(left[i]),Math.abs(right[i])));
      this.ceiling[i]=limit;
    }
    for(let i=0;i<left.length;i++){
      this.gain=Math.min(this.ceiling[i],this.gain+(1-this.gain)*0.0008);
      left[i]*=this.gain;
      right[i]*=this.gain;
    }
  }
}
