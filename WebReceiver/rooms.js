const mac={
  opus:'wss://pairtone-live.pairtone-live.workers.dev/listen',
  pcm:'wss://pairtone-pcm.pairtone-live.workers.dev/listen'
};

export function roomRoutes(path,studioRelay){
  if(studioRelay)return [{url:studioRelay+'/listen',format:'pcm'}];
  const order=/^\/test\/?$/.test(path)?['pcm','opus']:['opus','pcm'];
  return order.map(format=>({format,url:mac[format]}));
}

// Only a definitive "no such room" may advance to the second Mac relay.
// Never forward a returning listener's token or retry a locked room elsewhere.
export function nextRoute(session,code){
  return code===4004 && !session.id && !session.token && session.routes.length>1;
}

export function decodeOpus(bytes,decoder){
  if(bytes.byteLength<9 || bytes.byteLength>1284)return null;
  const when=new DataView(bytes).getFloat64(0,true);
  if(!Number.isFinite(when))return null;
  const pcm=decoder.decodeFrame(new Uint8Array(bytes,8));
  if(pcm.errors.length || pcm.samplesDecoded!==960 || pcm.channelData.length!==2)return null;
  return {rate:48000,when,channelData:pcm.channelData};
}
