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
    var levelGain:Double {muted ? 0 : Double(level)/100}
}

final class SenderHub {
    private final class Peer {
        let link:Link
        var room:Room
        init(_ room:Room,_ link:Link){self.room=room;self.link=link}
    }
    private var peers:[UUID:Peer]=[:]
    private var slots:[UUID]=[]
    func setSlots(_ ids:[UUID]) {slots=ids}
    private var feed:PTFeed?
    private var timer:DispatchSourceTimer?
    private var master=0.0
    var joined:(UUID)->Void={_ in}
    var left:(UUID,String)->Void={_,_ in}
    func add(_ room:Room,_ socket:NWConnection,code:String){
        let link=Link(socket,code:code,sender:true)
        let peer=Peer(room,link)
        peers[room.id]=peer
        link.closed={ [weak self] reason in
            self?.peers.removeValue(forKey:room.id)
            self?.left(room.id,reason)
        }
        link.message={ [weak self,weak peer] kind,data in
            guard let self,let peer else{return}
            switch kind {
            case .ping where data.count==8:
                let time=nowSeconds()
                var pong=data
                pong.put(time)
                pong.put(nowSeconds())
                peer.link.send(.pong,pong)
            case .ready where !peer.room.ready:
                peer.room.ready=true
                self.settings(peer)
                self.joined(room.id)
            default:peer.link.end("Incompatible receiver.")
            }
        }
        link.start()
    }
    func remove(_ id:UUID){peers[id]?.link.end("")}
    func update(_ room:Room){
        guard let peer=peers[room.id] else{return}
        peer.room=room
        settings(peer)
    }
    private func settings(_ peer:Peer){
        guard peer.room.ready else{return}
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
            feed=next
            if let next {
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
        for p in Array(peers.values){settings(p)}
    }
    private func drain(){
        guard let feed else{return}
        var target:UInt8=0
        while let data=feed.take(&target){broadcast(data,target:Int(target))}
    }
    func broadcast(_ data:Data,target:Int=0){
        guard feed != nil,data.number()>nowSeconds()-0.1 else{return}
        for p in Array(peers.values) where p.room.ready {
            var frame=data
            let selected=target==0 || (slots.indices.contains(target-1) && slots[target-1]==p.room.id)
            if !selected || master==0 || p.room.levelGain==0 {frame.resetBytes(in:16..<frame.count)}
            p.link.send(.audio,frame)
        }
    }
    func finish(){
        slots=[]
        route(nil,gain:0)
        for p in Array(peers.values){p.link.end("")}
    }
}

struct Destination:Identifiable {
    let name:String
    let address:NWEndpoint
    var id:String {name}
}

final class Rooms: ObservableObject {
    @Published var target=""
    @Published var code=""
    @Published var found:[Destination]=[] {
        didSet {
            if selection?.name != target {code="";target=selection?.name ?? ""}
        }
    }
    var choices:[Destination] {found.filter{d in !members.contains{$0.name==d.name}}}
    var selection:Destination? {choices.first{$0.name==target} ?? choices.first}
    @Published var members:[Room]=[]
    @Published var notice=""
    @Published var searching=false
    @Published private(set) var live=false
    private let hub=SenderHub()
    private var browser:NWBrowser?
    var empty:()->Void={}
    var lostPeer:()->Void={}
    private var before:[Room]=[]
    var groupActive:Bool {!before.isEmpty}
    var canMeasure:Bool {
        live && !members.isEmpty && members.allSatisfy{$0.ready && $0.levelGain>0}
    }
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
    var readyToShare:Bool {!members.isEmpty && members.allSatisfy{$0.ready}}
    var available:Bool {members.contains{$0.ready}}
    init(){
        hub.joined={ [weak self] id in
            DispatchQueue.main.async {
                guard let self,let i=self.members.firstIndex(where:{$0.id==id}) else{return}
                self.members[i].ready=true
                self.notice=""
            }
        }
        hub.left={ [weak self] id,why in
            DispatchQueue.main.async {
                guard let self,self.members.contains(where:{$0.id==id}) else{return}
                self.members.removeAll{$0.id==id}
                if self.groupActive {self.lostPeer()}
                self.notice=why
                if !self.available && self.live {self.empty()}
            }
        }
    }
    func browse(_ on:Bool) {
        guard on != searching else{return}
        code=""
        searching=on
        browser?.cancel()
        browser=nil
        found=[]
        guard on else{return}
        notice=""
        let scan=NWBrowser(for:.bonjour(type:service,domain:"local."),using:.tcp)
        browser=scan
        scan.stateUpdateHandler={ [weak self,weak scan] state in
            guard let self,let scan,self.browser===scan else{return}
            switch state {
            case .waiting,.failed:
                self.notice="Check Wi-Fi and Local Network access in Privacy & Security."
            case .ready:self.notice=""
            default:break
            }
        }
        scan.browseResultsChangedHandler={ [weak self,weak scan] results,_ in
            guard let self,let scan,self.browser===scan else{return}
            var destinations=[String:Destination]()
            for item in results {
                if case let .service(name,_,_,_)=item.endpoint {
                    destinations[name]=Destination(name:name,address:item.endpoint)
                }
            }
            self.found=destinations.values.sorted{$0.name<$1.name}
        }
        scan.start(queue:.main)
    }
    func pair(_ target:Destination,_ code:String){
        guard !groupActive,PairCode.valid(code),members.count<4,!members.contains(where:{$0.name==target.name}) else{return}
        let room=Room(id:UUID(),name:target.name)
        members.append(room)
        self.target=selection?.name ?? ""
        self.code=""
        notice=""
        transport.async { [hub] in
            hub.add(room,NWConnection(to:target.address,using:parameters()),code:code)
        }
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
        browse(false)
        live=false
        before=[]
        members=[]
        notice=""
        target=""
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
