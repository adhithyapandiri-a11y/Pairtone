// Each 20 ms packet represents a contiguous span of the Web Audio clock.
class Capture extends AudioWorkletProcessor {
  constructor(){
    super();
    this.frames=sampleRate/50;
    this.pos=0;
    this.next=null;
  }
  append(start,length,left,right){
    for(let i=0;i<length;i++){
      if(!this.pos){
        this.packet=new ArrayBuffer(16+8*this.frames);
        const view=new DataView(this.packet);
        view.setFloat64(0,(start+i)/sampleRate,true);
        view.setUint32(8,sampleRate,true);
        view.setUint32(12,this.frames,true);
        this.values=new Float32Array(this.packet,16);
      }
      this.values[2*this.pos]=left?left[i]:0;
      this.values[2*this.pos+1]=right?right[i]:0;
      if(++this.pos===this.frames){
        this.port.postMessage(this.packet,[this.packet]);
        this.pos=0;
      }
    }
  }
  process([input]){
    if(!input.length)return true;
    const [left,right=left]=input;
    if(this.next!==null && currentFrame!==this.next){
      // Chrome may skip render quanta when the capture graph starts. Keep
      // subsequent samples at their true positions, as on the host output.
      const gap=currentFrame-this.next;
      if(gap>0 && gap<=this.frames*3)this.append(this.next,gap);
      else this.pos=0; // after suspension, start fresh without a backlog
    }
    this.append(currentFrame,left.length,left,right);
    this.next=currentFrame+left.length;
    return true;
  }
}
registerProcessor('capture',Capture);
