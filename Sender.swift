import Foundation
import Network
import Combine

struct Room: Identifiable {
    let id:UUID
    let name:String
    var ready=false
    var level=70
    var muted=false
    var trim=0
    var checkedGap:Double?
    var allowed=false
    var contributing=false
    var levelGain:Double {muted ? 0 : Double(level)/100}
}

final class SenderHub {
    private final class Peer {
        let link:Link
        let slot:Int
        var room:Room
        var identified=false
        var granted=false
        init(_ link:Link,_ slot:Int){
            self.link=link
            self.slot=slot
            room=Room(id:UUID(),name:"Guest")
        }
    }
    let web=WebHost()
    private var peers:[UUID:Peer]=[:]
    private var server:NWListener?
    private var attempts=0
    private var slots:[UUID]=[]
    private var feed:PTFeed?
    private var timer:DispatchSourceTimer?
    private var master=0.0
    var joined:(Room)->Void={_ in}
    var left:(UUID,String)->Void={_,_ in}
    var sharing:(UUID,Bool)->Void={_,_ in}
    var invitation:(String,String)->Void={_,_ in}
    var listening:(NWEndpoint.Port)->Void={_ in}
    func invite(_ name:String,code:String,localTest:Bool=false){
        closeInvite()
        guard PairCode.valid(code),peers.count<4,slots.isEmpty else{return}
        do {
            let listener=try NWListener(using:parameters(localTest:localTest))
            server=listener
            attempts=0
            if !localTest {listener.service=NWListener.Service(name:RoomListing.advertise(name),type:service)}
            listener.stateUpdateHandler={ [weak self,weak listener] state in
                guard let self,let listener,self.server===listener else{return}
                switch state {
                case .ready:
                    self.invitation(code,"")
                    if let port=listener.port {self.listening(port)}
                case .waiting:self.invitation("","Waiting for Wi-Fi or Local Network access…")
                case .failed:self.closeInvite("Check Wi-Fi and allow Pairtone in Privacy & Security → Local Network. Then create the room again.")
                default:break
                }
            }
            listener.newConnectionHandler={ [weak self,weak listener] socket in
                guard let self,let listener,self.server===listener,self.slots.isEmpty,
                      self.peers.count<4,self.attempts+self.pending<3 else{socket.cancel();return}
                self.accept(socket,code:code)
            }
            listener.start(queue:transport)
            transport.asyncAfter(deadline:.now()+120){ [weak self,weak listener] in
                guard let self,let listener,self.server===listener else{return}
                self.closeInvite("Code expired. Create a new code to invite more Macs.")
            }
        }catch{invitation("","Couldn’t start the room. Check Local Network access.")}
    }
    private var pending:Int {peers.values.filter{!$0.identified}.count}
    func closeInvite(_ message:String=""){
        server?.cancel()
        server=nil
        for peer in Array(peers.values) where !peer.identified {peer.link.end()}
        invitation("",message)
    }
    func setSlots(_ ids:[UUID]) {
        slots=ids
        if !ids.isEmpty {closeInvite()}
        for peer in Array(peers.values){settings(peer)}
    }
    private func accept(_ socket:NWConnection,code:String){
        guard let slot=(0..<4).first(where:{n in !peers.values.contains{$0.slot==n}}) else{socket.cancel();return}
        let link=Link(socket,code:code,sender:true)
        let peer=Peer(link,slot),id=peer.room.id
        peers[id]=peer
        link.closed={ [weak self] reason in
            guard let self,let old=self.peers.removeValue(forKey:id) else{return}
            self.feed?.clearGuest(old.slot)
            if old.identified {self.left(id,reason)}
            else if self.server != nil {
                self.attempts+=1
                if self.attempts>=3 {self.closeInvite("Three pairing failures. Generate a new code.")}
            }
        }
        link.message={ [weak self,weak peer] kind,data in
            guard let self,let peer else{return}
            switch kind {
            case .ping where data.count==8:
                var pong=data
                pong.put(nowSeconds())
                pong.put(nowSeconds())
                peer.link.send(.pong,pong)
            case .ready where !peer.identified && (1...55).contains(data.count):
                guard let name=String(data:data,encoding:.utf8),
                      name.rangeOfCharacter(from:.controlCharacters)==nil else{peer.link.end();return}
                peer.identified=true
                peer.room=Room(id:id,name:name)
                peer.link.send(.pending)
                self.joined(peer.room)
                if self.peers.count==4 && self.pending==0 {self.closeInvite()}
            case .contributing where data.count==1:
                guard peer.granted else{return}
                self.setContributing(peer,data.first==1)
            case .upstream where data.count>=20:
                // Identity and permissions come from this authenticated connection.
                // Drop late packets after revocation, including already queued data.
                guard let feed=self.feed,peer.granted,peer.room.contributing,self.slots.isEmpty else{return}
                let delay=data.number()-nowSeconds()
                guard delay.isFinite,delay<0.8 else{peer.link.end("Invalid guest timing.");return}
                if delay > -0.05 {_=feed.mixGuest(data,slot:peer.slot,shift:0)}
            default:peer.link.end("Incompatible guest.")
            }
        }
        link.start()
        transport.asyncAfter(deadline:.now()+12){[weak peer] in
            if let peer,!peer.identified {peer.link.end("Pairing timed out.")}
        }
    }
    func remove(_ id:UUID){peers[id]?.link.end("")}
    func update(_ room:Room){
        guard let peer=peers[room.id],peer.identified else{return}
        let active=peer.room.contributing
        peer.room=room
        peer.room.contributing=active
        settings(peer)
    }
    private func setContributing(_ peer:Peer,_ active:Bool){
        if peer.room.contributing==active {return}
        feed?.clearGuest(peer.slot)
        peer.room.contributing=active
        sharing(peer.room.id,active)
    }
    private func settings(_ peer:Peer){
        guard peer.room.ready else{return}
        let grant=feed != nil && slots.isEmpty && peer.room.allowed
        if grant != peer.granted {
            peer.granted=grant
            if !grant {setContributing(peer,false)}
            peer.link.send(.permission,Data([grant ? 1:0]))
        }
        if feed==nil {peer.link.send(.paused);return}
        var data=Data()
        data.put(master*peer.room.levelGain)
        data.put(Double(peer.room.trim)/1000)
        peer.link.send(.format,data)
    }
    func route(_ next:PTFeed?,gain:Double){
        master=gain
        if next !== feed {
            timer?.cancel()
            timer=nil
            feed?.setSharing(false)
            for p in Array(peers.values) {setContributing(p,false)}
            feed=next
            if let next {
                next.setInternet(web.open)
                next.prepareRoom()
                next.setSilent(gain==0)
                next.setSharing(true)
                let t=DispatchSource.makeTimerSource(queue:transport)
                t.schedule(deadline:.now(),repeating:.milliseconds(5),leeway:.milliseconds(1))
                t.setEventHandler{[weak self] in self?.drain()}
                timer=t
                t.resume()
            }
        }
        feed?.setSilent(gain==0)
        web.route(feed != nil,gain)
        for p in Array(peers.values){settings(p)}
    }
    private func drain(){
        guard let feed else{return}
        var target:UInt8=0
        while let data=feed.take(&target){broadcast(data,target:Int(target))}
    }
    func broadcast(_ data:Data,target:Int=0){
        guard feed != nil,data.number()>nowSeconds()-0.1 else{return}
        if target==0 && slots.isEmpty {web.audio(data)}
        for p in Array(peers.values) where p.room.ready {
            var frame=data
            let selected=target==0 || (slots.indices.contains(target-1) && slots[target-1]==p.room.id)
            if !selected || master==0 || p.room.levelGain==0 {frame.resetBytes(in:16..<frame.count)}
            p.link.send(.audio,frame)
        }
    }
    func finish(){
        closeInvite()
        slots=[]
        route(nil,gain:0)
        web.finish()
        for p in Array(peers.values){p.link.end("")}
    }
}

