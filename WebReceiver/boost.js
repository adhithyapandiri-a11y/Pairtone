// Use the already decoded packet for lookahead. Both channels follow the
// same envelope, with no extra buffering or shift in playback time.
export class Boost {
  level=1;
  envelope=new Float32Array(960);
  apply([left,right],enabled){
    if(!enabled && this.level===1)return;
    const target=enabled?4:1;
    let limit=4;
    for(let i=left.length-1;i>=0;i--){
      const peak=Math.max(Math.abs(left[i]),Math.abs(right[i]));
      limit=Math.min(4,limit+0.012,0.94/peak);
      this.envelope[i]=limit;
    }
    for(let i=0;i<left.length;i++){
      const delta=target-this.level;
      const next=this.level+delta*(delta<0?0.002:0.0001);
      this.level=Math.min(this.envelope[i],Math.abs(delta)<0.0001?target:next);
      left[i]*=this.level;
      right[i]*=this.level;
    }
  }
}
