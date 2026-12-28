import Foundation
import Network

// Exercise encrypted connections over loopback without touching any speakers.
final class TestSpeaker:Speaker {
    var opened=false
    var frames=0
    var gain:Float=0
    var gotSilence=false
    var isolated=false
    var slot=0
    var received:()->Void={}
    func openSpeaker()->String? {opened=true;return nil}
    func closeSpeaker(){opened=false}
    func setGain(_ value:Float){gain=value}
    func running()->Bool {true}
    func enqueue(_ data:Data,shift seconds:Double)->Bool {
        precondition(opened && data.count==1040 && abs(seconds-0.020)<0.015)
        if slot>0 {
            // All four connections receive normal audio. During calibration,
            // exactly one gets each tone and the others receive silence.
            let audible=frames==0 || frames==slot
            let expected:UInt8=audible ? 9 : 0
            precondition(data.dropFirst(16).allSatisfy{$0==expected})
        }else if frames==0 {
            precondition(gain>0 && data.dropFirst(16).allSatisfy{$0==0})
            isolated=true
        }else if gain==0 {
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
        hub.add(room,NWConnection(host:"127.0.0.1",port:port,using:parameters(localTest:true)),code:code)
    }
    static func send(_ target:Int=0){
        var audio=Data()
        audio.put(nowSeconds()+0.24)
        audio.append(contentsOf:[128,187,0,0,0,1,0,0])
        audio.append(Data(repeating:9,count:1024))
        hub.broadcast(audio,target:target)
    }
    static var simulators:[Receiver]=[]
    static func testFour(){
        let rooms=(1...4).map{Room(id:UUID(),name:"Test "+String($0),trim:20)}
        var joined=0,finished=0
        hub.joined={_ in
            joined+=1
            if joined==4 {
                hub.setSlots(rooms.map{$0.id})
                hub.route(feed,gain:0.5)
                for target in 0...4 {send(target)}
            }
        }
        for (i,room) in rooms.enumerated(){
            let sink=TestSpeaker()
            sink.slot=i+1
            let receiver=Receiver(sink),pin=PairCode.random()
            simulators.append(receiver)
            receiver.listening={port in
                let socket=NWConnection(host:"127.0.0.1",port:port,using:parameters(localTest:true))
                hub.add(room,socket,code:pin)
            }
            sink.received={ [weak sink] in
                guard sink?.frames==5 else{return}
                finished+=1
                if finished==4 {
                    hub.finish()
                    simulators.forEach{$0.stop()}
                    simulators=[]
                    print("PASS: four concurrent encrypted receivers, broadcast and individual calibration slots.")
                    DispatchQueue.main.async {testListener()}
                }
            }
            receiver.start(room.name,pin,localTest:true)
        }
    }
    static func testListener(){
        let model=ReceiverModel()
        precondition(!model.active && model.code.isEmpty)
        model.start(localTest:true)
        let first=model.code
        precondition(PairCode.valid(first) && model.active)
        model.start(localTest:true)
        precondition(model.code==first)
        model.stop()
        precondition(!model.active && model.code.isEmpty)
        model.start(localTest:true)
        precondition(PairCode.valid(model.code))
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
        precondition(GroupResult.trims([4.3,-18.7],expected:2)==[-4,19])
        precondition(GroupResult.trims([151],expected:1)==nil)
        precondition(!GroupResult.verified([0,7],expected:2))
        precondition(!GroupResult.verified([1.2],expected:2))
        precondition(!GroupResult.verified([1.2,-5.8],expected:2))
        precondition(GroupResult.verified([1.2,-4.7],expected:2))
        let group=Rooms()
        var first=Room(id:UUID(),name:"A",ready:true,trim:42)
        let second=Room(id:UUID(),name:"B",ready:true,trim:35)
        precondition(!PairCode.valid(PairCode.clean("12345")))
        let a=Destination(name:"A",address:.hostPort(host:"localhost",port:1234))
        let b=Destination(name:"B",address:.hostPort(host:"localhost",port:1235))
        group.found=[b]
        group.code="0123"
        group.found=[a,b]
        precondition(group.selection?.name=="B" && group.code=="0123")
        group.found=[a]
        precondition(group.selection?.name=="A" && group.code.isEmpty)
        group.members=[first,Room(id:UUID(),name:"pending")]
        precondition(group.available && !group.readyToShare)
        group.members=[first,second]
        precondition(group.readyToShare)
        print("PASS: discovery changes, code length and pending group guard.")
        group.share(PTFeed(),Mix())
        group.beginCheck()
        precondition(group.members.map{$0.trim}==[0,0])
        precondition(group.applyCheck([-13.2,8.3]))
        precondition(group.members.map{$0.trim}==[13,-8])
        group.finishCheck(nil)
        precondition(group.members.map{$0.trim}==[42,35])
        group.beginCheck()
        precondition(group.applyCheck([13,-9]))
        group.finishCheck([0.5,-1.2])
        precondition(group.members.map{$0.trim}==[-13,9])
        first=group.members[0]
        precondition(first.checkedGap==0.5)
        first.trim=5
        group.update(first)
        precondition(group.members[0].checkedGap==nil)
        group.finish()
        print("PASS: group spread, correction direction, rollback and manual trim.")
        var clock=ClockFit()
        for i in 0..<60 {
            let t=Double(i)
            let lag=i%4==0 ? 0.1:0.002
            clock.add(t,t+58+lag,t+58.001+lag,t+0.003+lag)
        }
        precondition(abs(clock.shift!+58)<0.000001)
        precondition(PairCode.valid(secret) && PairCode.valid("0007") && !PairCode.valid("12345"))
        precondition(PairCode.clean("0-0a09")=="0009" && !PairCode.valid("１２３４"))
        receiver.listening={value in port=value; connect(secret=="0000" ? "0001":"0000")}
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
            hub.setSlots([room.id,UUID()])
            send(2)
            for _ in 0..<11 {send(1)}
        }
        output.received={
            if output.frames==12 {
                room.muted=true
                hub.update(room)
                send()
            }else if output.frames==13 {
                precondition(output.gotSilence && output.isolated)
                hub.route(nil,gain:0)
            }
        }
        receiver.status={title,_ in
            if title == .paired && output.frames==13 {
                precondition(!output.opened)
                hub.finish()
                receiver.stop()
                print("PASS: wrong code rejected, four-digit pairing, clock probes, stereo frames, gain, mute and stop.")
                transport.async {testFour()}
            }
        }
        transport.async {receiver.start("Test",secret,localTest:true)}
        DispatchQueue.main.asyncAfter(deadline:.now()+15){fatalError("Loopback timeout")}
        dispatchMain()
    }
}