final class Rooms: ObservableObject {
    @Published var code=""
    @Published private(set) var webOpen=false
    @Published private(set) var webCode=""
    @Published private(set) var listeners=0
    @Published private(set) var webLocked=false
    var occupied:Bool {webOpen || inviting || !members.isEmpty}
    func openWeb(){
        guard !occupied,!live,!groupActive else{return}
        let id=session
        webOpen=true
        notice=""
        transport.async{[weak self,hub] in
            hub.web.changed={ [weak self] code,count,locked,error in
                DispatchQueue.main.async{
                    guard let self,self.session==id else{return}
                    self.webCode=code
                    self.webOpen = !code.isEmpty
                    self.listeners=count
                    self.webLocked=locked
                    self.notice=error
                    // Never restart internet sharing on a silent reconnect.
                    if self.live && count==0 {self.empty()}
                }
            }
            hub.web.connect()
        }
    }
    func setWebLock(_ value:Bool){transport.async{[hub] in hub.web.lock(value)}}
    @Published var members:[Room]=[]
    @Published var notice=""
    @Published private(set) var live=false
    @Published private(set) var inviting=false
    let name=macName()
    private let hub=SenderHub()
    private var session=UUID()
    var empty:()->Void={}
    var lostPeer:()->Void={}
    private var before:[Room]=[]
    var groupActive:Bool {!before.isEmpty}
    var available:Bool {listeners>0 || members.contains{$0.ready}}
    var readyToShare:Bool {available && members.allSatisfy{$0.ready}}
    var canMeasure:Bool {
        !webOpen && live && readyToShare && members.allSatisfy{$0.levelGain>0 && !$0.contributing}
    }
    func invite(){
        guard !webOpen,members.count<4,!groupActive else{return}
        let id=session
        inviting=true
        notice=""
        code=""
        let pin=PairCode.random()
        transport.async{[weak self,hub,name] in
            hub.invitation={ [weak self] pin,why in
                DispatchQueue.main.async {
                    guard let self,self.session==id else{return}
                    self.inviting = !pin.isEmpty
                    self.code=pin
                    self.notice=why
                }
            }
            hub.joined={ [weak self] room in
                DispatchQueue.main.async {
                    guard let self,self.session==id else{return}
                    if self.groupActive {self.remove(room.id);return}
                    self.members.append(room)
                }
            }
            hub.sharing={ [weak self] guest,active in
                DispatchQueue.main.async {
                    guard let self,let i=self.members.firstIndex(where:{$0.id==guest}) else{return}
                    self.members[i].contributing=active
                }
            }
            hub.left={ [weak self] guest,why in
                DispatchQueue.main.async {
                    guard let self,self.members.contains(where:{$0.id==guest}) else{return}
                    self.members.removeAll{$0.id==guest}
                    if self.groupActive {self.lostPeer()}
                    self.notice=why
                    if !self.available && self.live {self.empty()}
                }
            }
            hub.invite(name,code:pin)
        }
    }
    func lock(){transport.async{[hub] in hub.closeInvite()}}
    func beginCheck(){
        before=members
        let order=members.map{$0.id}
        transport.async{[hub] in hub.setSlots(order)}
        for var room in before {
            room.trim=0
            room.checkedGap=nil
            update(room)
        }
    }
    func applyCheck(_ gaps:[Double])->Bool {
        guard canMeasure,members.map({$0.id})==before.map({$0.id}),
              let trims=GroupResult.trims(gaps,expected:members.count) else{return false}
        for (var room,trim) in zip(members,trims){
            room.trim=trim
            update(room)
        }
        return true
    }
    func finishCheck(_ verified:[Double]?){
        guard groupActive else{return}
        if let verified,verified.count==members.count {
            for i in members.indices {members[i].checkedGap=verified[i]}
        }else{
            for old in before {update(old)}
        }
        before=[]
        transport.async{[hub] in hub.setSlots([])}
    }
    func update(_ room:Room){
        guard let i=members.firstIndex(where:{$0.id==room.id}) else{return}
        var next=room
        if !groupActive && room.trim != members[i].trim {next.checkedGap=nil}
        members[i]=next
        transport.async{[hub] in hub.update(room)}
    }
    func remove(_ id:UUID){transport.async{[hub] in hub.remove(id)}}
    func share(_ feed:PTFeed?,_ mix:Mix){
        if live != (feed != nil){live=feed != nil}
        let gain=mix.muted(.master) ? 0 : Double(mix.level(.master))/100
        transport.async{[hub] in hub.route(feed,gain:gain)}
    }
    func finish(){
        session=UUID()
        webOpen=false
        webCode=""
        webLocked=false
        listeners=0
        inviting=false
        live=false
        before=[]
        members=[]
        notice=""
        code=""
        transport.sync{[hub] in hub.finish()}
    }
}

enum GroupResult {
    static func trims(_ gaps:[Double],expected:Int)->[Int]? {
        guard (1...4).contains(expected),gaps.count==expected,
              gaps.allSatisfy({$0.isFinite && abs($0)<=150}) else{return nil}
        return gaps.map{Int(-$0.rounded())}
    }
    static func spread(_ gaps:[Double])->Double {
        // Include the sender at zero. Two peers on opposite sides of it
        // must also be within the verification tolerance of each other.
        max(0,gaps.max() ?? 0)-min(0,gaps.min() ?? 0)
    }
    static func verified(_ gaps:[Double],expected:Int)->Bool {
        (1...4).contains(expected) && gaps.count==expected &&
            gaps.allSatisfy{$0.isFinite} && spread(gaps)<=6
    }
}
