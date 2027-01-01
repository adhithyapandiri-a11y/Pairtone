// Validate before copying into Web Audio. No gain, EQ or sample conversion.
export function unpack(bytes){
  if(bytes.byteLength<16)return null;
  const view=new DataView(bytes);
  const when=view.getFloat64(0,true),rate=view.getUint32(8,true),n=view.getUint32(12,true);
  if(!Number.isFinite(when)||![32000,44100,48000,88200,96000,176400,192000].includes(rate)||
     n!==rate/50||bytes.byteLength!==16+n*8)return null;
  const l=new Float32Array(n),r=new Float32Array(n);
  for(let i=0;i<n;i++){
    l[i]=view.getFloat32(16+i*8,true);
    r[i]=view.getFloat32(20+i*8,true);
    if(!Number.isFinite(l[i])||!Number.isFinite(r[i]))return null;
  }
  return {when,rate,channelData:[l,r]};
}
