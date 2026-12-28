import Foundation
import Network

// Exercise real TLS connections over loopback without touching any speakers.
final class TestSpeaker:Speaker {
    var opened=false
    var frames=0
    var gain:Float=0
    var gotSilence=false
    var received:()->Void={}
    func openSpeaker()->String? {opened=true;return nil}
    func closeSpeaker(){opened=false}
    func setGain(_ value:Float){gain=value}
    func running()->Bool {true}
    func enqueue(_ data:Data,shift seconds:Double)->Bool {
        precondition(opened && data.count==1040 && abs(seconds-0.020)<0.015)
        if gain==0 {
            precondition(data.dropFirst(16).allSatisfy{$0==0})
            gotSilence=true
        }else{
            precondition(abs(gain-0.35)<0.001 && data.last==9)
        }
        frames+=1
        received()
        return true
    }
}

@main struct LinkTests {
    static let hub=SenderHub(),output=TestSpeaker(),feed=PTFeed()
    static let receiver=Receiver(output),secret=PairCode.random()
    static var room=Room(id:UUID(),name:"Loopback",trim:20)
    static var rejected=false
    static var port:NWEndpoint.Port!
    static func connect(_ code:String){
        hub.add(room,NWConnection(host:"127.0.0.1",port:port,using:parameters(code,localTest:true)))
    }
    static func send(){
        var audio=Data()
        audio.put(nowSeconds()+0.24)
        audio.append(contentsOf:[128,187,0,0,0,1,0,0])
        audio.append(Data(repeating:9,count:1024))
        hub.broadcast(audio)
    }
    static func testListener(){
        let model=ReceiverModel()
        precondition(!model.active && model.code.isEmpty)
        model.start(localTest:true)
        let first=model.code
        precondition(first.count==16 && model.active)
        model.start(localTest:true)
        precondition(model.code==first)
        model.stop()
        precondition(!model.active && model.code.isEmpty)
        model.start(localTest:true)
        precondition(model.code != first)
        model.onChange={ [model] in
            guard model.state == .ready else{return}
            model.onChange={}
            model.stop()
            precondition(!model.active && model.code.isEmpty)
            print("PASS: start, stop, restart, fresh code and cleanup in the unified app.")
            exit(0)
        }
    }
    static func main(){
        var clock=ClockFit()
        for i in 0..<60 {
            let t=Double(i)
            let lag=i%4==0 ? 0.1:0.002
            clock.add(t,t+58+lag,t+58.001+lag,t+0.003+lag)
        }
        precondition(abs(clock.shift!+58)<0.000001)
        precondition(PairCode.clean(PairCode.display(secret).lowercased())==secret)
        receiver.listening={value in port=value; connect(String(repeating:"1",count:16))}
        hub.left={_,_ in
            if !rejected {
                rejected=true
                precondition(!output.opened)
                transport.asyncAfter(deadline:.now()+0.2){connect(secret)}
            }
        }
        hub.joined={_ in
            precondition(rejected && !output.opened)
            room.ready=true
            hub.route(feed,gain:0.5)
            for _ in 0..<12 {send()}
        }
        output.received={
            if output.frames==12 {
                room.muted=true
                hub.update(room)
                send()
            }else if output.frames==13 {
                precondition(output.gotSilence)
                hub.route(nil,gain:0)
            }
        }
        receiver.status={title,_ in
            if title == .paired && output.frames==13 {
                precondition(!output.opened)
                hub.finish()
                receiver.stop()
                print("PASS: wrong code rejected, TLS pairing, clock probes, stereo frames, gain, mute and stop.")
                DispatchQueue.main.async {testListener()}
            }
        }
        transport.async {receiver.start("Test",secret,localTest:true)}
        DispatchQueue.main.asyncAfter(deadline:.now()+15){fatalError("Loopback timeout")}
        dispatchMain()
    }
}
