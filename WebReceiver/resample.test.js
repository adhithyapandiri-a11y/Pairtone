const assert=require('node:assert/strict');
const {StereoResampler,filterDelay}=require('./resample.js');
for(const rate of [44100,48000,96000]){
  const converter=new StereoResampler(rate);
  for(const freq of [60,1000,12000,16000]){
    const wave=x=>.7*Math.cos(2*Math.PI*freq*x/48000);
    let energy=0,error=0;
    for(let k=0;k<24;k++){
      const frames=rate/50+k%3-1;
      const input=Float32Array.from({length:960},(_,i)=>wave(k*960+i));
      const [l,r]=converter.convert([input,new Float32Array(960)],frames,k!==0);
      assert.equal(l.length,frames);
      assert.ok(r.every(x=>x===0));
      if(k===0)continue;
      for(let j=0;j<frames;j++){
        const expected=wave(k*960+j*960/frames-filterDelay*48000);
        energy+=expected**2;error+=(expected-l[j])**2;
      }
    }
    const snr=10*Math.log10(energy/error);
    assert.ok(snr>44,rate+' Hz, '+freq+' Hz tone, '+snr+' dB');
    if(freq===16000)console.log('PASS:',rate,'Hz with drift, 16 kHz test signal/error ratio',snr.toFixed(1),'dB');
  }
}
