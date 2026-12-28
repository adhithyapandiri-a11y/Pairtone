import Foundation
import Network
import Combine

enum ListenState:String {
    case offline="Offline", starting="Starting…", ready="Ready to pair", pairing="Pairing"
    case paired="Paired", playing="Receiving", stopped="Stopped"
    var active:Bool {self != .offline && self != .stopped}
}

protocol Speaker:AnyObject {
    func openSpeaker()->String?
    func closeSpeaker()
    func setGain(_ gain:Float)
    func enqueue(_ block:Data,shift seconds:Double)->Bool
    func running()->Bool
}
extension PTOutput:Speaker {}

// The receiver initiates clock probes. A stream starts only after a
// successful handshake, clock fit, and explicit Start sharing on the sender.
final class Receiver {
    private let speaker:Speaker
    private var listener:NWListener?
    private var attempts=0
    private var expiry:DispatchWorkItem?
    private var link:Link?
    private var probe:DispatchSourceTimer?
    private var fit=ClockFit()
    private var playing=false
    private var trim=0.0
    private var lastAudio=0.0
    private var failures=0
    private var paired=false
    private var lastCheck=0.0
    private var lastProbe=0.0
    var status:(ListenState,String)->Void={_,_ in}
    var listening:(NWEndpoint.Port)->Void={_ in}
    init(_ output:Speaker=PTOutput()){speaker=output}
    func start(_ name:String,_ code:String,localTest:Bool=false) {
        stop()
        do {
            let server=try NWListener(using:parameters(localTest:localTest))
            listener=server
            attempts=0
            let timeout=DispatchWorkItem{ [weak self,weak server] in
                guard let self,let server,self.listener===server,!self.paired else{return}
                self.stop()
                self.status(.stopped,"Code expired. Start again for a fresh code.")
            }
            expiry=timeout
            transport.asyncAfter(deadline:.now()+120,execute:timeout)
            if !localTest {server.service=NWListener.Service(name:name,type:service)}
            server.stateUpdateHandler={ [weak self,weak server] state in
                guard let self,let server,self.listener===server else{return}
                switch state {
                case .ready:
                    if let port=server.port {self.listening(port)}
                    self.status(.ready,"On the other Mac, choose Send and enter this code.")
                case .waiting:
                    self.status(.starting,"Waiting for Wi-Fi or Local Network access…")
                case .failed:
                    self.stop()
                    self.status(.stopped,"Check Wi-Fi and Local Network access, then try again.")
                default:break
                }
            }
            server.newConnectionHandler={ [weak self,weak server] socket in
                guard let self,let server,self.listener===server,self.link==nil else{socket.cancel();return}
                self.accept(Link(socket,code:code,sender:false))
            }
            server.start(queue:transport)
        } catch {status(.stopped,"Couldn’t start the receiver. Check Local Network access.")}
    }
    private func accept(_ peer:Link){
        link=peer
        peer.opened={ [weak self] in
            guard let self else{return}
            self.paired=true
            // The accepted connection is independent. Retire the one-use
            // Bonjour listing before another sender can select this Mac.
            self.listener?.cancel()
            self.listener=nil
            self.expiry?.cancel()
            self.status(.pairing,"Measuring Wi-Fi timing…")
            let t=DispatchSource.makeTimerSource(queue:transport)
            self.probe=t
            t.schedule(deadline:.now(),repeating:.milliseconds(100),leeway:.milliseconds(2))
            t.setEventHandler{[weak self] in self?.tick()}
            t.resume()
        }
        peer.message={ [weak self] kind,data in self?.receive(kind,data)}
        peer.closed={ [weak self] why in
            guard let self else{return}
            self.link=nil
            if self.paired {
                self.stop()
                self.status(.stopped,why+" Start again for a new code.")
            }else{
                self.attempts+=1
                if self.attempts>=3 {
                    self.stop()
                    self.status(.stopped,"Three failed attempts. Start again for a new code.")
                }else{self.status(.ready,"Pairing failed. Check the code and try again.")}
            }
        }
        peer.start()
    }
    private func tick(){
        let now=nowSeconds()
        if now-lastProbe>(fit.shift==nil ? 0.05:0.48) {
            lastProbe=now
            var ping=Data()
            ping.put(now)
            link?.send(.ping,ping)
        }
        if playing && now-lastCheck>1 {
            lastCheck=now
            if !speaker.running(){link?.end("Built-in speaker changed.");return}
            if now-lastAudio>3 {link?.end("Audio stalled.");return}
            status(.playing,String(format:"Built-in speakers  ·  %.1f ms network round trip",fit.roundTrip*1000))
        }
    }
    private func receive(_ kind:Kind,_ data:Data){
        switch kind {
        case .pong where data.count==24:
            let initial=fit.shift==nil
            fit.add(data.number(),data.number(1),data.number(2),nowSeconds())
            if initial && fit.shift != nil {link?.send(.ready)}
        case .paused:
            if playing {speaker.closeSpeaker()}
            playing=false
            status(.paired,"Waiting for the sending Mac to start sharing.")
        case .format where data.count==16 && fit.shift != nil:
            let gain=data.number()
            trim=data.number(1)
            guard (0...1).contains(gain),(-0.15...0.15).contains(trim) else{link?.end("Invalid levels.");return}
            if !playing {
                if let error=speaker.openSpeaker(){link?.end(error);return}
                lastCheck=nowSeconds()
                lastAudio=lastCheck
                playing=true
                failures=0
                status(.playing,"Buffering stereo audio…")
            }
            speaker.setGain(Float(gain))
        case .audio where playing && data.count>=20:
            guard let shift=fit.shift else{return}
            let now=nowSeconds(),when=data.number()+shift+trim
            if when>now+1.5 || !when.isFinite {link?.end("Invalid playback time.");return}
            if when>now-0.05 && speaker.enqueue(data,shift:shift+trim){
                lastAudio=now
                failures=0
            }else{
                failures+=1
                if failures>100 {link?.end("Wi-Fi is too slow.")}
            }
        default:link?.end("Incompatible sender.")
        }
    }
    func stop(){
        expiry?.cancel()
        expiry=nil
        listener?.cancel()
        listener=nil
        probe?.cancel()
        probe=nil
        link?.closed={_ in}
        link?.end()
        link=nil
        speaker.closeSpeaker()
        playing=false
        paired=false
        lastProbe=0
        fit=ClockFit()
    }
}

