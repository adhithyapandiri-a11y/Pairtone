import Carbon.HIToolbox
import AppKit

// Register only the fallback chords. The OS keeps all other keyboard events private.
final class MasterShortcuts {
    private static let signature:UInt32 = 0x50544D56 // PTMV
    private var handler:EventHandlerRef?
    private var refs:[EventHotKeyRef]=[]
    private(set) var enabled=false
    var hasMute:Bool {refs.count == 3}
    var onKey:((VolumeKey)->Void)?

    init() {
        var type=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),
                               eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
            guard let event,let context else{return OSStatus(eventNotHandledErr)}
            var key=EventHotKeyID()
            let status=GetEventParameter(event,EventParamName(kEventParamDirectObject),
                                         EventParamType(typeEventHotKeyID),nil,
                                         MemoryLayout<EventHotKeyID>.size,nil,&key)
            guard status==noErr, key.signature==MasterShortcuts.signature,
                  (1...3).contains(key.id) else{return OSStatus(eventNotHandledErr)}
            let receiver=Unmanaged<MasterShortcuts>.fromOpaque(context).takeUnretainedValue()
            guard receiver.enabled, key.id != 3 || receiver.hasMute else{return OSStatus(eventNotHandledErr)}
            receiver.onKey?(key.id==3 ? .mute : .step(key.id==1 ? 5 : -5))
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
    }
    @discardableResult
    func setEnabled(_ requested:Bool)->Bool {
        if requested==enabled {return true}
        guard requested else{unregister();return true}
        guard handler != nil else{return false}
        for (index,code) in [kVK_UpArrow,kVK_DownArrow,kVK_ANSI_M].enumerated() {
            var ref:EventHotKeyRef?
            let key=EventHotKeyID(signature:Self.signature,id:UInt32(index+1))
            let result=RegisterEventHotKey(UInt32(code),UInt32(controlKey|optionKey),key,
                                           GetApplicationEventTarget(),0,&ref)
            guard result==noErr,let ref else{
                if index == 2 {break} // A mute conflict must not disable both volume shortcuts.
                unregister()
                return false
            }
            refs.append(ref)
        }
        enabled=true
        return true
    }
    private func unregister(){
        enabled=false
        for ref in refs {UnregisterEventHotKey(ref)}
        refs.removeAll()
    }
    deinit{
        unregister()
        if let handler {RemoveEventHandler(handler)}
    }
}

// Auxiliary control events contain the consumer key in the high word.
// A held mute key repeats on some keyboards. Only the first down toggles.
enum VolumeKey: Equatable {
    case step(Int)
    case mute
    case release

    static func decode(subtype:Int, data:Int, modified:Bool) -> VolumeKey? {
        guard subtype == 8, !modified else{return nil}
        let code = (data >> 16) & 0xffff
        guard code == 0 || code == 1 || code == 7 else{return nil}
        switch (data >> 8) & 0xff {
        case 0x0a:
            if code == 7 {return data & 1 == 0 ? .mute : .release}
            return .step(code == 0 ? 5 : -5)
        case 0x0b: return .release
        default: return nil
        }
    }
}

// A one-use worker owns a dedicated run loop. Never touch preferences, audio
// devices, SwiftUI or windows synchronously inside the event tap.
private final class KeyListener: @unchecked Sendable {
    private let deliver:(VolumeKey)->Void
    private let ready=DispatchSemaphore(value:0)
    private var loop:CFRunLoop?
    private var port:CFMachPort?
    private let lock=NSLock()
    private var stopping=false

    init(deliver:@escaping (VolumeKey)->Void){self.deliver=deliver}

