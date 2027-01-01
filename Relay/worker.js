// One ephemeral room per code. There are no recordings, accounts or database writes.
const maxGuests = 32;
const graceMs = 5*60*1000;
function deny(status) { return new Response(null,{status}); }
function send(ws,data) {
  try { ws.send(typeof data === 'string' || data instanceof ArrayBuffer ? data : JSON.stringify(data)); }
  catch { close(ws,1011); }
}
function close(ws,code=1000) { try { ws.close(code); } catch {} }

export default {
  async fetch(request,env) {
    const url=new URL(request.url);
    const host=url.pathname==='/host';
    if (!host && url.pathname!=='/listen') return deny(404);
    if (request.headers.get('Upgrade')?.toLowerCase()!=='websocket') return deny(426);
    const ip=request.headers.get('CF-Connecting-IP') || 'local';
    if (!(await (host?env.OPENS:env.JOINS).limit({key:ip})).success) return deny(429);
    // Keep the code out of URLs and access logs. A host can never pick or reclaim a code.
    const protocols=(request.headers.get('Sec-WebSocket-Protocol')||'').split(',').map(s=>s.trim());
    const code=host ? String(crypto.getRandomValues(new Uint32Array(1))[0]%1000000).padStart(6,'0')
      : protocols.find(p=>/^room\.[0-9]{6}$/.test(p))?.slice(5);
    if (!code || (!host && !protocols.includes('pairtone.v1'))) return deny(400);
    const headers=new Headers(request.headers);
    headers.set('X-Room',code);
    return env.ROOMS.getByName(code).fetch(new Request(request,{headers}));
  }
};

