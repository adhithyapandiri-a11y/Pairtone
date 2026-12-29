import Foundation
import Network
import CryptoKit

// Use a stable Bonjour type across updates. macOS can cache a previous
// installation's declared types. Identify 2.2 hosts separately from 2.1
// receiver advertisements and keep their session keys protocol-specific.
let service = "_pairtone3._tcp"
enum RoomListing {
    static let prefix="Room 2.2 · "
    static func advertise(_ name:String)->String {
        var value=prefix
        for ch in name {
            if value.utf8.count+String(ch).utf8.count>63 {break}
            value.append(ch)
        }
        return value
    }
    static func host(_ serviceName:String)->String? {
        guard serviceName.hasPrefix(prefix),serviceName != prefix else{return nil}
        return String(serviceName.dropFirst(prefix.count))
    }
}
let transport = DispatchQueue(label:"local.pairtone.link",qos:.userInitiated)
private let scale:Double = {
    var tb=mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    return Double(tb.numer)/Double(tb.denom)/1e9
}()
func nowSeconds()->Double {Double(mach_absolute_time())*scale}

enum PairCode {
    static func random()->String {String(format:"%04d",Int.random(in:0...9999))}
    static func clean(_ text:String)->String {
        String(text.filter{$0.isASCII && $0.isNumber})
    }
    static func valid(_ text:String)->Bool {text.count==4 && text==clean(text)}
}

func parameters(localTest:Bool=false)->NWParameters {
    let tcp=NWProtocolTCP.Options()
    tcp.noDelay=true
    let p=NWParameters(tls:nil,tcp:tcp)
    p.serviceClass = .interactiveVoice
    p.acceptLocalOnly=true
    if localTest {p.requiredInterfaceType = .loopback}
    return p
}

extension Data {
    mutating func put(_ value:Double) {
        Swift.withUnsafeBytes(of:value.bitPattern.littleEndian){append(contentsOf:$0)}
    }
    func number(_ index:Int=0)->Double {
        withUnsafeBytes {Double(bitPattern:$0.loadUnaligned(fromByteOffset:index*8,as:UInt64.self).littleEndian)}
    }
}

// Four timestamps remove processing time at the other end. Prefer the
// lowest round-trip probes in a moving window and slew across small changes.
struct ClockFit {
    private var samples:[(rtt:Double,offset:Double)]=[]
    private(set) var shift:Double?
    private(set) var roundTrip=0.0
    mutating func add(_ a:Double,_ b:Double,_ c:Double,_ d:Double){
        let rtt=(d-a)-(c-b), offset=((a-b)+(d-c))/2
        guard rtt>=0,rtt<0.30,d>=a,c>=b,offset.isFinite else{return}
        samples.append((rtt,offset))
        if samples.count>16 {samples.removeFirst()}
        // Several probes before admitting a guest keep a single slow
        // Bonjour/TCP startup exchange from determining its initial offset.
        guard samples.count>=7 else{return}
        let best=samples.sorted{$0.rtt<$1.rtt}.prefix(3)
        let aim=best.map{$0.offset}.sorted()[1]
        roundTrip=best[0].rtt
        if let old=shift {
            // Never jump the playhead because of a burst of asymmetric
            // probes. The renderer tracks small changes continuously.
            let limit=abs(aim-old)>0.003 ? 0.0005:0.00015
            shift=old+min(limit,max(-limit,(aim-old)*0.2))
        }else{shift=aim}
    }
}

enum Kind:UInt8 {case ping=1,pong,format,audio,paused,ready,pending,permission,contributing,upstream}

// The PIN is used only by SPAKE2. Establish fresh directional keys for
// every TCP connection. The first authenticated record confirms the key.
private final class Pairing {
    private var handle:UnsafeMutableRawPointer?
    private let sender:Bool
    private(set) var hello=Data()
    private var tx:SymmetricKey?
    private var rx:SymmetricKey?
    private var sent:UInt64=0,received:UInt64=0

