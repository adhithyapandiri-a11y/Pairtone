// Work on decoded 20 ms stereo packets before the host and listener faders.
// Track program power, ignoring silence so pauses don't wind up the gain.
export class Loudness {
  power=0;
  gain=1;
  limited=1;
  ceiling=new Float32Array(960);
  apply([left,right]){
    let energy=0,limit=8;
    // Look ahead inside this packet only. Link the channels to preserve stereo.
    for(let i=959;i>=0;i--){
      const l=left[i],r=right[i];
      energy+=l*l+r*r;
      limit=Math.min(8,limit+0.018,0.94/Math.max(Math.abs(l),Math.abs(r)));
      this.ceiling[i]=limit;
    }
    const mean=energy/1920;
    if(mean>0.00001){
      this.power+= (mean-this.power)*(this.power===0?1:mean>this.power?0.12:0.018);
    }
    // Aim near -10 dBFS RMS on sustained material. Leave loud masters alone.
    const target=this.power && mean>0.00001
      ? Math.min(8,Math.max(1,0.316/Math.sqrt(this.power))) : 1;
    for(let i=0;i<960;i++){
      const delta=target-this.gain;
      this.gain+=delta*(delta<0?0.0005:0.00006);
      // Recover separately after short peaks, so one drum hit does not
      // suppress the following music for the whole leveling window.
      this.limited=Math.min(this.ceiling[i],this.gain,this.limited+(this.gain-this.limited)*0.0008);
      left[i]*=this.limited;
      right[i]*=this.limited;
    }
  }
}
