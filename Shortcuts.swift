import Carbon.HIToolbox
import AppKit

// Register just the two chords. The OS keeps all other keyboard events private.
final class MasterShortcuts {
    private static let signature:UInt32 = 0x50544D56 // PTMV
    private var handler:EventHandlerRef?
    private var refs:[EventHotKeyRef]=[]
    private(set) var enabled=false
    var onStep:((Int)->Void)?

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
                  key.id==1 || key.id==2 else{return OSStatus(eventNotHandledErr)}
            let receiver=Unmanaged<MasterShortcuts>.fromOpaque(context).takeUnretainedValue()
            guard receiver.enabled else{return OSStatus(eventNotHandledErr)}
            receiver.onStep?(key.id==1 ? 5 : -5)
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
    }
    @discardableResult
    func setEnabled(_ requested:Bool)->Bool {
        if requested==enabled {return true}
        guard requested else{unregister();return true}
        guard handler != nil else{return false}
        for (index,code) in [kVK_UpArrow,kVK_DownArrow].enumerated() {
            var ref:EventHotKeyRef?
            let key=EventHotKeyID(signature:Self.signature,id:UInt32(index+1))
            let result=RegisterEventHotKey(UInt32(code),UInt32(controlKey|optionKey),key,
                                           GetApplicationEventTarget(),0,&ref)
            guard result==noErr,let ref else{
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

// macOS delivers consumer controls as NX_SYSDEFINED, not ordinary key events.
// Return nil for anything we must forward untouched. Both edges of a handled
// key are consumed, but only down and auto-repeat change the mix.
enum VolumeKey: Equatable {
    case step(Int)
    case release

    static func decode(subtype:Int, data:Int, modified:Bool) -> VolumeKey? {
        guard subtype == 8, !modified else{return nil}
        let code = (data >> 16) & 0xffff
        guard code == 0 || code == 1 else{return nil}
        switch (data >> 8) & 0xff {
        case 0x0a: return .step(code == 0 ? 5 : -5)
        case 0x0b: return .release
        default: return nil
        }
    }
}

final class MediaKeys {
    private var tap:CFMachPort?
    private var source:CFRunLoopSource?
    var onStep:((Int)->Void)?
    var enabled:Bool {
        guard let tap else{return false}
        return CFMachPortIsValid(tap) && CGEvent.tapIsEnabled(tap:tap)
    }

    func start()->Bool {
        if enabled {return true}
        stop()
        guard AXIsProcessTrusted() else{return false}
        let mask = CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
        guard let port = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,
                                            options:.defaultTap,eventsOfInterest:mask,callback:{
            _, type, event, context in
            let original = Unmanaged.passUnretained(event)
            guard let context else{return original}
            let receiver = Unmanaged<MediaKeys>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout {
                if let tap=receiver.tap {CGEvent.tapEnable(tap:tap,enable:true)}
                return original
            }
            guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
                  let ns=NSEvent(cgEvent:event),ns.type == .systemDefined else{return original}
            let modified = !ns.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty
            guard let action=VolumeKey.decode(subtype:Int(ns.subtype.rawValue),data:ns.data1,
                                              modified:modified) else{return original}
            if case .step(let amount)=action {receiver.onStep?(amount)}
            return nil
        },userInfo:Unmanaged.passUnretained(self).toOpaque()) else{return false}
        guard let runSource=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,port,0) else{
            CFMachPortInvalidate(port)
            return false
        }
        tap=port
        source=runSource
        CFRunLoopAddSource(CFRunLoopGetMain(),runSource,.commonModes)
        CGEvent.tapEnable(tap:port,enable:true)
        if !enabled {stop();return false}
        return true
    }
    func stop(){
        if let tap {CGEvent.tapEnable(tap:tap,enable:false);CFMachPortInvalidate(tap)}
        if let source {CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes)}
        source=nil
        tap=nil
    }
    deinit{stop()}
}

enum KeyMode:Equatable {
    case inactive, direct, fallback, conflict
}

final class KeyRouter {
    private let keys=MediaKeys()
    private let chords=MasterShortcuts()
    private var lastAttempt:TimeInterval = -10
    var onStep:((Int)->Void)? {
        didSet {keys.onStep=onStep;chords.onStep=onStep}
    }
    func sync(active:Bool, busy:Bool, wanted:Bool)->KeyMode {
        guard active && !busy && wanted else{
            keys.stop()
            chords.setEnabled(false)
            lastAttempt = -10
            return .inactive
        }
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastAttempt>=2 {
            lastAttempt=now
            if AXIsProcessTrusted() {_=keys.start()}
            else {keys.stop()}
        }
        if keys.enabled {
            chords.setEnabled(false)
            return .direct
        }
        return chords.setEnabled(true) ? .fallback : .conflict
    }
}
