import ServiceManagement
import Cocoa
import SwiftUI
import CoreImage.CIFilterBuiltins

private let seafoam = Color(red:0.49,green:1,blue:0.86)
private let sky = Color(red:0.58,green:0.85,blue:1)
private let soft = Color.white.opacity(0.95)
private let amber = Color(red:1,green:0.81,blue:0.51)

/// Let the window server sample the real desktop behind each independent pane.
/// The edge and darkening layers never participate in hit testing.
private struct Pane: View {
    var radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius:radius, style:.continuous)
        let rim = AngularGradient(stops:[
            .init(color:.white.opacity(0.18),location:0),
            .init(color:.white.opacity(0.80),location:0.12),
            .init(color:.white.opacity(0.19),location:0.26),
            .init(color:.white.opacity(0.10),location:0.44),
            .init(color:.white.opacity(0.94),location:0.61),
            .init(color:.white.opacity(0.32),location:0.75),
            .init(color:.white.opacity(0.07),location:0.89),
            .init(color:.white.opacity(0.18),location:1)
        ],center:.center)
        ZStack {
            if solid {
                shape.fill(Color(red:0.12,green:0.14,blue:0.17))
            } else {
                if #available(macOS 26, *) {
                    Color.clear.glassEffect(.clear, in:shape).opacity(0.72)
                } else {
                    shape.fill(.ultraThinMaterial)
                }
                shape.fill(Color.black.opacity(contrast == .increased ? 0.82 : 0.66))
                shape.fill(LinearGradient(colors:[.white.opacity(0.06),.clear,.black.opacity(0.06)],
                                          startPoint:.topLeading,endPoint:.bottomTrailing))
            }
            shape.strokeBorder(.black.opacity(0.38),lineWidth:1)
            shape.inset(by:0.6).strokeBorder(rim,lineWidth:1.1)
            shape.inset(by:2.6).strokeBorder(rim,lineWidth:2.1).blur(radius:1.65).opacity(0.54)
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

private extension View {
    func pane(_ radius:CGFloat=28) -> some View {
        background { Pane(radius:radius) }
    }
    @ViewBuilder func lens<S:InsettableShape>(_ shape:S, tint:Color = .white.opacity(0.09)) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(),in:shape)
        } else {
            background(tint,in:shape)
                .overlay {shape.strokeBorder(.white.opacity(0.24)).allowsHitTesting(false)}
        }
    }
}

private struct Press: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration:Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? 0.95 : 1)
            .opacity(!enabled ? 0.42 : configuration.isPressed ? 0.75 : 1)
            .animation(still ? nil:.spring(duration:0.19,bounce:0.2),value:configuration.isPressed)
    }
}

// Use the native slider for keyboard, VoiceOver and precise pointer tracking.
// SwiftUI draws its track and thumb so the entire capsule remains interactive.
private struct Track: NSViewRepresentable {
    let label:String
    let value:Double
    let range:ClosedRange<Double>
    let inset:CGFloat
    let change:(Double)->Void
    @Environment(\.isEnabled) private var enabled

    final class Control: NSSlider {
        var inset:CGFloat=0
        var change:((Double)->Void)?
        override var intrinsicContentSize:NSSize {NSSize(width:NSView.noIntrinsicMetric,height:NSView.noIntrinsicMetric)}
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
        override func draw(_ dirtyRect:NSRect) {}
        override var isOpaque:Bool {false}
        override func mouseDown(with event:NSEvent) { track(event) }
        override func mouseDragged(with event:NSEvent) { track(event) }
        override func mouseUp(with event:NSEvent) { track(event) }
        private func track(_ event:NSEvent){
            guard isEnabled else{return}
            let pos=convert(event.locationInWindow,from:nil).x
            let fraction=min(1,max(0,(pos-inset)/max(1,bounds.width-inset*2)))
            doubleValue=(minValue + fraction*(maxValue-minValue)).rounded()
            changed()
        }
        override func keyDown(with event:NSEvent) {
            guard isEnabled else{return}
            switch event.keyCode {
            case 123,125: doubleValue=max(minValue,doubleValue-1)
            case 124,126: doubleValue=min(maxValue,doubleValue+1)
            default: super.keyDown(with:event);return
            }
            changed()
        }
        @objc func changed(){change?(doubleValue)}
    }
    func makeNSView(context:Context)->Control {
        let slider=Control()
        slider.target=slider
        slider.action = #selector(Control.changed)
        slider.isContinuous=true
        slider.setContentHuggingPriority(.defaultLow,for:.horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return slider
    }
    func updateNSView(_ slider:Control,context:Context){
        slider.minValue=range.lowerBound
        slider.maxValue=range.upperBound
        slider.doubleValue=value
        slider.setAccessibilityLabel(label)
        slider.change=change
        slider.inset=inset
        slider.isEnabled=enabled
    }
}

private struct LevelBar: View {
    let name:String
    let percent:Int
    let color:Color
    let muted:Bool
    let update:(Int)->Void
    var body:some View {
        GeometryReader { geo in
            let width=geo.size.width
            let span=max(1,width-16)
            let x=CGFloat(percent)/100*span
            let fill=muted ? Color.gray : color
            ZStack(alignment:.leading) {
                Capsule().fill(.black.opacity(0.33))
                Capsule().fill(LinearGradient(colors:[fill.opacity(0.87),fill],
                                              startPoint:.leading,endPoint:.trailing))
                    .frame(width:x+16)
                Capsule().strokeBorder(LinearGradient(colors:[.black.opacity(0.2),.white.opacity(0.35)],
                                                       startPoint:.top,endPoint:.bottom),lineWidth:0.8)
                Capsule().fill(.white)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.6)) }
                    .frame(width:16,height:19)
                    .shadow(color:.black.opacity(0.27),radius:2,y:1)
                    .offset(x:x)
            }.frame(height:13).frame(height:26)
        }
        .frame(height:26)
        .overlay {
            Track(label:name+" volume",value:Double(percent),range:0...100,inset:8){update(Int($0.rounded()))}
        }
    }
}

