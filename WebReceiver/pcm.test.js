const assert=require('node:assert/strict');
const {unpack}=require('./pcm.js');
const {StereoResampler}=require('./resample.js');
for(const rate of [32000,44100,48000,88200,96000,176400,192000]){
  const n=rate/50,bytes=new ArrayBuffer(16+8*n),view=new DataView(bytes);
  view.setFloat64(0,3.25,true);view.setUint32(8,rate,true);view.setUint32(12,n,true);
  const convert=new StereoResampler(rate,rate);
  const previous=[[],[]];
  for(let block=0;block<4;block++){
    for(let i=0;i<2*n;i++)view.setFloat32(16+4*i,Math.sin(i+block)*(i%3?1.1:1e-9),true);
    const pcm=unpack(bytes);
    assert.equal(pcm.when,3.25);
    const output=convert.convert(pcm.channelData,n,block!==0);
    for(let ch=0;ch<2;ch++){
      for(let i=0;i<n;i++){
        const value=view.getFloat32(16+8*i+ch*4,true);
        assert.equal(pcm.channelData[ch][i],value);
        previous[ch].push(value);
        assert.equal(output[ch][i],previous[ch][block*n+i-16]??0);
      }
    }
  }
  assert.equal(unpack(bytes.slice(0,-1)),null);
  view.setFloat32(16,NaN,true);assert.equal(unpack(bytes),null);
  view.setUint32(8,1,true);assert.equal(unpack(bytes),null);
}
console.log('PASS: unchanged stereo samples at all seven matching rates, including quiet signals and packet boundaries.');
