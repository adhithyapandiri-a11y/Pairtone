import Cocoa
import SwiftUI

final class ReceiverModel:ObservableObject {
    @Published var state="Offline"
    @Published var detail="Use this Mac’s built-in speakers with Pairtone on another Mac on the same Wi-Fi."
    @Published var code=""
    let name:String = {
        let host=Host.current().localizedName ?? "Mac"
        var result=""
        for character in host.prefix(30) {
            if result.utf8.count+String(character).utf8.count>55 {break}
            result.append(character)
        }
        return result.isEmpty ? "Pairtone Mac" : result
    }()
    private let receiver=Receiver()
    private var activity:NSObjectProtocol?
    var active:Bool {state != "Offline" && state != "Stopped"}
    init(){
        receiver.status={ [weak self] state,detail in
            DispatchQueue.main.async {
                guard let self,self.active else{return}
                self.state=state
                self.detail=detail
                if state=="Stopped" {self.release()}
            }
        }
    }
    func start(){
        state="Starting…"
        detail="Allow local network access if macOS asks."
        code=PairCode.random()
        activity=ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,
                                                        reason:"Receive stereo playback")
        transport.async{[receiver,name,code] in receiver.start(name,code)}
    }
    private func release(){
        if let activity {ProcessInfo.processInfo.endActivity(activity)}
        activity=nil
        code=""
    }
    func stop(){
        transport.sync{[receiver] in receiver.stop()}
        state="Stopped"
        detail="Start again to get a new pairing code."
        release()
    }
}

struct ReceiverView:View {
    @ObservedObject var m:ReceiverModel
    var body:some View {
        VStack(spacing:18){
            HStack{
                Label("Pairtone",systemImage:"waveform")
                    .font(.system(size:18,weight:.bold,design:.rounded))
                Spacer()
                Text("Receiver").foregroundStyle(.secondary)
            }
            Image(systemName:m.state=="Receiving" ? "waveform.circle.fill":"hifispeaker.2.fill")
                .font(.system(size:45)).foregroundStyle(.mint).frame(width:90,height:90)
                .background(.ultraThinMaterial,in:Circle()).overlay(Circle().stroke(.white.opacity(0.22)))
            VStack(spacing:5){
                Text(m.state).font(.system(size:25,weight:.bold,design:.rounded))
                Text(m.name).foregroundStyle(.secondary).lineLimit(1)
            }
            if m.state=="Ready to pair" {
                Text(PairCode.display(m.code)).font(.system(size:21,weight:.medium,design:.monospaced))
                    .foregroundStyle(.mint).textSelection(.enabled).padding(12)
                    .background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:14))
            }
            Text(m.detail).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true).frame(minHeight:36)
            Button(m.active ? "Stop receiving":"Start receiving"){
                if m.active {m.stop()} else {m.start()}
            }.buttonStyle(.borderedProminent).controlSize(.large).tint(m.active ? .red:.teal)
            Text(m.active ? "Only share the code with a Mac you trust." : "Set a comfortable volume before connecting.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(26).frame(width:390,height:465)
        .background(LinearGradient(colors:[Color(red:0.04,green:0.22,blue:0.24),Color(red:0.06,green:0.08,blue:0.13)],startPoint:.topLeading,endPoint:.bottomTrailing))
        .environment(\.colorScheme,.dark)
    }
}

@main struct ReceiverApp:App {
    private let model=ReceiverModel()
    var body:some Scene {
        Window("Pairtone Receiver",id:"receiver"){
            ReceiverView(m:model)
                .onDisappear{model.stop()}
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)){_ in model.stop()}
        }.windowResizability(.contentSize).windowStyle(.hiddenTitleBar)
    }
}