// The panel may be hidden while listening. Only Stop, sleep, disconnect
// or quitting the app should release the speaker and invalidate the code.
final class ReceiverModel:ObservableObject {
    @Published private(set) var state=ListenState.offline
    @Published private(set) var detail="Play audio from another Mac on this Mac’s built-in speakers."
    @Published private(set) var code=""
    let name:String = {
        let host=Host.current().localizedName ?? "Mac"
        var result=""
        for character in host.prefix(30) {
            if result.utf8.count+String(character).utf8.count>55 {break}
            result.append(character)
        }
        return result.isEmpty ? "Pairtone Mac" : result
    }()
    private let receiver=Receiver()
    private var activity:NSObjectProtocol?
    private var session=UUID()
    var onChange:()->Void={}
    var active:Bool {state.active}

    func start(localTest:Bool=false){
        guard !active else{return}
        state = .starting
        detail="Allow local network access if macOS asks."
        session=UUID()
        code=PairCode.random()
        activity=ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,
                                                        reason:"Receive stereo playback")
        onChange()
        transport.async{[weak self,receiver,name,code,session] in
            receiver.status={ [weak self] state,detail in
                DispatchQueue.main.async {
                    // Ignore queued updates from a previous session after a restart.
                    guard let self,self.active,self.session==session else{return}
                    self.state=state
                    self.detail=detail
                    if !state.active {self.release()}
                    self.onChange()
                }
            }
            receiver.start(name,code,localTest:localTest)
        }
    }
    private func release(){
        if let activity {ProcessInfo.processInfo.endActivity(activity)}
        activity=nil
        code=""
    }
    func stop(){
        guard active else{return}
        transport.sync{[receiver] in receiver.stop();receiver.status={_,_ in}}
        state = .stopped
        detail="Start again to get a new pairing code."
        release()
        onChange()
    }
}