    init(_ code:String,sender:Bool){
        self.sender=sender
        guard PairCode.valid(code) else{return}
        var msg=[UInt8](repeating:0,count:33)
        handle=pt_pair_begin(sender,Array(code.utf8),&msg)
        if handle != nil {hello=Data(msg)}
    }
    deinit {if let handle {pt_pair_cancel(handle)}}
    func finish(_ message:Data)->Bool {
        guard let handle,message.count==33 else{return false}
        self.handle=nil
        var secret=[UInt8](repeating:0,count:32)
        guard pt_pair_finish(handle,Array(message),&secret) else{return false}
        let key=SymmetricKey(data:secret)
        func derive(_ sending:Bool)->SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial:key,salt:Data("Pairtone/4".utf8),
                info:Data((sending ? "send":"receive").utf8),outputByteCount:32)
        }
        tx=derive(sender)
        rx=derive(!sender)
        return true
    }
    private func nonce(_ n:UInt64)throws->AES.GCM.Nonce {
        var data=Data(repeating:0,count:4)
        withUnsafeBytes(of:n.bigEndian){data.append(contentsOf:$0)}
        return try AES.GCM.Nonce(data:data)
    }
    func seal(_ data:Data)->Data? {
        guard let tx,sent<UInt64.max,
              let box=try? AES.GCM.seal(data,using:tx,nonce:nonce(sent)) else{return nil}
        sent+=1
        return box.ciphertext+box.tag
    }
    func open(_ data:Data)->Data? {
        guard let rx,received<UInt64.max,data.count>=17,
              let box=try? AES.GCM.SealedBox(nonce:nonce(received),ciphertext:data.dropLast(16),tag:data.suffix(16)),
              let plain=try? AES.GCM.open(box,using:rx) else{return nil}
        received+=1
        return plain
    }
}

// All state runs on transport. The two-byte length only bounds framing.
// Until both sides prove possession of their keys no messages reach the app.
final class Link {
    let connection:NWConnection
    var opened:()->Void={}
    var message:(Kind,Data)->Void={_,_ in}
    var closed:(String)->Void={_ in}
    private var pending=0
    private var done=false
    private var last=nowSeconds()
    private var established=false
    private var watchdog:DispatchSourceTimer?
    private let pairing:Pairing
    private let failure="Pairing failed. Check the four digits and try again."
    init(_ connection:NWConnection,code:String,sender:Bool){
        self.connection=connection
        pairing=Pairing(code,sender:sender)
    }
    func start(){
        connection.stateUpdateHandler={ [weak self] state in
            guard let self,!self.done else{return}
            switch state {
            case .ready:
                guard self.pairing.hello.count==33 else{self.end(self.failure);return}
                self.write(self.pairing.hello)
                self.read(33){[weak self] hello in
                    guard let self else{return}
                    guard self.pairing.finish(hello) else{self.end(self.failure);return}
                    self.record(Data([0]))
                    self.readHeader()
                }
            case .failed,.cancelled:
                self.end(self.established ? "Connection closed." : "Couldn’t pair. Check the code and Wi-Fi.")
            default:break
            }
        }
        let timer=DispatchSource.makeTimerSource(queue:transport)
        watchdog=timer
        timer.schedule(deadline:.now()+1,repeating:1)
        timer.setEventHandler{[weak self] in
            guard let self else{return}
            if nowSeconds()-self.last>7 {self.end("Connection timed out. Check the code and Wi-Fi.")}
        }
        timer.resume()
        connection.start(queue:transport)
    }
    func end(_ reason:String="Disconnected."){
        guard !done else{return}
        done=true
        watchdog?.cancel()
        connection.cancel()
        closed(reason)
    }
    func send(_ kind:Kind,_ data:Data=Data()){
        guard !done,established else{return}
        if pending>=64 && (kind == .audio || kind == .upstream) {return}
        guard pending<80,data.count<=4112 else{end("Network stalled.");return}
        record(Data([kind.rawValue])+data)
    }
    private func record(_ plain:Data){
        guard let box=pairing.seal(plain) else{end(failure);return}
        write(Data([UInt8(box.count>>8),UInt8(truncatingIfNeeded:box.count)])+box)
    }
    private func write(_ frame:Data){
        pending+=1
        connection.send(content:frame,completion:.contentProcessed{[weak self] error in
            self?.pending-=1
            if error != nil {self?.end("Connection interrupted.")}
        })
    }
    private func read(_ size:Int,_ body:@escaping(Data)->Void){
        connection.receive(minimumIncompleteLength:size,maximumLength:size){[weak self] data,_,_,_ in
            guard let self,!self.done else{return}
            guard let data,data.count==size else{self.end("Peer disconnected.");return}
            self.last=nowSeconds()
            body(data)
        }
    }
    private func readHeader(){
        guard !done else{return}
        read(2){[weak self] bytes in
            guard let self else{return}
            let size=Int(bytes.first!)*256+Int(bytes.last!)
            guard (17...4129).contains(size) else{self.end("Incompatible Pairtone version.");return}
            self.read(size){[weak self] data in
                guard let self else{return}
                guard let plain=self.pairing.open(data),let tag=plain.first else{
                    self.end(self.established ? "Invalid audio data.":self.failure);return
                }
                if !self.established {
                    guard plain==Data([0]) else{self.end(self.failure);return}
                    self.established=true
                    self.opened()
                }else if let kind=Kind(rawValue:tag){
                    self.message(kind,Data(plain.dropFirst()))
                }else{self.end("Incompatible Pairtone version.");return}
                self.readHeader()
            }
        }
    }
}