private struct AudioTile: View {
    @ObservedObject var m:Model
    let output:Fader
    var isMac:Bool {output == .mac}
    var name:String {isMac ? "Mac speakers" : m.name}
    var accent:Color {isMac ? seafoam : sky}
    var delay:Double {max(0,isMac ? m.offset : -m.offset)}
    var body:some View {
        let muted=m.mix.muted(output)
        let action=(muted ? "Unmute " : "Mute ")+name
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Button {m.toggleMute(output)} label:{
                    Image(systemName:muted ? "speaker.slash.fill" : isMac ? "laptopcomputer" : "hifispeaker.fill")
                        .font(.system(size:20,weight:.medium))
                        .foregroundStyle(muted ? amber : accent)
                        .frame(width:39,height:39)
                        .lens(Circle(),tint:(muted ? amber:accent).opacity(0.14))
                        .contentShape(Circle())
                }.buttonStyle(Press()).help(action).accessibilityLabel(action)
                Spacer()
                Text("\(m.mix.level(output))%")
                    .font(.system(size:24,weight:.semibold,design:.rounded).monospacedDigit())
                    .foregroundStyle(muted ? amber:.white)
            }.padding(.bottom,3)
            if !isMac && m.devices.count>1 {
                Menu {
                    ForEach(m.devices.compactMap{$0["uid"]},id:\.self){ uid in
                        Button(m.devices.first{$0["uid"]==uid}?["name"] ?? "Bluetooth speaker"){m.choose(uid)}
                    }
                } label:{Text(name).lineLimit(1)}.disabled(m.active || m.busy)
            } else {
                Text(name).font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.84).help(name)
            }
            Text(muted ? "Muted" : delay>0.049 ? String(format:"+%.1f ms",delay):"0 ms")
                .font(.system(size:12,weight:.medium).monospacedDigit())
                .foregroundStyle(muted ? amber:soft)
            LevelBar(name:name,percent:m.mix.level(output),color:accent,muted:muted){m.setLevel(output,$0)}
        }
        .padding(.horizontal,17).padding(.top,15).padding(.bottom,11)
        .frame(maxWidth:.infinity)
        .pane().disabled(m.busy || m.selected.isEmpty)
    }
}

private struct TimingScale:View {
    @ObservedObject var m:Model
    var body:some View {
        Canvas { context,size in
            let mid=size.width/2, pitch=(mid-4)/20
            for i in -20...20 {
                let x=mid+CGFloat(i)*pitch
                let h:CGFloat=i==0 ? 22:i%5==0 ? 16:8
                let lit=Double(i)*m.offset>0 && abs(Double(i))<=abs(m.offset)/25
                context.fill(Path(roundedRect:CGRect(x:x-1,y:(size.height-h)/2,width:2,height:h),cornerRadius:1),
                             with:.color(i==0 ? .white : lit ? seafoam:.white.opacity(0.45)))
            }
            let x=mid+m.offset/25*pitch
            context.fill(Path(roundedRect:CGRect(x:x-2,y:1,width:4,height:size.height-2),cornerRadius:2),with:.color(seafoam))
        }
        .frame(height:28).contentShape(Rectangle())
        .overlay {
            Track(label:"Timing offset in milliseconds",value:m.offset,range:-500...500,inset:4){m.adjust($0)}
        }
    }
}

