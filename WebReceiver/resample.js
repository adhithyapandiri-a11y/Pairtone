// Convert each 20 ms stereo frame to exactly the output sample count chosen by
// the drift controller. Carry both channels across boundaries so interpolation
// never uses a zero in place of a neighboring packet's samples.
const radius=16, taps=2*radius, phases=512;
export const filterDelay=radius/48000;

export class StereoResampler {
  fir=new Float32Array((phases+1)*taps);
  constructor(rate,sourceRate=48000){
    this.sourceRate=sourceRate;
    this.size=sourceRate/50;
    this.data=[new Float32Array(this.size+taps),new Float32Array(this.size+taps)];
    this.filterDelay=radius/sourceRate;
    const cutoff=rate>=sourceRate?1:.96*rate/sourceRate;
    for(let phase=0;phase<=phases;phase++){
      const base=phase*taps;
      let sum=0;
      for(let k=0;k<taps;k++){
        const x=Math.PI*(k+1-radius-phase/phases);
        const weight=(x===0?cutoff:Math.sin(cutoff*x)/x)*(.5+.5*Math.cos(x/radius));
        this.fir[base+k]=weight;
        sum+=weight;
      }
      for(let k=0;k<taps;k++)this.fir[base+k]/=sum;
    }
  }
  convert(input,frames,adjacent){
    const size=this.size;
    const [l,r]=this.data;
    for(let ch=0;ch<2;ch++){
      const data=this.data[ch];
      if(adjacent)data.copyWithin(0,size);
      else data.fill(0,0,taps);
      data.set(input[ch],taps);
    }
    if(frames===size)return [l.slice(radius,radius+size),r.slice(radius,radius+size)];
    const left=new Float32Array(frames),right=new Float32Array(frames);
    const fir=this.fir;
    for(let i=0;i<frames;i++){
      const pos=i*size/frames;
      const j=Math.floor(pos),base=Math.round((pos-j)*phases)*taps;
      let a=0,b=0;
      for(let k=0;k<taps;k++){
        const h=fir[base+k];
        a+=l[j+1+k]*h;
        b+=r[j+1+k]*h;
      }
      left[i]=a;
      right[i]=b;
    }
    return [left,right];
  }
}
