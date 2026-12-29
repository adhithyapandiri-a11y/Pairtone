import Carbon.HIToolbox
import AppKit
import CoreAudio
import AudioToolbox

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

enum VolumeKey:Equatable {case step(Int),mute}
enum KeyMode:Equatable {case inactive,linked,fallback,arrowsOnly,conflict}

// Observe the selected output, not keyboard events. The linked speaker gets
// its master gain in hardware. All other outputs get it in the mix.
struct HardwareLevel:Equatable {
    var level:Int
    var muted:Bool
    init(_ level:Int,_ muted:Bool){self.level=level;self.muted=muted}
    init(_ mix:Mix){self.init(mix.level(.master),mix.muted(.master))}
    func starting(at saved:HardwareLevel)->HardwareLevel {
        HardwareLevel(min(level,saved.level),muted || saved.muted)
    }
}
struct SystemOutput:Equatable {
    let id:AudioObjectID
    let lane:Fader
    static func current(bluetooth:String?)->Self? {
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,
            mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var output:AudioObjectID=0,bytes:UInt32=4
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&bytes,&output)==0,output != 0 else{return nil}
        var kind:UInt32=0
        address.mSelector=kAudioDevicePropertyTransportType
        guard AudioObjectGetPropertyData(output,&address,0,nil,&bytes,&kind)==0 else{return nil}
        if kind==kAudioDeviceTransportTypeBuiltIn {return Self(id:output,lane:.mac)}
        guard let bluetooth else{return nil}
        address.mSelector=kAudioDevicePropertyDeviceUID
        var value:Unmanaged<CFString>?
        bytes=UInt32(MemoryLayout.size(ofValue:value))
        guard AudioObjectGetPropertyData(output,&address,0,nil,&bytes,&value)==0,
              let uid=value?.takeRetainedValue(),uid as String==bluetooth else{return nil}
        return Self(id:output,lane:.bluetooth)
    }
    private func property(_ key:AudioObjectPropertySelector)->AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:key,mScope:kAudioObjectPropertyScopeOutput,mElement:kAudioObjectPropertyElementMain)
    }
    func read()->HardwareLevel? {
        var volume=property(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var mute=property(kAudioDevicePropertyMute)
        var v:Float32=0,m:UInt32=0,size:UInt32=4
        var writable:DarwinBoolean=false
        guard AudioObjectIsPropertySettable(id,&volume,&writable)==0,writable.boolValue,
              AudioObjectIsPropertySettable(id,&mute,&writable)==0,writable.boolValue,
              AudioObjectGetPropertyData(id,&volume,0,nil,&size,&v)==0,(0...1).contains(v),
              AudioObjectGetPropertyData(id,&mute,0,nil,&size,&m)==0 else{return nil}
        return HardwareLevel(Int((v*100).rounded()),m != 0)
    }
    func write(_ next:HardwareLevel,from old:HardwareLevel)->Bool {
        var mute=property(kAudioDevicePropertyMute)
        var volume=property(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var m:UInt32=next.muted ? 1:0
        var v=Float32(next.level)/100
        if next.muted && !old.muted && AudioObjectSetPropertyData(id,&mute,0,nil,4,&m) != 0 {return false}
        if next.level != old.level && AudioObjectSetPropertyData(id,&volume,0,nil,4,&v) != 0 {return false}
        if !next.muted && old.muted && AudioObjectSetPropertyData(id,&mute,0,nil,4,&m) != 0 {return false}
        return true
    }
}

final class KeyRouter {
    private let chords=MasterShortcuts()
    private(set) var output:SystemOutput?
    private var last:HardwareLevel?
    private var failed:SystemOutput?
    private var settlingUntil=0.0
    private var pendingLink:SystemOutput?
    private var initialLimit:HardwareLevel?
    private var deadline=0.0
    var onKey:((VolumeKey)->Void)? {
        didSet {chords.onKey=onKey}
    }
    func write(_ next:HardwareLevel){
        guard let output,let old=last,next != old else{return}
        guard output.write(next,from:old) else{failed=output;self.output=nil;return}
        last=next
        settlingUntil=ProcessInfo.processInfo.systemUptime+0.2
    }
    func stop(){
        output=nil
        last=nil
        failed=nil
        pendingLink=nil
        chords.setEnabled(false)
    }
    func sync(bluetooth:String?,saved:HardwareLevel)->(KeyMode,HardwareLevel?){
        let device=SystemOutput.current(bluetooth:bluetooth)
        if device != failed {failed=nil}
        if device != pendingLink {pendingLink=nil}
        if let device,failed==nil,let level=device.read(){
            if output != device {
                // Keep software attenuation until the hardware confirms the
                // lower level. Some Bluetooth outputs apply writes later.
                let now=ProcessInfo.processInfo.systemUptime
                let initial=level.starting(at:saved)
                if pendingLink==device && initialLimit==saved {
                    if level != initial && now<deadline {return (.inactive,nil)}
                }else if initial != level && device.write(initial,from:level) {
                    pendingLink=device
                    initialLimit=saved
                    output=nil
                    deadline=now+1
                    chords.setEnabled(false)
                    return (.inactive,nil)
                }
                pendingLink=nil
                if initial==level {
                    output=device
                    last=initial
                    settlingUntil=0
                    chords.setEnabled(false)
                    return (.linked,initial)
                }
                failed=device
            }else{
                if last==level || ProcessInfo.processInfo.systemUptime<settlingUntil {return (.linked,nil)}
                last=level
                return (.linked,level)
            }
        }
        output=nil
        last=nil
        guard chords.setEnabled(true) else{return (.conflict,nil)}
        return (chords.hasMute ? .fallback:.arrowsOnly,nil)
    }
}