private struct RemoteTile:View {
    @ObservedObject var rooms:Rooms
    let room:Room
    private func set(_ edit:(inout Room)->Void){
        guard var next=rooms.members.first(where:{$0.id==room.id}) else{return}
        edit(&next)
        rooms.update(next)
    }
    var body:some View {
        VStack(spacing:8){
            HStack {
                Button {set{$0.muted.toggle()}} label:{
                    Image(systemName:room.muted ? "speaker.slash.fill":"laptopcomputer")
                        .foregroundStyle(room.muted ? amber:seafoam).font(.system(size:17))
                }.buttonStyle(Press()).disabled(!room.ready).accessibilityLabel((room.muted ? "Unmute ":"Mute ")+room.name).help("Toggle receiver mute")
                Text(room.name).lineLimit(1).fontWeight(.semibold).help(room.name)
                Spacer()
                Text(room.ready ? (room.muted ? "Muted":"\(room.level)%"):"Waiting").foregroundStyle(seafoam)
                if room.ready {
                    Button {rooms.remove(room.id)} label:{
                        Image(systemName:"xmark.circle").frame(width:24,height:24).contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Disconnect "+room.name).help("Disconnect")
                }
            }
            if !room.ready {
                HStack {
                    Text("Wants to join").foregroundStyle(soft)
                    Spacer()
                    Button("Decline"){rooms.remove(room.id)}.buttonStyle(.plain)
                    Button {set{$0.ready=true}} label:{
                        Text(rooms.live ? "Admit to live audio":"Admit").fontWeight(.semibold)
                            .padding(.horizontal,12).frame(height:30).lens(Capsule(),tint:Color.teal.opacity(0.76))
                            .contentShape(Capsule())
                    }.buttonStyle(Press())
                }
            }else{
                HStack{
                    Label(room.contributing ? "Sharing audio" : room.allowed ? "Can share audio":"Listen only",
                          systemImage:room.contributing ? "waveform":"person")
                        .foregroundStyle(room.contributing ? seafoam:soft)
                    Spacer()
                    Toggle("Allow sharing",isOn:Binding(get:{room.allowed},set:{v in set{$0.allowed=v}}))
                        .toggleStyle(.switch).controlSize(.small).tint(seafoam)
                        .accessibilityLabel("Allow "+room.name+" to share audio")
                }.font(.system(size:12,weight:.medium))
                LevelBar(name:room.name,percent:room.level,color:seafoam,muted:room.muted){level in set{$0.level=level}}
                HStack {
                    if let gap=room.checkedGap {
                        Text(String(format:"Δ %.1f ms",abs(gap))).foregroundStyle(seafoam)
                            .help("Measured gap at the sending Mac’s microphone")
                    }else{Text("Timing").foregroundStyle(soft)}
                    Button {set{$0.trim=0}} label:{Text(String(format:"%+d ms",room.trim)).monospacedDigit()}.buttonStyle(.plain).help("Reset timing")
                    Slider(value:Binding(get:{Double(room.trim)},set:{value in set{$0.trim=Int(value)}}),in:-150...150,step:1)
                        .tint(seafoam).controlSize(.small).accessibilityLabel("Delay in milliseconds")
                    Stepper("Adjust delay",value:Binding(get:{room.trim},set:{value in set{$0.trim=value}}),in:-150...150)
                        .labelsHidden().controlSize(.small)
                }.font(.system(size:12))
            }
        }.padding(16).pane(22)
    }
}

private struct WebInvite:View {
    let code:String
    private final class InviteState:ObservableObject {
        @Published var copied=false
        let image:NSImage?
        init(_ code:String){image=WebInvite.qr(code)}
    }
    @StateObject private var state:InviteState
    init(code:String){
        self.code=code
        _state=StateObject(wrappedValue:InviteState(code))
    }
    static func link(_ code:String)->String {WebHost.site+"/#"+code}
    static func qr(_ code:String)->NSImage? {
        let filter=CIFilter.qrCodeGenerator()
        filter.message=Data(link(code).utf8)
        filter.correctionLevel="M"
        guard let image=filter.outputImage else{return nil}
        let scaled=image.transformed(by:CGAffineTransform(scaleX:6,y:6))
        guard let cg=CIContext().createCGImage(scaled,from:scaled.extent) else{return nil}
        return NSImage(cgImage:cg,size:scaled.extent.size)
    }
    var body:some View {
        HStack(spacing:16) {
            if let image=state.image {
                Image(nsImage:image).resizable().interpolation(.none).frame(width:116,height:116)
                    .padding(16).background(.white,in:RoundedRectangle(cornerRadius:14))
                    .accessibilityLabel("Scan to join this web room")
            }
            VStack(alignment:.leading,spacing:10) {
                Text("Scan to join").font(.headline).foregroundStyle(.white)
                SwiftUI.Link("pairtone.vercel.app",destination:URL(string:Self.link(code))!)
                    .foregroundStyle(seafoam).font(.system(size:12))
                Button {
                    NSPasteboard.general.clearContents()
                    state.copied=NSPasteboard.general.setString(Self.link(code),forType:.string)
                } label:{Label(state.copied ? "Copied":"Copy invite",systemImage:state.copied ? "checkmark":"doc.on.doc")}
                .buttonStyle(.bordered).task(id:state.copied){
                    if state.copied {try? await Task.sleep(for:.seconds(2));state.copied=false}
                }
            }
        }
    }
}

private struct WiFiView:View {
    @ObservedObject var m:Model
    @ObservedObject var rooms:Rooms
    var body:some View {
        VStack(spacing:9) {
            if rooms.webOpen {
                webRoom
            }else if !m.checkingGroup {
                VStack(alignment:.leading,spacing:9) {
                    HStack{
                        Label(rooms.members.isEmpty ? "Host a room":"Room · \(rooms.members.count)/4",systemImage:"person.2.fill")
                            .font(.system(size:16,weight:.semibold))
                        Spacer()
                        if rooms.occupied {
                            Button("End room"){m.endRoom()}.buttonStyle(.plain).foregroundStyle(amber)
                        }
                    }
                    if !rooms.code.isEmpty {
                        HStack {
                            Text(rooms.code).tracking(6).font(.system(size:26,weight:.semibold,design:.monospaced))
                                .foregroundStyle(seafoam).textSelection(.enabled)
                            Spacer()
                            Button("Lock room"){rooms.lock()}.buttonStyle(.bordered)
                        }
                        Text("In Join, guests choose "+rooms.name+" and enter this code. It expires in 2 minutes.")
                            .fixedSize(horizontal:false,vertical:true)
                    } else if rooms.members.count<4 {
                        if rooms.members.isEmpty && !rooms.inviting {
                            Button {rooms.openWeb()} label:{
                                Label("Create web room",systemImage:"globe")
                                    .font(.system(size:14,weight:.semibold))
                                    .frame(maxWidth:.infinity,minHeight:39)
                                    .lens(Capsule(),tint:Color.teal.opacity(0.8)).contentShape(Capsule())
                            }.buttonStyle(Press())
                            Text("Up to 32 browsers, anywhere. Audio passes through a live relay. Listeners need only the code.")
                            Divider()
                            Text("Or invite up to four Macs on this Wi-Fi with the app.")
                        }
                        Button {rooms.invite()} label:{
                            Label(rooms.inviting ? "Opening…" : rooms.members.isEmpty ? "Create local room":"New invite code",
                                  systemImage:"person.badge.plus")
                                .font(.system(size:14,weight:.semibold))
                                .frame(maxWidth:.infinity,minHeight:39)
                                .lens(Capsule(),tint:Color.teal.opacity(0.8)).contentShape(Capsule())
                        }.buttonStyle(Press()).disabled(rooms.inviting)
                    }
                    if !rooms.notice.isEmpty {Text(rooms.notice).foregroundStyle(amber)}
                }.font(.system(size:12.5,weight:.medium)).foregroundStyle(soft)
                    .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(17).pane(23).disabled(m.busy)
            }
            if rooms.live || m.checkingGroup {sharingPanel}
            if !rooms.members.isEmpty {
                // One outer scroll view owns the panel. Keep all guest
                // controls at their natural heights, including pending guests.
                VStack(spacing:8){
                    ForEach(rooms.members.sorted{!$0.ready && $1.ready}){room in
                        RemoteTile(rooms:rooms,room:room)
                    }
                }.disabled(m.busy)
            }
            if !rooms.live && !m.checkingGroup && (rooms.available || !rooms.members.isEmpty) {sharingPanel}
        }
    }
    private var webRoom:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Label("Web room",systemImage:"globe").font(.system(size:16,weight:.semibold))
                Spacer()
                Button("End room"){m.endRoom()}.buttonStyle(.plain).foregroundStyle(amber)
            }
            if rooms.webCode.isEmpty {
                Label("Opening web room…",systemImage:"network")
            }else{
                HStack{
                    Text(rooms.webCode).tracking(5).font(.system(size:27,weight:.semibold,design:.monospaced))
                        .foregroundStyle(seafoam).textSelection(.enabled)
                    Spacer()
                    Button(rooms.webLocked ? "Unlock":"Lock room"){rooms.setWebLock(!rooms.webLocked)}
                        .buttonStyle(.bordered)
                }
                if !rooms.webLocked {WebInvite(code:rooms.webCode).id(rooms.webCode)}
                Label("\(rooms.listeners) of 32 listening",systemImage:"person.2")
                Text(rooms.webLocked ? "Locked. Current listeners stay connected." :
                     "Anyone with the code can join over the internet. Lock the room once everyone is in.")
                if !rooms.available {Text("Waiting for a listener before sharing.").foregroundStyle(seafoam)}
            }
        }.font(.system(size:13,weight:.medium)).foregroundStyle(soft)
            .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
            .padding(17).pane(23).disabled(m.busy)
    }
    private var sharingPanel:some View {
            VStack(alignment:.leading,spacing:10){
                if rooms.webOpen {
                    Text(rooms.live ? "Web listeners hear this Mac. Timing adjusts silently." :
                         "All listeners will hear this Mac’s system audio, including calls and alerts.")
                        .font(.system(size:12.5)).fixedSize(horizontal:false,vertical:true)
                }else if rooms.live || m.checkingGroup {
                    if m.checkingGroup {
                        Text("Keep the room quiet. The second pass checks each Mac against the sender.").foregroundStyle(soft)
                    }else if rooms.members.contains(where:{!$0.ready}){
                        Text("Admit or decline waiting guests before measuring.").foregroundStyle(amber)
                    }else if rooms.members.contains(where:{$0.contributing}){
                        Text("Guests are sharing audio. Ask them to pause sharing before measuring.").foregroundStyle(seafoam)
                    }else if !m.result.isEmpty && rooms.members.allSatisfy({$0.checkedGap != nil}) {
                        Label(m.result,systemImage:"checkmark.circle.fill").foregroundStyle(seafoam)
                    }else{
                        Text("Pause playback. The sender’s microphone listens for test tones from each Mac in this room.")
                    }
                    Button {
                        if m.checkingGroup {m.cancel()} else {m.measureGroup()}
                    } label:{
                        HStack(spacing:8){
                            if m.checkingGroup {ProgressView().controlSize(.small).accessibilityHidden(true)}
                            else{Image(systemName:"waveform.badge.mic")}
                            Text(m.groupTitle)
                            if m.checkingGroup && !m.cancelling {Text("Cancel").font(.caption)}
                        }.font(.system(size:14,weight:.semibold))
                            .frame(maxWidth:.infinity,minHeight:38)
                            .lens(Capsule(),tint:Color.teal.opacity(0.78)).contentShape(Capsule())
                    }.buttonStyle(Press())
                        .accessibilityLabel(m.checkingGroup && !m.cancelling ? "Cancel measurement":m.groupTitle)
                        .disabled(m.cancelling || (m.busy && !m.checkingGroup) || (!m.checkingGroup && !rooms.canMeasure))
                }else{
                    Text(!rooms.readyToShare ? "Admit or decline waiting guests before sharing." :
                         "Everyone in the room will hear this Mac’s audio, including calls and alerts.")
                        .font(.system(size:12.5)).fixedSize(horizontal:false,vertical:true)
                }
                if m.localOnly && m.active && !rooms.live {
                    Text("Local audio is still on. Pause before turning routing off to avoid a volume jump.").foregroundStyle(amber).fixedSize(horizontal:false,vertical:true)
                }
                if !m.error.isEmpty {Text(m.error).foregroundStyle(amber).fixedSize(horizontal:false,vertical:true)}
                if !m.checkingGroup {
                Button {
                    if rooms.live {m.stopSharing()} else {m.startSharing()}
                } label:{
                    Label(rooms.live ? "Stop sharing" : m.busy ? m.title : "Start sharing",systemImage:rooms.live ? "stop.fill":"waveform")
                        .font(.system(size:14,weight:.semibold)).frame(maxWidth:.infinity,minHeight:40)
                        .lens(Capsule(),tint:rooms.live ? Color.red.opacity(0.65):Color.teal.opacity(0.8))
                        .contentShape(Capsule())
                }.buttonStyle(Press()).disabled(m.busy || (!rooms.live && !rooms.readyToShare))
                }
                if rooms.available && !rooms.webOpen && !m.checkingGroup {
                    Text(m.selected.isEmpty || m.localOnly ? "This Mac + paired Macs":"This Mac + "+m.name+" + paired Macs")
                        .font(.caption).foregroundStyle(seafoam).lineLimit(1)
                }
            }.padding(17).pane(23)
    }
}

