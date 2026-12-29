import Foundation
import Network
import Combine

enum ListenState:String {
    case offline="Offline", starting="Joining…", pairing="Joining"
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

func macName()->String {
    let host=Host.current().localizedName ?? "Mac"
    var result=""
    for ch in host.prefix(30) {
        if result.utf8.count+String(ch).utf8.count>55 {break}
        if String(ch).rangeOfCharacter(from:.controlCharacters)==nil {result.append(ch)}
    }
    return result.isEmpty ? "Pairtone Mac":result
}

protocol GuestCapture:AnyObject {
    var feed:PTFeed {get}
    func begin()->String?
    func stop()
    func healthy()->Bool
}
extension PTEngine:GuestCapture {
    func begin()->String? {
        // Exclude Pairtone's own playback from capture. Suppress the immediate
        // local copy so the original guest hears only the timed room mix.
        setMacGain(0,bluetoothGain:0)
        return start("")
    }
}

final class Receiver {
    private let speaker:Speaker
    private var link:Link?
    private var probe:DispatchSourceTimer?
    private var fit=ClockFit()
    private var playing=false
    private var trim=0.0
    private var lastAudio=0.0
    private var lateBlocks=0
    private var lastCheck=0.0
    private var lastProbe=0.0
    private var allowed=false
    private var sharing=false
    private var starting=false
    private var upstream:DispatchSourceTimer?
    private let captureQueue=DispatchQueue(label:"local.pairtone.guestCapture",qos:.userInitiated)
    private var source:GuestCapture?
    private let makeSource:()->GuestCapture
    var status:(ListenState,String)->Void={_,_ in}
    var permission:(Bool,Bool,Bool,String)->Void={_,_,_,_ in}
    init(_ output:Speaker=PTOutput(),makeSource:@escaping ()->GuestCapture={PTEngine()}){
        speaker=output
        self.makeSource=makeSource
    }
    func join(_ socket:NWConnection,code:String){
        stop()
        let peer=Link(socket,code:code,sender:false)
        link=peer
        peer.opened={ [weak self] in
            guard let self else{return}
            self.status(.pairing,"Measuring Wi-Fi timing…")
            let timer=DispatchSource.makeTimerSource(queue:transport)
            self.probe=timer
            timer.schedule(deadline:.now(),repeating:.milliseconds(50),leeway:.milliseconds(2))
            timer.setEventHandler{[weak self] in self?.tick()}
            timer.resume()
        }
        peer.message={ [weak self] kind,data in self?.receive(kind,data)}
        peer.closed={ [weak self] why in
            self?.stop()
            self?.status(.stopped,why)
        }
        peer.start()
    }
    private func publish(_ message:String=""){
        permission(allowed,sharing,starting,message)
    }
    func contribute(_ enable:Bool){
        if !enable {stopSource();return}
        guard allowed,playing,link != nil,source==nil else{return}
        let capture=makeSource()
        source=capture
        starting=true
        publish()
        captureQueue.async { [weak self] in
            let issue=capture.begin()
            transport.async { [weak self] in
                guard let self,self.source===capture else{return}
                self.starting=false
                guard issue==nil,self.allowed,self.playing else{self.stopSource(issue ?? "");return}
                self.sharing=true
                self.link?.send(.contributing,Data([1]))
                capture.feed.setSilent(false)
                capture.feed.setSharing(true)
                let timer=DispatchSource.makeTimerSource(queue:transport)
                self.upstream=timer
                timer.schedule(deadline:.now(),repeating:.milliseconds(5),leeway:.milliseconds(1))
                timer.setEventHandler{ [weak self] in self?.drain() }
                timer.resume()
                self.publish()
            }
        }
    }
    private func drain(){
        guard let source else{return}
        var target:UInt8=0
        while let data=source.feed.take(&target){sendGuest(data)}
    }
    func sendGuest(_ data:Data){
        guard sharing,allowed,playing,let shift=fit.shift,data.count>=20 else{return}
        // The local feed already includes 360 ms. Use 260 ms for guest to
        // host transit, then let the host schedule a single mix for everyone.
        var frame=Data()
        frame.put(data.number()-shift-0.100)
        frame.append(data.dropFirst(8))
        link?.send(.upstream,frame)
    }
    private func stopSource(_ message:String=""){
        upstream?.cancel()
        upstream=nil
        let old=source
        source=nil
        if sharing {
            old?.feed.setSharing(false)
            sharing=false
            link?.send(.contributing,Data([0]))
        }
        starting=false
        if let old {captureQueue.async {old.stop()}}
        publish(message)
    }
    private func tick(){
        let now=nowSeconds()
        if now-lastProbe>(fit.shift==nil ? 0.035:0.28) {
            lastProbe=now
            var ping=Data()
            ping.put(now)
            link?.send(.ping,ping)
        }
        if playing && now-lastCheck>1 {
            lastCheck=now
            if sharing,source?.healthy()==false {stopSource("Capture interrupted. Check system audio access.")}
            if !speaker.running(){link?.end("Built-in speaker changed.");return}
            if now-lastAudio>3 {link?.end("Audio stalled. Check Wi-Fi and rejoin.");return}
            if lateBlocks>0 {
                status(.playing,"Audio arrived late. Move closer to Wi-Fi or reduce network traffic.")
                lateBlocks=0
                return
            }
            status(.playing,String(format:"Built-in speakers  ·  %.1f ms network round trip",fit.roundTrip*1000))
        }
    }
    private func receive(_ kind:Kind,_ data:Data){
        switch kind {
        case .pong where data.count==24:
            let initial=fit.shift==nil
            fit.add(data.number(),data.number(1),data.number(2),nowSeconds())
            if initial && fit.shift != nil {link?.send(.ready,Data(macName().utf8))}
        case .pending:
            status(.pairing,"Waiting for the host to admit this Mac.")
        case .permission where data.count==1:
            allowed=data.first==1
            if !allowed {stopSource()} else {publish()}
        case .paused:
            allowed=false
            stopSource()
            if playing {speaker.closeSpeaker()}
            playing=false
            status(.paired,"Waiting for the host to start sharing.")
        case .format where data.count==16 && fit.shift != nil:
            let gain=data.number()
            trim=data.number(1)
            guard (0...1).contains(gain),(-0.15...0.15).contains(trim) else{link?.end("Invalid levels.");return}
            if !playing {
                if let error=speaker.openSpeaker(){link?.end(error);return}
                lastCheck=nowSeconds()
                lastAudio=lastCheck
                playing=true
                lateBlocks=0
                status(.playing,"Buffering stereo audio…")
            }
            speaker.setGain(Float(gain))
        case .audio where playing && data.count>=20:
            guard let shift=fit.shift else{return}
            let now=nowSeconds(),when=data.number()+shift+trim
            if when>now+1.5 || !when.isFinite {link?.end("Invalid playback time.");return}
            if when>now-0.05 && speaker.enqueue(data,shift:shift+trim){
                lastAudio=now
            }else{
                lateBlocks+=1
            }
        default:link?.end("Incompatible sender.")
        }
    }
    func stop(){
        probe?.cancel()
        probe=nil
        link?.closed={_ in}
        link?.end()
        link=nil
        allowed=false
        stopSource()
        speaker.closeSpeaker()
        playing=false
        lastProbe=0
        fit=ClockFit()
    }
}

struct Destination:Identifiable {
    let name:String
    let address:NWEndpoint
    var id:String {name}
}

final class ReceiverModel: ObservableObject {
    @Published var target=""
    @Published var code=""
    @Published var found:[Destination]=[] {
        didSet {
            if selection?.name != target {code="";target=selection?.name ?? ""}
        }
    }
    var choices:[Destination] {found}
    var selection:Destination? {choices.first{$0.name==target} ?? choices.first}
    @Published var notice=""
    @Published var searching=false
    private var browser:NWBrowser?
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
                self.notice="Check Wi-Fi and Local Network access in Privacy & Security. Then refresh."
            case .ready:self.notice=""
            default:break
            }
        }
        scan.browseResultsChangedHandler={ [weak self,weak scan] results,_ in
            guard let self,let scan,self.browser===scan else{return}
            var destinations=[String:Destination]()
            for item in results {
                if case let .service(label,_,_,_)=item.endpoint,let name=RoomListing.host(label) {
                    destinations[name]=Destination(name:name,address:item.endpoint)
                }
            }
            self.found=destinations.values.sorted{$0.name<$1.name}
        }
        scan.start(queue:.main)
    }
    @Published private(set) var state=ListenState.offline
    @Published var detail=""
    @Published private(set) var allowed=false
    @Published private(set) var contributing=false
    @Published private(set) var opening=false
    @Published private(set) var inputIssue=""
    @Published private(set) var host=""
    private let receiver=Receiver()
    private var activity:NSObjectProtocol?
    private var session=UUID()
    var onChange:()->Void={}
    var active:Bool {state.active}
    func start(){
        guard !active,let destination=selection,PairCode.valid(code) else{return}
        let pin=code
        browse(false)
        host=destination.name
        state = .starting
        notice=""
        detail="Joining the room…"
        session=UUID()
        activity=ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,
                                                        reason:"Receive room audio")
        onChange()
        transport.async{[weak self,receiver,session] in
            receiver.status={ [weak self] state,detail in
                DispatchQueue.main.async {
                    guard let self,self.active,self.session==session else{return}
                    self.state=state
                    self.detail=detail
                    if !state.active {self.release();self.browse(true)}
                    self.onChange()
                }
            }
            receiver.permission={ [weak self] allowed,sending,opening,issue in
                DispatchQueue.main.async {
                    guard let self,self.active,self.session==session else{return}
                    self.allowed=allowed
                    self.contributing=sending
                    self.opening=opening
                    self.inputIssue=issue
                    self.onChange()
                }
            }
            receiver.join(NWConnection(to:destination.address,using:parameters()),code:pin)
        }
    }
    func share(_ enable:Bool){
        guard !enable || (allowed && state == .playing && !opening) else{return}
        transport.async{[receiver] in receiver.contribute(enable)}
    }
    private func release(){
        if let activity {ProcessInfo.processInfo.endActivity(activity)}
        activity=nil
        allowed=false
        contributing=false
        opening=false
        inputIssue=""
        code=""
    }
    func stop(){
        browse(false)
        guard active else{return}
        session=UUID()
        transport.sync{[receiver] in receiver.stop();receiver.status={_,_ in};receiver.permission={_,_,_,_ in}}
        state = .stopped
        detail=""
        release()
        onChange()
    }
}
