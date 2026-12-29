// Online test fixture. Sends only a synthetic sample stream, never system audio.
import Foundation
@main struct WebTest {
 static var host=WebHost()
 static var timer:DispatchSourceTimer?
 static var index=0
 static var epoch=0.0
 static func main(){
   guard CommandLine.arguments.count==2,let rate=Int(CommandLine.arguments[1]),
         [44100,48000,96000].contains(rate) else{exit(1)}
   transport.async {
     host.changed={code,n,locked,error in
       if !error.isEmpty {print(error);exit(2)}
       if epoch==0 {
         print(code);fflush(stdout)
         if n>0 {begin(rate)}
       }
     }
     host.connect()
   }
   transport.asyncAfter(deadline:.now()+80){host.finish();exit(0)}
   dispatchMain()
 }
 static func begin(_ rate:Int){
   host.route(true,0.4)
   epoch=nowSeconds()
   let t=DispatchSource.makeTimerSource(queue:transport)
   timer=t
   t.schedule(deadline:.now(),repeating:.milliseconds(10))
   t.setEventHandler{
     let frames=rate/100
     var b=Data()
     b.put(epoch+Double(index)*0.01+0.8)
     var hz=UInt32(rate),length=UInt32(frames)
     withUnsafeBytes(of:&hz){b.append(contentsOf:$0)}
     withUnsafeBytes(of:&length){b.append(contentsOf:$0)}
     for f in 0..<frames {
       let v=Int16(1800*sin(2*Double.pi*330*Double(index*frames+f)/Double(rate)))
       let stereo=[v,v]
       stereo.withUnsafeBytes{b.append(contentsOf:$0)}
     }
     host.audio(b);index+=1
   }
   t.resume()
 }
}
