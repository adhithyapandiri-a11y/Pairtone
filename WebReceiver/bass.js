// The Mac Opus path rolls off near 60 Hz. Shift that corner down toward
// 36 Hz with a bounded, stereo biquad before the receiver peak limiter.
// Input is always decoded at 48 kHz, regardless of the output device.
const z=Math.tan(Math.PI*59/48000), p=Math.tan(Math.PI*36/48000);
const norm=1+Math.SQRT2*p+p*p;
const b0=(1+Math.SQRT2*z+z*z)/norm, b1=2*(z*z-1)/norm, b2=(1-Math.SQRT2*z+z*z)/norm;
const a1=2*(p*p-1)/norm, a2=(1-Math.SQRT2*p+p*p)/norm;
export class BassCorrection {
  first=[0,0];
  second=[0,0];
  apply(channels){
    for(let ch=0;ch<2;ch++){
      const samples=channels[ch];
      let u=this.first[ch],v=this.second[ch];
      for(let i=0;i<samples.length;i++){
        const x=samples[i],y=b0*x+u;
        u=b1*x-a1*y+v;
        v=b2*x-a2*y;
        samples[i]=y;
      }
      this.first[ch]=u;
      this.second[ch]=v;
    }
  }
}