    var enabled:Bool {
        lock.lock();defer{lock.unlock()}
        guard !stopping,let port else{return false}
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap:port)
    }
    func start()->Bool {
        let thread=Thread { [self] in run() }
        thread.name="Pairtone volume keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        guard ready.wait(timeout:.now()+0.5) == .success, enabled else{
            stop()
            return false
        }
        return true
    }
    func stop(){
        lock.lock()
        stopping=true
        let eventPort=port, runLoop=loop
        lock.unlock()
        if let eventPort {CFMachPortInvalidate(eventPort)}
        if let runLoop {CFRunLoopStop(runLoop)}
    }
    private func run(){
        let mask=CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
        guard let tap=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,
            options:.defaultTap,eventsOfInterest:mask,callback:{ _,type,event,context in
                guard let context else{return Unmanaged.passUnretained(event)}
                let receiver=Unmanaged<KeyListener>.fromOpaque(context).takeUnretainedValue()
                return receiver.handle(type,event)
            },userInfo:Unmanaged.passUnretained(self).toOpaque()) else{
            ready.signal()
            return
        }
        guard let source=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0) else{
            CFMachPortInvalidate(tap)
            ready.signal()
            return
        }
        let runLoop=CFRunLoopGetCurrent()!
        CFRunLoopAddSource(runLoop,source,.defaultMode)
        lock.lock()
        // Startup may have timed out while macOS was creating the tap.
        guard !stopping else{
            lock.unlock()
            CFRunLoopRemoveSource(runLoop,source,.defaultMode)
            CFMachPortInvalidate(tap)
            ready.signal()
            return
        }
        port=tap
        loop=runLoop
        CGEvent.tapEnable(tap:tap,enable:true)
        lock.unlock()
        ready.signal()
        while CFMachPortIsValid(tap) {
            let outcome=CFRunLoopRunInMode(.defaultMode,10,false)
            if outcome == .stopped || outcome == .finished {break}
        }
        CFRunLoopRemoveSource(runLoop,source,.defaultMode)
        CFMachPortInvalidate(tap)
        lock.lock()
        port=nil
        loop=nil
        lock.unlock()
    }
    private func handle(_ type:CGEventType,_ event:CGEvent)->Unmanaged<CGEvent>? {
        let original=Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            if !stopping,let port,CFMachPortIsValid(port){CGEvent.tapEnable(tap:port,enable:true)}
            lock.unlock()
            return original
        }
        guard type.rawValue==NSEvent.EventType.systemDefined.rawValue else{return original}
        let action:VolumeKey?=autoreleasepool {
            guard let ns=NSEvent(cgEvent:event),ns.type == .systemDefined else{return nil}
            let modified = !ns.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty
            return VolumeKey.decode(subtype:Int(ns.subtype.rawValue),data:ns.data1,modified:modified)
        }
        guard let action else{return original}
        if action != .release {
            DispatchQueue.main.async { [weak self] in self?.deliver(action) }
        }
        return nil
    }
}

final class MediaKeys {
    private var worker:KeyListener?
    var onKey:((VolumeKey)->Void)?
    var enabled:Bool {worker?.enabled ?? false}
    private var generation:UInt64=0

    func start()->Bool {
        if enabled {return true}
        stop()
        let token=generation
        let next=KeyListener { [weak self] action in
            guard let self, self.generation==token else{return}
            self.onKey?(action)
        }
        guard next.start() else{return false}
        worker=next
        return true
    }
    func stop(){
        guard let worker else{return}
        generation &+= 1
        worker.stop()
        self.worker=nil
    }
    deinit{stop()}
}

enum KeyMode:Equatable {
    case inactive, direct, fallback, arrowsOnly, conflict
}

final class KeyRouter {
    private let keys=MediaKeys()
    private let chords=MasterShortcuts()
    private var lastAttempt:TimeInterval = -10
    private var activity:NSObjectProtocol?
    private var wasDirect=false
    private func endActivity(){
        if let activity {ProcessInfo.processInfo.endActivity(activity)}
        activity=nil
    }
    deinit {endActivity()}
    var onKey:((VolumeKey)->Void)? {
        didSet {keys.onKey=onKey;chords.onKey=onKey}
    }
    func sync(active:Bool, busy:Bool, wanted:Bool)->KeyMode {
        guard active && !busy && wanted else{
            keys.stop()
            chords.setEnabled(false)
            endActivity()
            wasDirect=false
            lastAttempt = -10
            return .inactive
        }
        if activity==nil {
            activity=ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,
                                                         reason:"Respond to volume controls while routing audio")
        }
        let now=ProcessInfo.processInfo.systemUptime
        if (wasDirect && !keys.enabled) || now-lastAttempt>=2 {
            lastAttempt=now
            if AXIsProcessTrusted() {_=keys.start()}
            else {keys.stop()}
        }
        wasDirect=keys.enabled
        if wasDirect {
            chords.setEnabled(false)
            return .direct
        }
        guard chords.setEnabled(true) else{return .conflict}
        return chords.hasMute ? .fallback : .arrowsOnly
    }
}