private struct ListenPanel:View {
    @ObservedObject var m:Model
    @ObservedObject var listener:ReceiverModel
    @ObservedObject var rooms:Rooms

    var body:some View {
        VStack(spacing:9){
            VStack(alignment:.leading,spacing:13){
                HStack {
                    Label(listener.active ? listener.host:"Join a room",systemImage:"person.2.fill")
                        .font(.system(size:18,weight:.semibold)).lineLimit(1)
                    Spacer()
                    if !listener.active && !m.active && !rooms.occupied {
                        Button {listener.detail="";listener.browse(false);listener.browse(true)} label:{Image(systemName:"arrow.clockwise")}
                            .buttonStyle(.plain).help("Refresh rooms").accessibilityLabel("Refresh rooms")
                    }
                }
                if listener.active {
                    Text(listener.detail).foregroundStyle(soft)
                    if listener.state == .playing {
                        Divider()
                        Label(listener.contributing ? "Sharing this Mac’s audio":listener.allowed ? "Sharing allowed":"Listen only",
                              systemImage:listener.contributing ? "waveform":"speaker.wave.2.fill")
                            .foregroundStyle(seafoam)
                        if listener.allowed {
                            Text("Everyone hears your system audio, including calls and alerts. Pause playback before stopping or leaving.")
                            Button {listener.share(!listener.contributing && !listener.opening)} label:{
                                Text(listener.opening ? "Cancel opening":listener.contributing ? "Stop my audio":"Share my audio")
                                    .frame(maxWidth:.infinity,minHeight:39)
                                    .lens(Capsule(),tint:listener.contributing ? Color.red.opacity(0.65):Color.teal.opacity(0.8))
                                    .contentShape(Capsule())
                            }.buttonStyle(Press())
                            if !listener.inputIssue.isEmpty {Text(listener.inputIssue).foregroundStyle(amber)}
                        }else{
                            Text("Ask the host to allow sharing if you want to play audio for everyone.").foregroundStyle(soft)
                        }
                    }
                    Button {listener.stop();listener.browse(true)} label:{
                        Label("Leave room",systemImage:"rectangle.portrait.and.arrow.right")
                            .frame(maxWidth:.infinity,minHeight:36).lens(Capsule())
                            .contentShape(Capsule()).foregroundStyle(amber)
                    }.buttonStyle(Press())
                }else if rooms.occupied {
                    Text("End your room in Host before joining another Mac.").foregroundStyle(amber)
                }else if m.active {
                    Text("Pause playback and turn off local routing above before joining.").foregroundStyle(amber)
                }else{
                    if let selected=listener.selection {
                        Menu {
                            ForEach(listener.choices){item in Button(item.name){listener.target=item.name;listener.code=""}}
                        } label:{Text(selected.name).lineLimit(1)}
                        HStack{
                            TextField("Host’s 4-digit code",text:$listener.code)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of:listener.code){_,v in listener.code=PairCode.clean(v)}
                                .onSubmit {m.startListening()}
                            Button("Join room"){m.startListening()}.buttonStyle(.borderedProminent)
                                .tint(.teal).disabled(!PairCode.valid(listener.code) || m.busy)
                        }
                    }else{
                        Text("On the other Mac, choose Host → Create room. Connect to the same Wi-Fi.")
                        if listener.notice.isEmpty {Label("Looking for rooms…",systemImage:"wifi").foregroundStyle(seafoam)}
                    }
                    if !listener.detail.isEmpty {Text(listener.detail).foregroundStyle(amber)}
                    if !listener.notice.isEmpty {Text(listener.notice).foregroundStyle(amber)}
                    Text("Joining shares your Mac’s name with the host. You start as a listener. Set a comfortable speaker volume first.")
                        .font(.system(size:12)).foregroundStyle(soft)
                }
            }.fixedSize(horizontal:false,vertical:true).padding(20).frame(maxWidth:.infinity,alignment:.leading).pane()
            HStack {
                Label("Built-in speakers",systemImage:"speaker.wave.2")
                Spacer()
                Button("Quit Pairtone"){NSApp.terminate(nil)}.buttonStyle(.plain).keyboardShortcut("q")
            }.padding(16).font(.system(size:12)).foregroundStyle(soft).pane(23)
        }
    }
}

