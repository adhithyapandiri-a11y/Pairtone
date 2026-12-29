import Foundation
import Network

final class TestSpeaker:Speaker {
    var opened=false
    var gain:Float=0
    var frames=[Int]()
    func openSpeaker()->String? {opened=true;return nil}
    func closeSpeaker(){opened=false}
    func setGain(_ value:Float){gain=value}
    func running()->Bool {true}
    func enqueue(_ data:Data,shift seconds:Double)->Bool {
        precondition(opened && abs(seconds-0.020)<0.015)
        let peak=data.withUnsafeBytes{raw in
            (0..<((data.count-16)/4)).map{Int(raw.loadUnaligned(fromByteOffset:16+4*$0,as:Int16.self))}.max()!
        }
        frames.append(peak)
        return true
    }
}
final class SimCapture:GuestCapture {
    let feed=PTFeed()
    func begin()->String? {nil}
    func stop(){}
    func healthy()->Bool {true}
}

@main struct LinkTests {
    static let hub=SenderHub(),feed=PTFeed(),secret=PairCode.random()
    static var guests=[Receiver](),speakers=[TestSpeaker](),captures=[SimCapture]()
    static var admitted=[Room]()
    static var grants=Set<Int>(),started=Set<Int>(),sources=Set<UUID>()
    static var port:NWEndpoint.Port!
    static var rejected=false, locked=false
    static var wrong=Receiver(TestSpeaker())
    static func socket()->NWConnection {
        NWConnection(host:"127.0.0.1",port:port,using:parameters(localTest:true))
    }
    static func wait(_ check:@escaping ()->Bool,_ then:@escaping ()->Void){
        if check(){then();return}
        transport.asyncAfter(deadline:.now()+0.01){wait(check,then)}
    }
    static func addGuest(){
        let idx=guests.count,output=TestSpeaker(),capture=SimCapture()
        let guest=Receiver(output,makeSource:{capture})
        speakers.append(output);guests.append(guest);captures.append(capture)
        guest.permission={allowed,on,_,_ in
            if allowed {grants.insert(idx)}else{grants.remove(idx)}
            if on {started.insert(idx)}else{started.remove(idx)}
        }
        guest.join(socket(),code:secret)
    }
    static func frames(_ target:Int){
        var frame=Data()
        frame.put(nowSeconds()+0.24)
        frame.append(contentsOf:[128,187,0,0,0,1,0,0])
        frame.append(Data(repeating:9,count:1024))
        hub.broadcast(frame,target:target)
    }
    static func groupTest(){
        precondition(speakers.allSatisfy{!$0.opened})
        hub.route(feed,gain:0.5)
        for i in admitted.indices {
            admitted[i].ready=true
            admitted[i].trim=20
            hub.update(admitted[i])
        }
        hub.setSlots(admitted.map{$0.id})
        for slot in 0...4 {frames(slot)}
        wait({speakers.allSatisfy{$0.frames.count==5}}){
            for (i,output) in speakers.enumerated(){
                precondition(abs(output.gain-0.35)<0.001)
                for slot in 0...4 {precondition(output.frames[slot]==(slot==0 || slot==i+1 ? 2313:0))}
            }
            hub.setSlots([])
            admitted[2].muted=true
            hub.update(admitted[2])
            frames(0)
            wait({speakers.allSatisfy{$0.frames.count==6}}){
                precondition(speakers[2].gain==0 && speakers[2].frames.last==0)
                print("PASS: four encrypted guests, host admission, per-output mute, gain, clock fit and isolated calibration slots.")
                mixTest()
            }
        }
    }
    static func mixTest(){
        guests[3].contribute(true)
        precondition(started.isEmpty && sources.isEmpty)
        for i in 0...1 {
            admitted[i].allowed=true
            hub.update(admitted[i])
        }
        wait({grants==[0,1]}){
            precondition(started.isEmpty && sources.isEmpty)
            guests.forEach{$0.contribute(true)}
            wait({sources.count==2 && started==[0,1]}){
                let when=nowSeconds()+0.24
                for capture in captures {capture.feed.injectTone(when)}
                wait({feed.queuedGuests()==2}){
                    feed.renderTestMix(when-0.1)
                    wait({speakers.allSatisfy{$0.frames.count==7}}){
                        for i in [0,1,3] {
                            let sample=speakers[i].frames.last!
                            precondition((16000...16700).contains(sample),"mix peak: \(sample)")
                        }
                        precondition(speakers[2].frames.last==0)
                        print("PASS: two guest captures plus host rendered through a single room mix, including both contributors.")
                        admitted[0].allowed=false
                        hub.update(admitted[0])
                        wait({started==[1] && sources.count==1}){
                            guests[0].contribute(true)
                            precondition(started==[1])
                            feed.renderTestMix(when-0.089)
                            wait({speakers.allSatisfy{$0.frames.count==8}}){
                                precondition((9400...10000).contains(speakers[3].frames.last!))
                                guests[1].contribute(false)
                                wait({sources.isEmpty}){
                                    hub.route(nil,gain:0)
                                    wait({speakers.allSatisfy{!$0.opened} && grants.isEmpty}){
                                        hub.finish()
                                        guests.forEach{$0.stop()}
                                        print("PASS: listen-only enforcement, opt-in, revocation clears queued samples, guest stop and host pause.")
                                        lockout()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    static func lockout(){
        var count=0
        hub.invitation={_,why in if why.contains("Three"){locked=true}}
        hub.listening={port=$0;badCode()}
        wrong.status={state,_ in
            if state == .stopped {count+=1;if count<3 {transport.asyncAfter(deadline:.now()+0.04){badCode()}}}
        }
        hub.invite("Test",code:secret,localTest:true)
        wait({locked}){
            hub.finish()
            print("PASS: invitation closes after three incorrect codes.")
            exit(0)
        }
    }
    static func badCode(){wrong.join(socket(),code:secret=="0000" ? "0001":"0000")}
    static func webPackets() {
        for rate in [44100,48000,96000] {
            let encoder=WebEncoder()!
            var count=0
            for i in 0..<200 {
                var block=Data()
                block.put(100+Double(i)*512/Double(rate))
                var hz=UInt32(rate),n=UInt32(512)
                withUnsafeBytes(of:&hz){block.append(contentsOf:$0)}
                withUnsafeBytes(of:&n){block.append(contentsOf:$0)}
                block.append(Data(repeating:10,count:2048))
                precondition(encoder.push(block){frame in
                    precondition((9...1284).contains(frame.count))
                    let expected=100-312.0/48000+Double(count)*0.020
                    precondition(abs(frame.number()-expected)<0.00001)
                    count+=1
                })
            }
            precondition(count==Int(200*512*50/rate))
        }
        print("PASS: browser Opus packet timing including encoder delay at 44.1, 48 and 96 kHz.")
    }
    static func main(){
        webPackets()
        precondition(GroupResult.trims([4.3,-18.7],expected:2)==[-4,19])
        precondition(GroupResult.trims([151],expected:1)==nil)
        precondition(!GroupResult.verified([0,7],expected:2))
        precondition(!GroupResult.verified([1.2],expected:2))
        precondition(!GroupResult.verified([1.2,-5.8],expected:2))
        precondition(GroupResult.verified([1.2,-4.7],expected:2))
        precondition(RoomListing.host("Older receiver")==nil)
        precondition(RoomListing.host(RoomListing.advertise("Studio"))=="Studio")
        precondition(RoomListing.advertise(String(repeating:"🍏",count:40)).utf8.count<=63)
        print("PASS: versioned room names, legacy receiver filtering and Bonjour length limits.")
        let group=Rooms(),browser=ReceiverModel()
        var first=Room(id:UUID(),name:"A",ready:true,trim:42)
        let second=Room(id:UUID(),name:"B",ready:true,trim:35)
        precondition(!PairCode.valid(PairCode.clean("12345")))
        let a=Destination(name:"A",address:.hostPort(host:"localhost",port:1234))
        let b=Destination(name:"B",address:.hostPort(host:"localhost",port:1235))
        browser.found=[b]
        browser.code="0123"
        browser.found=[a,b]
        precondition(browser.selection?.name=="B" && browser.code=="0123")
        browser.found=[a]
        precondition(browser.selection?.name=="A" && browser.code.isEmpty)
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
        let beforeBurst=clock.shift!
        for i in 60..<69 {
            let t=Double(i)
            clock.add(t,t+58.080,t+58.081,t+0.082)
        }
        precondition(abs(clock.shift!-beforeBurst)<0.001)
        print("PASS: queueing bursts cannot jump an established clock offset.")
        precondition(PairCode.valid(secret) && PairCode.valid("0007") && !PairCode.valid("12345"))
        precondition(PairCode.clean("0-0a09")=="0009" && !PairCode.valid("１２３４"))
        transport.async {
            wrong.status={state,_ in
                guard state == .stopped,!rejected else{return}
                rejected=true
                precondition(admitted.isEmpty)
                print("PASS: incorrect host code rejected before admission.")
                transport.asyncAfter(deadline:.now()+0.05){addGuest()}
            }
            hub.sharing={id,on in if on {sources.insert(id)}else{sources.remove(id)}}
            hub.joined={room in
                precondition(rejected && !room.ready && !room.allowed)
                admitted.append(room)
                if admitted.count<4 {addGuest()}else{transport.async{groupTest()}}
            }
            hub.listening={port=$0;badCode()}
            hub.invite("Test",code:secret,localTest:true)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+18){fatalError("Loopback timeout")}
        dispatchMain()
    }
}
