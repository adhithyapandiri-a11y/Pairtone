import Foundation
import Network
import Security
import CryptoKit

let service = "_pairtone2._tcp"
let transport = DispatchQueue(label:"local.pairtone.link",qos:.userInitiated)
private let scale:Double = {
    var tb=mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    return Double(tb.numer)/Double(tb.denom)/1e9
}()
func nowSeconds()->Double {Double(mach_absolute_time())*scale}

enum PairCode {
    static let alphabet="ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    static func random()->String {String((0..<16).map{_ in alphabet.randomElement()!})}
    static func clean(_ text:String)->String {
        String(text.uppercased().filter{alphabet.contains($0)}.prefix(16))
    }
    static func display(_ code:String)->String {
        stride(from:0,to:code.count,by:4).map{String(code.dropFirst($0).prefix(4))}.joined(separator:" ")
    }
}

// Use Network.framework's authenticated TLS transport. Never advertise the
// secret in the Bonjour name or TXT record, log it, or write it to disk.
func parameters(_ code:String,localTest:Bool=false)->NWParameters {
    let tls=NWProtocolTLS.Options()
    let key=Data(SHA256.hash(data:Data(code.utf8))).withUnsafeBytes {DispatchData(bytes:$0)}
    let tag=Data("Pairtone2".utf8).withUnsafeBytes {DispatchData(bytes:$0)}
    let options=tls.securityProtocolOptions
    sec_protocol_options_add_pre_shared_key(options,key as __DispatchData,tag as __DispatchData)
    sec_protocol_options_append_tls_ciphersuite(options,tls_ciphersuite_t(rawValue:UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
    sec_protocol_options_set_min_tls_protocol_version(options,.TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(options,.TLSv12)
    let tcp=NWProtocolTCP.Options()
    tcp.noDelay=true
    let p=NWParameters(tls:tls,tcp:tcp)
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
        guard samples.count>=3 else{return}
        let best=samples.sorted{$0.rtt<$1.rtt}.prefix(3)
        let aim=best.map{$0.offset}.sorted()[1]
        roundTrip=best[0].rtt
        if let old=shift,abs(aim-old)<0.02 {
            shift=old+min(0.00015,max(-0.00015,(aim-old)*0.2))
        }else{shift=aim}
    }
}

enum Kind:UInt8 {case ping=1,pong,format,audio,paused,ready}

// All connection state belongs to transport. One 3-byte length/type header
// per message. Bound receive sizes and outstanding sends even on a stalled peer.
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
    init(_ connection:NWConnection){self.connection=connection}
    func start(){
        connection.stateUpdateHandler={ [weak self] state in
            guard let self,!self.done else{return}
            switch state {
            case .ready:
                self.established=true
                self.last=nowSeconds()
                self.opened()
                self.readHeader()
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
        if pending>=24 && kind == .audio {return}
        guard pending<48,data.count<=4112 else{end("Network stalled.");return}
        var frame=Data([kind.rawValue,UInt8(data.count>>8),UInt8(truncatingIfNeeded:data.count)])
        frame.append(data)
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
        read(3){[weak self] bytes in
            guard let self else{return}
            let header=Array(bytes)
            let size=Int(header[1])*256+Int(header[2])
            guard let kind=Kind(rawValue:header[0]),size<=4112 else{self.end("Incompatible receiver.");return}
            if size==0 {self.message(kind,Data());self.readHeader();return}
            self.read(size){[weak self] data in
                self?.message(kind,data)
                self?.readHeader()
            }
        }
    }
}