struct Content: View {
    @ObservedObject var m:Model
    @ObservedObject var rooms:Rooms
    @ObservedObject var listener:ReceiverModel
    var dismiss:()->Void = {}
    var resize:(PanelMode,CGFloat)->Void
    // Header, segmented control, two gaps and outer padding.
    static let chromeHeight:CGFloat = 58 + 42 + 18 + 6
    var state:String {
        if m.stage==2 {return "Opening…"}
        if m.stage==5 {return "Stopping…"}
        guard m.active else{return "Off"}
        if m.mix.muted(.master) || m.mix.level(.master)==0 {return "Muted"}
        if rooms.live {return "Sharing"}
        if m.mix.gain(.mac)==0 && (m.localOnly || m.mix.gain(.bluetooth)==0) {return "Muted"}
        return m.hasPlayback ? "Playing":"On"
    }
    private var header:some View {
        HStack(spacing:10){
            Image(systemName:"waveform").font(.system(size:22,weight:.semibold)).foregroundStyle(seafoam)
            Text("Pairtone").font(.system(size:22,weight:.bold,design:.rounded))
            Spacer()
            if m.mode == .receive && !m.active {
                Label(listener.contributing ? "Sharing":listener.active ? listener.state.rawValue:"Join",
                      systemImage:listener.contributing ? "waveform":"arrow.down.circle").lineLimit(1)
                    .foregroundStyle(listener.active ? seafoam:soft)
            } else {
                Text(state).font(.system(size:13,weight:.medium)).foregroundStyle(m.active ? seafoam:soft)
                    .help(m.active && !m.hasPlayback ? "Waiting for playback. If sound is missing, check System Audio Recording access." : "Audio routing status")
                Toggle("Route audio",isOn:Binding(get:{m.active},set:{if $0 {m.start(calibrate:false)} else {m.manualStop()}}))
                    .toggleStyle(.switch).labelsHidden().tint(seafoam).disabled(m.busy)
            }
            Button(action:dismiss) {
                Image(systemName:"xmark").font(.system(size:12,weight:.bold)).frame(width:29,height:29)
                    .lens(Circle()).contentShape(Circle())
            }.buttonStyle(Press()).help("Close panel").accessibilityLabel("Close panel").keyboardShortcut("w")
        }.padding(.leading,20).padding(.trailing,14).frame(height:58).pane(29)
    }
    private var master:some View {
        let muted=m.mix.muted(.master)
        let action=muted ? "Unmute master":"Mute master"
        return VStack(spacing:0) {
            HStack(spacing:11){
            Button {m.toggleMute(.master)} label:{
                Image(systemName:muted ? "speaker.slash.fill":"speaker.wave.3.fill")
                    .font(.system(size:16)).frame(width:28,height:32).foregroundStyle(muted ? amber:.white)
                    .contentShape(Rectangle())
            }.buttonStyle(Press()).help(action).accessibilityLabel(action)
            Text("Master").fontWeight(.semibold)
            LevelBar(name:"Master",percent:m.mix.level(.master),color:.white,muted:muted){m.setLevel(.master,$0)}
            Text("\(m.mix.level(.master))%").font(.system(size:14,weight:.semibold,design:.rounded).monospacedDigit())
                .frame(width:43,alignment:.trailing).foregroundStyle(muted ? amber:.white)
            }.frame(height:55)
            if m.keyMode == .fallback || m.keyMode == .arrowsOnly || m.keyMode == .conflict {
                HStack(spacing:6) {
                    Text(m.keyMode == .fallback ? "⌃⌥↑ / ↓ / M" : m.keyMode == .arrowsOnly ? "⌃⌥↑ / ↓" : "Keys unavailable")
                    Spacer()
                    Text("System volume unavailable").foregroundStyle(soft)
                }.font(.system(size:12,weight:.semibold)).padding(.bottom,13)
            }
        }.padding(.horizontal,18).pane(28).disabled(m.busy || m.selected.isEmpty)
    }
    private func step(_ delta:Double)->some View {
        let tip=delta>0 ? "Delay the Mac by 1 ms":"Delay Bluetooth by 1 ms"
        return Button {m.adjust(m.offset.rounded()+delta)} label:{
            Image(systemName:delta>0 ? "plus":"minus").font(.system(size:14,weight:.semibold))
                .frame(width:32,height:32).lens(Circle()).contentShape(Circle())
        }.buttonStyle(Press()).help(tip).accessibilityLabel(tip)
    }
    private var timing:some View {
        VStack(spacing:8) {
            HStack{
                Label("Timing",systemImage:"waveform.path").font(.system(size:16,weight:.semibold))
                Spacer()
                Button("Reset"){m.adjust(0)}.buttonStyle(.plain).foregroundStyle(soft).disabled(m.offset==0)
            }
            HStack(spacing:13){step(-1); TimingScale(m:m); step(1)}
            HStack {
                Text("Delay Bluetooth")
                Spacer()
                Text("Delay Mac")
            }.font(.system(size:12,weight:.medium)).foregroundStyle(soft)
        }.disabled(m.busy || m.selected.isEmpty)
    }
    @ViewBuilder private var message:some View {
        if m.countdown>0 {
            HStack {
                Text("12 tones in \(m.countdown)s · Mac microphone")
                Spacer()
                Button("Skip test"){m.skipCheck()}.buttonStyle(.plain).foregroundStyle(seafoam)
            }
        } else if !m.error.isEmpty {
            Text(m.error).foregroundStyle(amber)
        } else if rooms.live {
            Text("Stop Wi-Fi sharing before measuring Bluetooth timing.")
        } else if m.selected.isEmpty {
            Text(m.pinned ? "Waiting for " + m.autoName + " to reconnect." : "Connect a Bluetooth speaker here, or choose Host or Join to play audio across Macs.")
        } else if !m.mix.canMeasure {
            Text("Unmute both speakers and master volume to measure timing.").foregroundStyle(amber)
        } else if m.stage==3 || m.stage==4 {
            Text("Keep the room quiet. The microphone turns off after the last test tone.")
        } else if m.stage==2 {
            Text("If macOS asks, allow system audio recording so Pairtone can route playback.")
        } else if !m.result.isEmpty {
            Label(m.result,systemImage:"checkmark.circle.fill").foregroundStyle(seafoam)
        } else {
            Text("Pause playback first. The Mac microphone listens for 12 tones over 13 seconds.")
        }
    }
    private var outputsBar:some View {
        HStack(spacing:6){
            Text(m.scanStatus.isEmpty ? "Audio outputs":m.scanStatus)
                .lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength:2)
            Button {m.rescan()} label:{
                Label("Refresh",systemImage:"arrow.clockwise")
                    .foregroundStyle(seafoam).padding(.vertical,5).contentShape(Rectangle())
            }.buttonStyle(Press()).accessibilityLabel("Refresh Bluetooth speakers")
                .help("Check for connected Bluetooth outputs, including mono devices")
                .disabled(m.busy)
        }.font(.system(size:12.5,weight:.semibold))
            .padding(.horizontal,18).padding(.vertical,3).pane(17)
    }
    private var unavailableSpeakers:some View {
        VStack(alignment:.leading,spacing:8){
            ForEach(m.outputs.unavailable){speaker in
                HStack {
                    Label(speaker.name,systemImage:"hifispeaker.fill")
                        .foregroundStyle(sky).lineLimit(1).help(speaker.name)
                    Spacer()
                    Text(speaker.mono ? "Connected · Mono" : "Stereo required").foregroundStyle(amber)
                }
                if speaker.usesMic {
                    Text("Using this speaker’s microphone can limit playback to mono. Switch the system input to the Mac microphone to restore stereo.")
                    Button {m.useMacMicrophone(for:speaker.id)} label:{
                        Label("Use Mac microphone",systemImage:"mic.fill")
                            .padding(.horizontal,14).frame(height:30)
                            .lens(Capsule(),tint:Color.teal.opacity(0.75)).contentShape(Capsule())
                    }.buttonStyle(Press()).disabled(m.busy)
                } else {
                    Text("Pairtone needs stereo. Close apps using this speaker’s microphone, then refresh. If it stays in mono, reconnect it.")
                }
            }
            if !m.inputError.isEmpty {Text(m.inputError).foregroundStyle(amber)}
        }.font(.system(size:12.5,weight:.medium)).foregroundStyle(soft)
            .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            .padding(16).pane()
    }
    private var availableSpeakers:some View {
        VStack(alignment:.leading,spacing:8){
            ForEach(m.devices.compactMap{$0["uid"]},id:\.self){uid in
                let speaker=m.devices.first{$0["uid"]==uid}?["name"] ?? "Bluetooth speaker"
                HStack {
                    Label(speaker,systemImage:"hifispeaker.fill").foregroundStyle(sky)
                        .lineLimit(1).help(speaker)
                    Spacer()
                    Button {m.addSpeaker(uid)} label:{
                        Label("Add",systemImage:"plus").padding(.horizontal,14).frame(height:30)
                            .lens(Capsule(),tint:Color.teal.opacity(0.75)).contentShape(Capsule())
                    }.buttonStyle(Press()).accessibilityLabel("Add "+speaker)
                        .disabled(m.busy || m.hasPlayback || rooms.live)
                }
            }
            Text(rooms.live ? "Stop sharing and pause playback to add a speaker." :
                 m.hasPlayback ? "Pause playback to add a speaker." :
                 "Add a connected speaker to play alongside this Mac.")
            if !m.error.isEmpty {Text(m.error).foregroundStyle(amber)}
        }
    }
    private var localStatus:some View {
        VStack(alignment:.leading,spacing:9){
            if m.busy {
                HStack {ProgressView().controlSize(.small);Text(m.title)}
                if m.stage==2 {Text("Allow system audio recording if macOS asks.")}
            } else if m.active && !m.devices.isEmpty {
                availableSpeakers
            } else if !m.error.isEmpty {
                Text(m.error).foregroundStyle(amber)
                if m.permission {
                    Button("Open Privacy & Security"){
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!)
                    }.buttonStyle(.plain).foregroundStyle(seafoam)
                }
            } else if m.active {
                Label(rooms.live ? (rooms.webOpen ? "Sharing with web listeners":"Sharing with paired Macs") : "Routing to this Mac",systemImage:"speaker.wave.2")
                    .foregroundStyle(seafoam)
                Text("Pause playback before turning routing off. macOS will resume at its own volume.")
            } else {
                Text(m.outputs.unavailable.isEmpty ?
                     "Turn on the switch above to play through this Mac. Connect a Bluetooth speaker to use both outputs." :
                     "You can use the Mac speakers while waiting for stereo.")
            }
        }.font(.system(size:12.5,weight:.medium)).foregroundStyle(soft)
            .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            .padding(16).pane()
    }
    private var measure:some View {
        VStack(spacing:10) {
            timing
            Divider().overlay(.white.opacity(0.15))
            message.font(.system(size:12.5,weight:.medium)).foregroundStyle(soft)
                .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            Button {
                if m.busy {m.cancel()} else {m.start(calibrate:true)}
            } label:{
                HStack(spacing:8){
                    if m.busy {ProgressView().controlSize(.small)}
                    else {Image(systemName:"waveform.badge.mic")}
                    Text(m.title)
                    if (m.stage==3 || m.stage==4) && !m.cancelling {Text("Cancel").font(.caption)}
                }.font(.system(size:14,weight:.semibold)).frame(maxWidth:.infinity,minHeight:40)
                    .lens(Capsule(),tint:Color(red:0.04,green:0.55,blue:0.46).opacity(0.83))
                    .contentShape(Capsule())
            }.buttonStyle(Press()).disabled(rooms.live || m.selected.isEmpty || !m.mix.canMeasure || (m.busy && m.stage != 3 && m.stage != 4) || m.cancelling)
            if m.permission {
                Button("Open Privacy & Security"){
                    NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!)
                }.buttonStyle(.plain).foregroundStyle(seafoam)
            }
        }.padding(.horizontal,19).padding(.vertical,16).pane()
    }
    private func setting(_ title:String, _ symbol:String, _ binding:Binding<Bool>)->some View {
        HStack {
            Image(systemName:symbol).frame(width:20).foregroundStyle(soft)
            Text(title).lineLimit(1)
            Spacer()
            Toggle(title,isOn:binding).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(seafoam)
        }
    }
    private var softwareUpdate: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return VStack(alignment:.leading,spacing:5) {
            HStack {
                Image(systemName:"arrow.down.circle").frame(width:20).foregroundStyle(soft)
                Text("Pairtone " + version)
                Spacer()
                Button("Check for Updates…",action:m.checkForUpdates)
                    .buttonStyle(.plain).foregroundStyle(seafoam)
                    .disabled(!m.canCheckForUpdates || m.updateHint != nil)
                    .help("Check GitHub for a signed update and choose when to install it.")
            }
            if let hint=m.updateHint {
                Text(hint).font(.system(size:11.5)).foregroundStyle(soft)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    private var options:some View {
        VStack(spacing:10) {
            if !m.localOnly || m.pinned {
            setting("Auto-sync "+m.targetLabel,"arrow.triangle.2.circlepath",Binding(get:{m.pinned},set:{m.setAutomatic($0)}))
                .disabled(m.busy || (m.selected.isEmpty && !m.pinned))
            if m.pinned {
                setting("Check with tones on reconnect","waveform",Binding(get:{m.verify},set:{m.setVerify($0)})).disabled(m.busy)
            }
            }
            setting("Link Master to macOS volume","speaker.wave.2",Binding(get:{m.useKeys},set:{m.useKeys=$0}))
                .help("Volume keys and Master change the selected output. Starts at the quieter volume and keeps it when routing ends.")
            if m.useKeys {
                Text("Starts at the quieter level. System volume changes stay after routing stops.")
                    .font(.system(size:11.5)).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
            setting("Open at login","power",Binding(get:{m.login},set:{m.setLogin($0)}))
            if !m.loginIssue.isEmpty {
                Button(m.loginIssue){SMAppService.openSystemSettingsLoginItems()}.foregroundStyle(amber).buttonStyle(.plain)
            }
            softwareUpdate
            Divider().overlay(.white.opacity(0.15))
            HStack{
                Button {
                    NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                } label:{Label("Sound settings",systemImage:"slider.horizontal.3")}
                Spacer()
                Button("Quit Pairtone"){NSApp.terminate(nil)}.keyboardShortcut("q")
            }.buttonStyle(.plain).foregroundStyle(soft).font(.system(size:12,weight:.medium))
        }.padding(.horizontal,19).padding(.vertical,15).pane()
    }
    private var tabContents:some View {
        VStack(spacing:9) {
            if m.mode == .receive {
                ListenPanel(m:m,listener:listener,rooms:rooms)
            } else {
                master
                if m.mode == .send {
                    WiFiView(m:m,rooms:rooms)
                } else {
                    outputsBar
                    if !m.outputs.unavailable.isEmpty {unavailableSpeakers}
                    if m.localOnly {
                        AudioTile(m:m,output:.mac)
                        localStatus
                    }else{
                        HStack(spacing:9){AudioTile(m:m,output:.mac); AudioTile(m:m,output:.bluetooth)}
                        measure
                    }
                    options
                }
            }
        }
        .frame(width:386)
        .fixedSize(horizontal:false,vertical:true)
    }
    var body:some View {
        VStack(spacing:9){
            header
            Picker("Pairtone mode",selection:Binding(get:{m.mode},set:{ next in
                var change=Transaction(animation:nil)
                change.disablesAnimations=true
                withTransaction(change){m.selectMode(next)}
            })){
                Text("Speakers").tag(PanelMode.speakers)
                Text(rooms.live ? "Hosting":"Host").tag(PanelMode.send)
                Text("Join").tag(PanelMode.receive)
            }.pickerStyle(.segmented).labelsHidden().disabled(m.busy || listener.active)
                .frame(maxWidth:.infinity).padding(.horizontal,16).frame(height:42).pane(21)
                .help(listener.active ? "Leave the room to change modes.":"Select how this Mac plays audio.")
            // Never scroll or vertically center the header during a size change.
            // Each tab owns its scroll position and replaces the last one immediately.
            ScrollView(.vertical) {
                tabContents
                    .onGeometryChange(for:CGFloat.self,of:{ $0.size.height }) { height in
                        resize(m.mode,Self.chromeHeight+height)
                    }
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(m.mode)
            .transition(.identity)
            .frame(maxHeight:.infinity,alignment:.top)
        }
        .padding(3).frame(width:392,alignment:.top)
        .foregroundStyle(Color.white).font(.system(size:13,weight:.medium))
        .environment(\.colorScheme,.dark)
    }
}

struct VolumeFeedback:View {
    let percent:Int
    let muted:Bool
    var body:some View {
        HStack(spacing:10) {
            Image(systemName:muted || percent==0 ? "speaker.slash.fill" : percent<35 ? "speaker.wave.1.fill" : percent<70 ? "speaker.wave.2.fill":"speaker.wave.3.fill")
                .frame(width:23)
            Text(muted ? "Muted" : "Pairtone").fontWeight(.semibold)
            ZStack(alignment:.leading){
                Capsule().fill(.white.opacity(0.24))
                Capsule().fill(muted ? amber:seafoam).frame(width:CGFloat(percent))
            }.frame(width:100,height:7)
            Text("\(percent)%").monospacedDigit().frame(width:40,alignment:.trailing)
        }.font(.system(size:13)).foregroundStyle(.white)
        .padding(.horizontal,18).frame(width:300,height:48).pane(24)
        .environment(\.colorScheme,.dark)
    }
}

final class FeedbackPanel {
    private let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:300,height:48),
                                styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private let host=NSHostingView(rootView:VolumeFeedback(percent:0,muted:false))
    private var hide:DispatchWorkItem?
    init(){
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque=false
        panel.hasShadow=false
        panel.ignoresMouseEvents=true
        panel.hidesOnDeactivate=false
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.contentView=host
    }
    func show(_ mix:Mix){
        guard let screen=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main else{return}
        hide?.cancel()
        host.rootView=VolumeFeedback(percent:mix.level(.master),muted:mix.muted(.master))
        let frame=screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x:frame.midX-150,y:frame.maxY-64))
        panel.orderFrontRegardless()
        let dismiss=DispatchWorkItem{[weak self] in self?.panel.orderOut(nil)}
        hide=dismiss
        DispatchQueue.main.asyncAfter(deadline:.now()+1.15,execute:dismiss)
    }
}
