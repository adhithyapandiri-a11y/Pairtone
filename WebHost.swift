import Foundation
import AVFoundation

// One stereo encoder for the room. Interpolate onto a continuous 48 kHz
// timeline, preserving the fractional position across Core Audio callbacks.
final class WebEncoder {
    private let converter: AVAudioConverter
    private let input: AVAudioPCMBuffer
    private let packet: AVAudioCompressedBuffer
    private var position=0.0, expected=0.0, stamp=0.0
    private var filled=0, rate=0
    private var previous=(Float(0),Float(0))

    init?() {
        guard let pcm=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2),
              let opus=AVAudioFormat(settings:[AVFormatIDKey:kAudioFormatOpus,AVSampleRateKey:48000,
                                                 AVNumberOfChannelsKey:2,AVEncoderBitRateKey:128000]),
              let encoder=AVAudioConverter(from:pcm,to:opus),
              let buffer=AVAudioPCMBuffer(pcmFormat:pcm,frameCapacity:960) else{return nil}
        encoder.bitRate=128000
        converter=encoder
        input=buffer
        input.frameLength=960
        packet=AVAudioCompressedBuffer(format:opus,packetCapacity:1,maximumPacketSize:encoder.maximumOutputPacketSize)
    }

    func push(_ data:Data, emit:(Data)->Void) -> Bool {
        guard data.count>=20 else{return false}
        let when=data.number()
        return data.withUnsafeBytes { bytes in
            let hz=Int(bytes.loadUnaligned(fromByteOffset:8,as:UInt32.self))
            let n=Int(bytes.loadUnaligned(fromByteOffset:12,as:UInt32.self))
            guard (32000...192000).contains(hz),n>0,data.count==16+n*4,when.isFinite else{return false}
            if hz != rate || abs(when-expected)>0.003 {
                position=0
                filled=0
                converter.reset()
                rate=hz
            }
            expected=when+Double(n)/Double(rate)
            func sample(_ i:Int,_ c:Int)->Float {
                if i<0 {return c==0 ? previous.0:previous.1}
                return Float(bytes.loadUnaligned(fromByteOffset:16+4*i+2*c,as:Int16.self))/32768
            }
            let dst=input.floatChannelData!
            while position<Double(n-1) {
                if filled==0 {stamp=when+position/Double(rate)}
                let j=Int(floor(position)),f=Float(position-Double(j))
                for c in 0..<2 {dst[c][filled]=sample(j,c)*(1-f)+sample(j+1,c)*f}
                position+=Double(rate)/48000
                filled+=1
                if filled==960 {
                    filled=0
                    guard let frame=encode() else{return false}
                    emit(frame)
                }
            }
            previous=(sample(n-1,0),sample(n-1,1))
            position-=Double(n)
            return true
        }
    }

    private func encode() -> Data? {
        var supplied=false, error:NSError?
        packet.byteLength=0
        packet.packetCount=0
        let status=converter.convert(to:packet,error:&error){ [input] size,state in
            guard !supplied,size==960 else{state.pointee = .noDataNow;return nil}
            supplied=true
            state.pointee = .haveData
            return input
        }
        guard status == .haveData,packet.packetCount==1,packet.byteLength>0 else{return nil}
        var result=Data()
        result.put(stamp-Double(converter.primeInfo.leadingFrames)/48000)
        result.append(packet.data.assumingMemoryBound(to:UInt8.self),count:Int(packet.byteLength))
        return result
    }
}

// Called only on the serial transport queue, outside the audio callback.
// Closing a web room invalidates all in-flight sends, receives and timeouts.
final class WebHost {
    static let site="https://pairtone-listen.vercel.app"
    static let endpoint=URL(string:"wss://pairtone-live.pairtone-live.workers.dev/host")!
    var changed:(String,Int,Bool,String)->Void={_,_,_,_ in}
    private var socket:URLSessionWebSocketTask?
    private var encoder:WebEncoder?
    private var timer:DispatchSourceTimer?
    private var last=0.0
    private var pending=0
    private var listeners=0
    private var active=false
    private var gain=0.0
    var open:Bool {socket != nil}

    func connect(url:URL=WebHost.endpoint) {
        guard !open else{return}
        let task=URLSession.shared.webSocketTask(with:url)
        task.maximumMessageSize=2048
        socket=task
        last=nowSeconds()
        task.resume()
        receive(task)
        let heartbeat=DispatchSource.makeTimerSource(queue:transport)
        heartbeat.schedule(deadline:.now()+4,repeating:4)
        heartbeat.setEventHandler{ [weak self,weak task] in
            guard let self,let task,self.socket===task else{return}
            if nowSeconds()-self.last>13 {self.finish("Web connection lost. Create a new room.");return}
            self.send(["type":"keep"])
        }
        timer=heartbeat
        heartbeat.resume()
    }

    func finish(_ error:String="") {
        timer?.cancel()
        timer=nil
        socket?.cancel(with:.normalClosure,reason:nil)
        socket=nil
        encoder=nil
        pending=0
        listeners=0
        active=false
        changed("",0,false,error)
    }

    private func write(_ msg:URLSessionWebSocketTask.Message) {
        guard let task=socket else{return}
        guard pending<80 else{finish("Upload stalled. Create a new web room.");return}
        pending+=1
        task.send(msg){[weak self,weak task] error in
            transport.async{[weak self,weak task] in
                guard let self,let task,self.socket===task else{return}
                self.pending-=1
                if error != nil {self.finish("Web connection lost. Create a new room.")}
            }
        }
    }
    private func send(_ msg:[String:Any]) {
        guard let data=try? JSONSerialization.data(withJSONObject:msg) else{return}
        write(.string(String(decoding:data,as:UTF8.self)))
    }
    func lock(_ locked:Bool) {send(["type":"lock","locked":locked])}
    func route(_ live:Bool,_ level:Double) {
        guard open else{return}
        if live && !active {
            encoder=WebEncoder()
            guard encoder != nil else{finish("Couldn’t start stereo encoding.");return}
        }
        if !live {encoder=nil}
        active=live
        gain=level
        send(["type":"state","live":live,"gain":gain])
    }
    func audio(_ data:Data) {
        guard let encoder,active,listeners>0 else{return}
        if !encoder.push(data,emit:{frame in
            if pending<16 && frame.number()>nowSeconds()+0.04 {write(.data(frame))}
        }) {finish("Web audio encoding stopped. Create a new room.")}
    }

    private func receive(_ task:URLSessionWebSocketTask) {
        task.receive{ [weak self,weak task] result in
            let received=nowSeconds()
            transport.async{ [weak self,weak task] in
                guard let self,let task,self.socket===task else{return}
                guard case .success(.string(let text))=result,
                      let msg=try? JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any] else{
                    self.finish("Web room unavailable. Check the internet connection and try again.")
                    return
                }
                self.last=received
                if msg["type"] as? String=="ping",let id=msg["id"] as? Int,let a=msg["a"] as? Double {
                    self.send(["type":"pong","id":id,"a":a,"b":received,"c":nowSeconds()])
                } else if msg["type"] as? String=="room",let code=msg["code"] as? String,
                          code.count==6,PairCode.clean(code)==code,let count=msg["count"] as? Int,
                          let locked=msg["locked"] as? Bool,(0...32).contains(count) {
                    self.listeners=count
                    self.changed(code,count,locked,"")
                }
                self.receive(task)
            }
        }
    }
}
