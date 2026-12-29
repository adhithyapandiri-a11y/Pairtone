import Foundation

// Keep connected mono outputs visible, but never offer them to the stereo engine.
struct BluetoothOutputs:Equatable {
    struct Unavailable:Identifiable,Equatable {
        let id:String
        let name:String
        let mono:Bool
        let usesMic:Bool
    }
    private(set) var stereo=[[String:String]]()
    private(set) var unavailable=[Unavailable]()
    init(_ rows:[[String:String]] = []){
        for row in rows {
            guard let uid=row["uid"],!uid.isEmpty,let count=Int(row["channels"] ?? ""),count>0 else{continue}
            if count==2 {stereo.append(row);continue}
            unavailable.append(Unavailable(id:uid,name:row["name"] ?? "Bluetooth speaker",
                                           mono:count==1,usesMic:count==1 && row["speakerMic"]=="yes"))
        }
    }
    var summary:String {
        let total=stereo.count+unavailable.count
        if total==0 {return "No Bluetooth outputs found"}
        if stereo.isEmpty {return total==1 ? "Connected · Waiting for stereo":"No stereo outputs ready"}
        return total==1 ? "1 Bluetooth speaker found":"\(stereo.count) of \(total) ready"
    }
}

// The built-in speaker path is usable without Bluetooth or a Wi-Fi peer.
// Change outputs only while idle so a reconnection cannot drop a live route.
enum OutputChoice {
    static let builtIn="pairtone.wifi" // Keep existing Mac-only mix preferences.
    static func idle(devices:[String],current:String,pinned:String,last:String)->String {
        for candidate in [current,pinned,last] where devices.contains(candidate) {
            return candidate
        }
        return devices.first ?? builtIn
    }
}

// Switching an active Mac-only route requires rebuilding the aggregate.
// If Bluetooth disappears during startup, reopen the previous Mac mix.
enum SpeakerTransition:Equatable {
    case added, restored(String), stopped(String)
    static func add(_ uid:String,delay:Double,next:Mix,previous:Mix,
                    start:(String,Double,Mix)->String?)->Self {
        guard let error=start(uid,delay,next) else{return .added}
        if let failure=start("",0,previous){return .stopped(error+" "+failure)}
        return .restored(error)
    }
}

// A connection is handled once, after Core Audio has published stereo streams.
// A manual stop suppresses automatic starts only until the next disconnection.
struct AutoSync {
    enum Action: Equatable { case idle, connect, check, useSaved }
    private var readyAt: Double?
    private(set) var checkAt: Double?
    private var attempts = 0
    private var handled = false
    private var firstScan = true
    private var restoreOnly = false

    mutating func disconnected() {
        self = AutoSync()
        firstScan = false
    }
    mutating func manual() {
        handled = true
        checkAt = nil
        readyAt = nil
    }
    mutating func retry(now:Double) {
        checkAt = nil
        if attempts < 3 {
            handled = false
            readyAt = now + Double(attempts*3)
        }
    }
    mutating func opened(now:Double, verify:Bool) {
        if verify && !restoreOnly { checkAt = now + 6 }
    }
    mutating func skip() { checkAt = nil }
    mutating func tick(now:Double, present:Bool, active:Bool, audio:Bool, verify:Bool, upgrading:Bool = false) -> Action {
        guard present else { disconnected(); return .idle }
        if firstScan {
            restoreOnly = upgrading
            firstScan = false
        }
        if active {
            handled = true
            guard let deadline=checkAt else {return .idle}
            if !verify || audio {checkAt=nil;return .useSaved}
            if now >= deadline {checkAt=nil;return .check}
            return .idle
        }
        if handled {return .idle}
        if readyAt == nil {readyAt=now+1.5}
        guard let deadline=readyAt,now>=deadline else{return .idle}
        handled=true
        attempts+=1
        return .connect
    }
}
