import SwiftUI

@main
struct YuyinApp: App {
    @StateObject private var app = AppModel()
    init() {
        SnapTool.runIfAsked()
        if let v = Config.argText("-setlang"), AppLanguage.options.contains(v) { AppLanguage.set(v) }     // 测试用：-setlang system | zh-Hans | en，和在设置里点是一回事（下次打开生效）
        if ProcessInfo.processInfo.arguments.contains("-langclose") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { AppLanguage.closeToApply() } }   // 测试用：2 秒后走一遍「现在关掉」
    }
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app).environmentObject(app.pendant).environmentObject(app.store).environmentObject(app.context).environmentObject(app.dog)
                .environmentObject(ServerLink.shared)
                .tint(V5.accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppModel
    private var link: ServerLink { ServerLink.shared }      // 不订阅：它每次试地址都会变，订阅了整个 App 都跟着重画
    @State private var notice: String?
    var body: some View {
        TabView(selection: $app.tab) {
            CrpStatusHomeV2().tabItem { Label("状态", systemImage: "waveform") }.tag(0)
            CrpSummaryCalendarV2().tabItem { Label("总结", systemImage: "list.bullet") }.tag(1)
            SettingsView().tabItem { Label("全部", systemImage: "square.grid.2x2") }.tag(2)
        }
        .onAppear {
            link.onChange = { [store = app.store, context = app.context] in store.kick(); context.flush() }
            link.start()
            if !ProcessInfo.processInfo.arguments.contains("-shot") {      // 截图时不弹权限。一个接一个问：通知 → 健康（新加的几样）→ 日历
                Task { await Notifier.shared.askAsync(); await app.context.askNew() }
            }
            let args = ProcessInfo.processInfo.arguments           // 调试用：-pair <配对链接>，和点链接是一回事
            if let s = Config.argText("-tab"), let t = Int(s), (0...2).contains(t) { app.tab = t }   // 截图/冒烟测试：直接打开某一栏
            if args.contains("-tour") { Task { for t in [1, 2, 0] { try? await Task.sleep(nanoseconds: 3_400_000_000); withAnimation { app.tab = t } } } }   // 录演示用：每 3.4 秒换一栏，最后回到第一栏
            if let i = args.firstIndex(of: "-pair"), i + 1 < args.count { Task { notice = await link.pair(link: args[i + 1]); app.tab = 2 } }
        }
        .onOpenURL { url in                                   // 点了配对链接：yuyin://pair?u=…&c=…
            Task { notice = await link.pair(link: url.absoluteString); app.tab = 2 }
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("好") {} }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line.opacity(0.6), lineWidth: 0.8))
            .shadow(color: Color(red: 0.06, green: 0.1, blue: 0.2).opacity(0.08), radius: 8, y: 2)
    }
}