export class AudioRoom {
  constructor(_,env){this.pcm=env?.PAIR_PCM==='1';this.studio=env?.STUDIO==='1';}
  validAudio(bytes){
    if(!this.pcm)return bytes.byteLength>=9 && bytes.byteLength<=1284;
    if(bytes.byteLength<16)return false;
    const v=new DataView(bytes),rate=v.getUint32(8,true),n=v.getUint32(12,true);
    return Number.isFinite(v.getFloat64(0,true)) &&
      [32000,44100,48000,88200,96000,176400,192000].includes(rate) &&
      n===rate/50 && bytes.byteLength===16+8*n;
  }
  guests=new Map();
  host=null;
  live=false;
  locked=false;
  gain=0;
  next=0;
  fetch(request) {
    const host=new URL(request.url).pathname==='/host';
    if (host && this.host) return deny(409);
    const [client,socket]=Object.values(new WebSocketPair());
    socket.binaryType="arraybuffer";
    socket.accept();
    const response=new Response(null,{status:101,webSocket:client,
      headers:host ? {} : {'Sec-WebSocket-Protocol':'pairtone.v1'}});
    // A private per-listener credential allows the same tab to return through
    // a lock without admitting anyone new or consuming a second slot.
    const protocols=(request.headers.get('Sec-WebSocket-Protocol')||'').split(',').map(p=>p.trim());
    const token=protocols.find(p=>/^resume\.[a-f0-9-]{36}$/.test(p))?.slice(7);
    const returning=!host && token && [...this.guests].find(([,g])=>g.token===token);
    if (!host && !returning && (!this.host || this.locked || this.guests.size>=maxGuests)) {
      close(socket,!this.host?4004:this.locked?4003:4008);
      return response;
    }
    const id=host?0:returning?returning[0]:++this.next;
    const peer={socket,last:Date.now(),epoch:0,messages:0};
    if (host) {
      this.host=peer;
      this.code=request.headers.get('X-Room');
      this.session=crypto.randomUUID();
      this.timer=setInterval(()=>this.health(),5000);
    } else {
      peer.token=returning?token:crypto.randomUUID();
      this.guests.set(id,peer);
      if(returning && returning[1].socket) close(returning[1].socket,4009);
      send(socket,{type:'joined',token:peer.token,session:this.session,live:this.live,gain:this.gain,...(this.studio?{system:!!this.system}:{})});
    }
    this.status();
    const remove=()=>this.remove(id,peer);
    const disconnect=event=>{
      if(host || event.code===4010 || event.code===1000 || event.code===1005){remove();return;}
      if(this.guests.get(id)!==peer || !peer.socket)return;
      peer.socket=null;
      peer.until=Date.now()+graceMs;
    };
    socket.addEventListener('close',disconnect);
    socket.addEventListener('error',disconnect);
    socket.addEventListener('message',e=>{
      if ((host?this.host:this.guests.get(id))!==peer) return;
      const now=Date.now();
      if (now-peer.epoch>=1000) {peer.epoch=now;peer.messages=0;peer.audio=0;}
      peer.last=now;
      if (++peer.messages>(host?600:25)) {close(socket,4001);remove();return;}
      if (e.data instanceof ArrayBuffer) {
        if (host && this.live && this.validAudio(e.data) && (!this.pcm || (peer.audio=(peer.audio||0)+1)<=100)) this.broadcast(e.data);
        else {close(socket,4001);remove();}
        return;
      }
      let msg;
      try { if(e.data.length<512) msg=JSON.parse(e.data); } catch {}
      if (!msg) return;
      if (!host) {
        if (msg.type==='ping' && Number.isFinite(msg.a)) {
          const probe={type:'ping',id,a:msg.a};
          if(this.studio){
            if(Number.isFinite(msg.output)&&msg.output>=0&&msg.output<=1)probe.output=msg.output;
            if(Number.isFinite(msg.rtt)&&msg.rtt>=0&&msg.rtt<=1.2)probe.rtt=msg.rtt;
            if(Number.isFinite(msg.stamp)&&Number.isFinite(msg.lead)&&Math.abs(msg.lead)<=2){
              probe.stamp=msg.stamp;probe.lead=msg.lead;
            }
          }
          send(this.host.socket,probe);
        }
        return;
      }
      if (msg.type==='pong' && [msg.a,msg.b,msg.c].every(Number.isFinite)) {
        const listener=this.guests.get(msg.id);
        if (listener?.socket) send(listener.socket,{type:'pong',a:msg.a,b:msg.b,c:msg.c});
      } else if (msg.type==='state' && typeof msg.live==='boolean' && Number.isFinite(msg.gain)) {
        this.live=msg.live;this.system=this.studio && msg.system===true;
        this.gain=Math.min(1,Math.max(0,msg.gain));
        this.broadcast(JSON.stringify({type:'state',live:this.live,gain:this.gain,...(this.studio?{system:!!this.system}:{})}));
      } else if (msg.type==='lock') {
        this.locked=!!msg.locked;
        this.status();
      } else if (msg.type==='keep') this.status();
    });
    return response;
  }
  broadcast(data) {
    for (const {socket} of this.guests.values()) if(socket) send(socket,data);
  }
  status() {
    if (this.host) send(this.host.socket,{type:'room',code:this.code,count:this.guests.size,locked:this.locked});
  }
  remove(id,peer) {
    if (id===0 && this.host===peer) {
      clearInterval(this.timer);
      this.host=null;
      this.live=this.locked=false;
      this.gain=0;
      for (const {socket} of this.guests.values()) if(socket) close(socket,4000);
      this.guests.clear();
    } else if (this.guests.get(id)===peer) {
      this.guests.delete(id);
      this.status();
    }
  }
  health() {
    if (this.host && Date.now()-this.host.last>16000) {
      close(this.host.socket,4000);
      this.remove(0,this.host);
      return;
    }
    for (const [id,peer] of this.guests) {
      if(!peer.socket){
        if(Date.now()>=peer.until)this.remove(id,peer);
      } else if(Date.now()-peer.last>120000){
        close(peer.socket,4002);
        peer.socket=null;
        peer.until=Date.now()+graceMs;
      } else if(Date.now()-peer.last>3000) {
        // Incoming messages can run even when timers in hidden tabs are throttled.
        send(peer.socket,{type:'pulse'});
      }
    }
  }
}
