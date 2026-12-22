import AVFoundation
import EventKit
import SwiftUI
import UserNotifications

/// 设备、记录工具与偏好设置。诊断仅在打开时请求。
struct SettingsView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var link: ServerLink
    @EnvironmentObject var context: ContextCollector
    @EnvironmentObject var pendant: Pendant
    @ObservedObject private var watch = WatchLink.shared
    @AppStorage("finish") private var finish = "white"
    @AppStorage("push_card") private var pushCard = true
    @AppStorage("push_dev") private var pushDev = true
    @StateObject private var obs = ObsModel()
    @StateObject private var rhythm = RhythmModel()
    @State private var showObs = Config.argText("-open") == "obs"
    @State private var hub: Hub?
    @State private var marked = false
    @State private var marking = false
    @State private var markFailed = false
    enum Hub: String, Identifiable { case center, rhythm, insights; var id: String { rawValue } }
    /// 截图、调试用：启动参数 -open src | push | ai | voice | asr | home | keep | about | hw | lang | obs 直接进那一页。
    @State private var path: [String] = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-open"), i + 1 < a.count, a[i + 1] != "obs" else { return [] }
        return [["svc": "home", "eng": "asr"][a[i + 1]] ?? a[i + 1]]
    }()
    static let finishes: [(String, String, Color)] = [("white", String(localized: "陶瓷白"), Color(red: 0.95, green: 0.945, blue: 0.925)), ("titanium", String(localized: "原色钛"), Color(red: 0.72, green: 0.69, blue: 0.65)),
                                                     ("silver", String(localized: "银色铝"), Color(red: 0.84, green: 0.86, blue: 0.89)), ("black", String(localized: "深空黑"), Color(red: 0.17, green: 0.18, blue: 0.22)),
                                                     ("midnight", String(localized: "午夜蓝"), Color(red: 0.15, green: 0.21, blue: 0.33)), ("ceramicblack", String(localized: "陶瓷黑"), Color(red: 0.27, green: 0.26, blue: 0.26))]

    private var voiceText: String {
        switch link.voiceEnrolled { case true?: return String(localized: "已认识"); case false?: return String(localized: "还没教"); default: return "" }
    }
    private var sourcesOn: Int { SourcesView.items.filter { $0.key == "audio" || !ContextCollector.off($0.key) }.count }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Text("全部")
                        .font(CrpStyle.pageTitle)
                        .foregroundStyle(V5.ink)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                Section("常用") {
                    Button { hub = .center } label: { SettingRow(icon: "iphone.radiowaves.left.and.right", color: V5.accent, title: "设备中心", chevron: true) }
                    Button { hub = .rhythm } label: { SettingRow(icon: "waveform.path.ecg", color: V5.green, title: "节律", chevron: true) }
                    Button { markNow() } label: { SettingRow(icon: "bookmark.fill", color: V5.blue, title: "标记此刻", value: marked ? String(localized: "已标记") : "") }.disabled(marking)
                    Button { hub = .insights } label: { SettingRow(icon: "bookmark.square", color: V5.accent, title: "洞察与灵感", chevron: true) }
                }.listRowBackground(V5.card)
                Section("提醒与偏好") {
                    NavigationLink(value: "ai") { SettingRow(icon: "slider.horizontal.3", color: V5.accent, title: "总结与筛选") }
                    NavigationLink(value: "push") { SettingRow(icon: "bell.fill", color: .red, title: "通知", value: pushCard || pushDev ? String(localized: "要紧的才推") : String(localized: "关了")) }
                }.listRowBackground(V5.card)
                Section("采集与识别") {
                    NavigationLink(value: "src") { SettingRow(icon: "square.stack.3d.up.fill", color: V5.blue, title: "数据来源", value: String(localized: "\(sourcesOn) 项在记")) }
                    NavigationLink(value: "voice") { SettingRow(icon: "person.wave.2", color: V5.green, title: "我的声音", value: voiceText) }
                    NavigationLink(value: "asr") { SettingRow(icon: "waveform", color: .purple, title: "转录引擎", value: link.engine == "fast" ? String(localized: "SenseVoice · 快") : String(localized: "Qwen3 · 更准")) }
                }.listRowBackground(V5.card)
                Section {
                    NavigationLink(value: "hw") { SettingRow(icon: "dot.radiowaves.left.and.right", color: V5.accent, title: "硬件", value: watch.state == .paired ? String(localized: "吊坠 · 手表") : String(localized: "吊坠")) }
                    NavigationLink(value: "home") { SettingRow(icon: "house.fill", color: .gray, title: "家里的电脑", value: link.summary.0, dot: [Color.green, .orange, .red][link.summary.1]) }
                    Toggle(isOn: $link.cellularOK) { SettingRow(icon: "antenna.radiowaves.left.and.right", color: .green, title: "用流量上传") }
                    NavigationLink(value: "keep") { SettingRow(icon: "archivebox.fill", color: .brown, title: "原始声音留多久", value: link.retainDays.map { String(localized: "\($0) 天") } ?? String(localized: "一直留着")) }
                    VStack(alignment: .leading, spacing: 10) {
                        SettingRow(icon: "paintbrush.fill", color: .cyan, title: "3D 吊坠外观", value: Self.finishes.first { $0.0 == finish }?.1 ?? "")
                        HStack(spacing: 0) {
                            ForEach(Self.finishes, id: \.0) { f in
                                Button { finish = f.0; UIImpactFeedbackGenerator(style: .light).impactOccurred() } label: {
                                    Circle().fill(f.2).frame(width: 30, height: 30)
                                        .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                                        .padding(3).overlay(Circle().strokeBorder(finish == f.0 ? V5.accent : .clear, lineWidth: 2))
                                }.buttonStyle(.plain).frame(maxWidth: .infinity, minHeight: 44)
                                .accessibilityLabel(Text(f.1)).accessibilityAddTraits(finish == f.0 ? .isSelected : [])
                            }
                        }
                    }.padding(.vertical, 4)
                    Button { showObs = true } label: { SettingRow(icon: "chart.bar", color: V5.accent, title: "录音与同步详情", chevron: true) }
                    NavigationLink(value: "lang") { SettingRow(icon: "globe", color: V5.blue, title: "语言", value: AppLanguage.name(AppLanguage.choice)) }
                    NavigationLink(value: "about") { SettingRow(icon: "info", color: .gray, title: "关于与演示", value: AboutView.version) }
                } header: { Text("硬件、传输与外观") }
                .listRowBackground(V5.card)
            }
            .listSectionSpacing(16)
            .scrollContentBackground(.hidden)
            .background(V5Background())
            .navigationTitle("全部").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { p in
                Group {
                    switch p {
                    case "src": SourcesView()
                    case "push": PushView()
                    case "ai": FocusRulesView()
                    case "voice": VoiceView()
                    case "asr": EngineView()
                    case "home": ServiceView()
                    case "keep": KeepView()
                    case "hw": HardwareView()
                    case "lang": LanguageView()
                    default: AboutView()
                    }
                }.scrollContentBackground(.hidden).background(V5Background()).toolbar(.visible, for: .navigationBar)
            }
            .sheet(isPresented: $showObs) { ObservabilitySheet(m: obs).presentationDetents([.large]) }
            .sheet(item: $hub) { h in
                Group {
                    switch h {
                    case .center:
                        DeviceCenterView(day: app.todayData).task { await app.refreshToday() }
                    case .rhythm:
                        RhythmSheet(model: rhythm)
                    case .insights:
                        NavigationStack {
                            SummaryV5View()
                                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("完成") { hub = nil } } }
                                .navigationTitle("洞察与灵感").navigationBarTitleDisplayMode(.inline)
                        }
                    }
                }.presentationDetents([.large]).presentationDragIndicator(.visible)
            }
            .task { if !Config.demo { await link.refreshConfig() } }
            .alert("标记失败，请检查连接", isPresented: $markFailed) { Button("好") {} }
        }
    }

    private func markNow() {
        guard !marking else { return }
        marking = true
        let t = nowMs()
        Task {
            defer { marking = false }
            do {
                if !Config.demo {
                    let ack = try await Server.call("/v1/marks", method: "POST", json: ["device": Config.deviceID, "t": t])
                    guard ack["ok"] as? Bool == true else { markFailed = true; return }
                }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                marked = true
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                marked = false
            } catch { markFailed = true }
        }
    }
}

// MARK: 数据来源：14 样，按「吊坠 / 手机 / 手表」分组，每样一个开关（12-01 用户定的「下一批全接」）

struct SourcesView: View {
    struct Item { let group: String, key: String, icon: String, color: Color, title: String, sub: String; var new = false }
    static let items: [Item] = [
        Item(group: "吊坠 DevKit 1", key: "audio", icon: "mic.fill", color: .tint, title: String(localized: "声音"), sub: String(localized: "一直在录，转成文字、认出是谁说的")),
        Item(group: "手机", key: "loc", icon: "location.fill", color: .green, title: String(localized: "位置和路线"), sub: String(localized: "走过的路、在哪停留；停下时省电")),
        Item(group: "手机", key: "motion", icon: "figure.walk", color: .green, title: String(localized: "移动方式"), sub: String(localized: "静止、走路、驾乘、骑车")),
        Item(group: "手机", key: "wifi", icon: "wifi", color: .green, title: String(localized: "Wi-Fi 名字"), sub: String(localized: "分清家、公司、咖啡店，室内比定位准"), new: true),
        Item(group: "手机", key: "conn", icon: "headphones", color: .green, title: String(localized: "连着什么"), sub: String(localized: "耳机、车载蓝牙、在不在充电"), new: true),
        Item(group: "手机", key: "cal", icon: "calendar", color: .green, title: String(localized: "日历"), sub: String(localized: "标题、时间、参会人，对得上就直接用"), new: true),
        Item(group: "Apple Watch", key: "hr", icon: "heart.fill", color: .red, title: String(localized: "心率"), sub: String(localized: "压力和身体状态")),
        Item(group: "Apple Watch", key: "hrv", icon: "waveform.path.ecg", color: .red, title: String(localized: "心率变异性"), sub: String(localized: "压力和恢复")),
        Item(group: "Apple Watch", key: "sleep", icon: "bed.double.fill", color: .indigo, title: String(localized: "睡眠"), sub: String(localized: "入睡、起床、各阶段（要戴着睡）"), new: true),
        Item(group: "Apple Watch", key: "work", icon: "figure.run", color: .orange, title: String(localized: "锻炼"), sub: String(localized: "攀岩、跑步、打球自动成一段"), new: true),
        Item(group: "Apple Watch", key: "noise", icon: "ear.fill", color: Color(red: 0.96, green: 0.62, blue: 0.04), title: String(localized: "环境噪音"), sub: String(localized: "吵不吵，解释哪段转写不准"), new: true),
        Item(group: "Apple Watch", key: "temp", icon: "thermometer.medium", color: .pink, title: String(localized: "手腕温度"), sub: String(localized: "睡觉时测，看身体变化"), new: true),
        Item(group: "Apple Watch", key: "sun", icon: "sun.max.fill", color: .yellow, title: String(localized: "日照时间"), sub: String(localized: "在户外待了多久"), new: true),
        Item(group: "Apple Watch", key: "spo2", icon: "drop.fill", color: .cyan, title: String(localized: "血氧"), sub: String(localized: "睡觉时的血氧"), new: true),
    ]
    @EnvironmentObject var context: ContextCollector
    @AppStorage("trackSaver") private var trackSaver = true
    @State private var tick = 0                       // 开关存在 UserDefaults 里：改了让界面重画
    @State private var calDenied = EKEventStore.authorizationStatus(for: .event) == .denied

    var body: some View {
        List {
            ForEach(["吊坠 DevKit 1", "手机", "Apple Watch"], id: \.self) { g in
                Section(Self.groupName(g)) {
                    ForEach(Self.items.filter { $0.group == g }, id: \.key) { x in
                        row(x)
                        if x.key == "loc" && !ContextCollector.off("loc") {
                            Toggle(isOn: Binding(get: { trackSaver }, set: { trackSaver = $0; context.refreshLocation() })) { TwoLine(title: "停下时省电", sub: "原地停 3 分钟后少用 GPS，重新出发的头几十米会粗一些") }.padding(.leading, 44)
                        }
                    }
                }
            }
        }
        .id(tick)
        .navigationTitle("数据来源").navigationBarTitleDisplayMode(.inline)
    }

    /// 分组名：items 里的 group 是固定的中文，只在显示时翻译
    static func groupName(_ g: String) -> String {
        switch g {
        case "吊坠 DevKit 1": return String(localized: "吊坠 DevKit 1")
        case "手机": return String(localized: "手机")
        default: return g
        }
    }

    private func status(_ k: String) -> String? {
        switch k {
        case "audio": return String(localized: "在设备页暂停")
        case "loc": return context.locationDenied ? String(localized: "权限被关了") : context.place
        case "motion": return context.motionNow.map { displayName(moveName($0) ?? "静止") }
        case "wifi": return context.wifiBlocked ? String(localized: "连着 Wi-Fi，但还读不到名字（要等下一版开权限）") : context.wifiNow ?? String(localized: "现在没连 Wi-Fi")
        case "conn": return context.connNow
        case "cal": return calDenied ? String(localized: "权限被关了，去 iPhone 设置打开") : context.calToday.map { String(localized: "今天 \($0) 件") }
        case "hr": return context.heart.map { String(localized: "\($0) 次/分") }
        default: return context.latest[k].map { String(localized: "最新 \(Self.ago($0))") }
        }
    }
    static func ago(_ d: Date) -> String {
        let m = Int(Date().timeIntervalSince(d) / 60)
        if m < 2 { return String(localized: "刚刚") }
        if m < 60 { return String(localized: "\(m) 分钟前") }
        let hm = clock(Int(d.timeIntervalSince1970 * 1000))
        if Calendar.current.isDateInToday(d) { return String(localized: "今天 \(hm)") }
        if Calendar.current.isDateInYesterday(d) { return String(localized: "昨天 \(hm)") }
        return L10n.date(d, zh: "M月d日", en: "MMMd")
    }

    @ViewBuilder private func row(_ x: Item) -> some View {
        let on = x.key == "audio" || !ContextCollector.off(x.key)
        HStack(spacing: 12) {
            Image(systemName: x.icon).font(.system(.body, weight: .semibold)).foregroundStyle(.white).frame(width: 30, height: 30).background(V5.accent, in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(x.title)

                }
                if on, let st = status(x.key) { Text(st).font(.system(.callout, weight: .medium)).foregroundStyle(warn(x.key) ? Color.orange : Color.tint) }
            }
            Spacer(minLength: 6)
            if x.key == "audio" { EmptyView() }
            else { Toggle("", isOn: Binding(get: { on }, set: { set(x.key, $0) })).labelsHidden() }
        }
    }

    /// 状态那行要不要标橙色：权限被关了（以前按字里有没有「权限」判断，换成英文就不灵了）
    private func warn(_ k: String) -> Bool {
        switch k {
        case "loc": return context.locationDenied
        case "wifi": return context.wifiBlocked
        case "cal": return calDenied
        default: return false
        }
    }

    private func set(_ k: String, _ on: Bool) {
        UserDefaults.standard.set(!on, forKey: k + "Off")
        tick += 1
        switch k {
        case "loc": if on { context.askLocation() } else { context.refreshLocation() }
        case "motion": if on { context.pullMotion() }
        case "wifi": if on { context.pullWifi() }
        case "conn": if on { context.pullConn() }
        case "cal": if on { Task { await context.askCalendar(); calDenied = EKEventStore.authorizationStatus(for: .event) == .denied; tick += 1 } } else { context.calToday = nil }
        default: if on { context.askHealth() }
        }
    }
}

// MARK: 通知（用户 12-01 定的：要紧的总结卡片 + 设备红色问题都推；夜里 23–7 静音；每天最多 3 条）

struct PushView: View {
    @AppStorage("push_card") private var card = true
    @AppStorage("push_dev") private var dev = true
    @AppStorage("push_quiet") private var quiet = true
    @AppStorage("push_cap") private var cap = true
    @AppStorage("push_practice") private var practice = true
    @AppStorage("push_watch") private var watchNight = true
    @State private var denied = false
    @State private var sent: String?

    var body: some View {
        List {
            if denied {
                Section {
                    Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: {
                        Label("iPhone 设置里关了 Cyber Ruder Plan 的通知，点这里去打开", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            Section {
                Toggle(isOn: $card) { TwoLine(title: "要紧的总结卡片", sub: "今天之内要做的事、现在压力很高") }
                Toggle(isOn: $dev) { TwoLine(title: "设备的红色问题", sub: "吊坠没连上、声音传不回家") }
                Toggle(isOn: $practice) { TwoLine(title: "上车时提醒在练的事", sub: "开始坐车或连上 CarPlay 时推一句，3 小时最多一次") }
                Toggle(isOn: $watchNight) { TwoLine(title: "睡前提醒戴手表", sub: "22 点后手表没心率时提醒一次") }
            } header: { Text("推什么") }
            Section {
                Toggle(isOn: $quiet) { TwoLine(title: "夜里静音", sub: "23:00 – 7:00 不推，早上一起看") }
                Toggle(isOn: $cap) { TwoLine(title: "每天最多 3 条", sub: "超过的放进总结里") }
            }
            Section {
                Button("发一条试试") { Notifier.shared.test(); sent = String(localized: "发了。锁屏或回到桌面才看得到横幅。") }
            } footer: { if let sent { Text(sent) } }
        }
        .navigationTitle("通知").navigationBarTitleDisplayMode(.inline)
        .task { denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied }
    }
}

// MARK: 原始声音留多久

struct KeepView: View {
    @EnvironmentObject var link: ServerLink
    @State private var ask: Int?
    @State private var failed = false
    var body: some View {
        List {
            Section {
                ForEach([7, 30, 0], id: \.self) { v in
                    Button { if v == 0 || v > (link.retainDays ?? .max) { set(v) } else if v != link.retainDays { ask = v } } label: {
                        HStack { Text(v == 0 ? "一直留着" : "\(v) 天").foregroundStyle(Color.primary); Spacer(); if (link.retainDays ?? 0) == v { Image(systemName: "checkmark").fontWeight(.semibold) } }
                    }
                }
            }
        }
        .navigationTitle("原始声音留多久").navigationBarTitleDisplayMode(.inline)
        .alert("保存失败，请重试", isPresented: $failed) { Button("好") {} }
        .confirmationDialog("家里超过 \(ask ?? 0) 天的原始声音会被删掉，文字还在。删了就不能重转、重听。", isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } }), titleVisibility: .visible) {
            Button("只留 \(ask ?? 0) 天", role: .destructive) { if let v = ask { set(v) } }
            Button("取消", role: .cancel) {}
        }
    }
    private func set(_ v: Int) {
        let old = link.retainDays
        link.retainDays = v == 0 ? nil : v
        Task {
            do { try await Server.call("/v1/settings", method: "POST", json: ["retain_days": v == 0 ? NSNull() : v as Any]) }
            catch { link.retainDays = old; failed = true }
        }
    }
}

// MARK: 语言：跟随系统 / 简体中文 / English（重新打开 App 后生效）

struct LanguageView: View {
    @State private var choice = AppLanguage.choice
    @State private var ask = false
    var body: some View {
        List {
            Section {
                ForEach(AppLanguage.options, id: \.self) { c in
                    Button { if c != choice { AppLanguage.set(c); choice = c; ask = true } } label: {
                        HStack { Text(verbatim: AppLanguage.name(c)).foregroundStyle(Color.primary); Spacer(); if choice == c { Image(systemName: "checkmark").fontWeight(.semibold) } }
                    }
                }
            }
        }
        .navigationTitle("语言").navigationBarTitleDisplayMode(.inline)
        .alert("重新打开 Cyber Ruder Plan 后生效", isPresented: $ask) {
            Button("现在关掉") { AppLanguage.closeToApply() }
            Button("稍后", role: .cancel) {}
        } message: { Text("现在关掉 Cyber Ruder Plan，再点开一次。关着的时候不录。") }
    }
}

// MARK: 关于

struct AboutView: View {
    @EnvironmentObject var app: AppModel
    static var version: String {
        let i = Bundle.main.infoDictionary
        let v = i?["CFBundleShortVersionString"] as? String ?? "", b = i?["CFBundleVersion"] as? String ?? ""
        return String(localized: "\(v)（\(b)）")
    }
    var body: some View {
        List {
            Section {
                LabeledContent("版本", value: Self.version)
                LabeledContent("这台手机", value: String(Config.deviceID.prefix(8)))
            }
            Section {
                Toggle("用演示数据", isOn: Binding(get: { app.demoDay }, set: { app.demoDay = $0; app.day = nil; Task { await app.refresh() } }))
            }
        }
        .navigationTitle("关于").navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingRow: View {
    let icon: String, color: Color, title: LocalizedStringKey
    var value = ""
    var dot: Color?
    var chevron = false
    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.title3).foregroundStyle(V5.accent).frame(width: 26)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Text(title).font(.body).fixedSize()
                    Spacer(minLength: 4)
                    if !value.isEmpty { Text(value).font(.callout).foregroundStyle(V5.sub).fixedSize() }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.body)
                    if !value.isEmpty { Text(value).font(.callout).foregroundStyle(V5.sub).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let dot { Circle().fill(dot).frame(width: 9, height: 9) }
            if chevron { Image(systemName: "chevron.right").font(.callout.weight(.medium)).foregroundStyle(V5.sub) }
        }.foregroundStyle(V5.ink).frame(minHeight: 44).contentShape(Rectangle())
    }
}

struct TwoLine: View {
    let title: LocalizedStringKey, sub: LocalizedStringKey
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.body).foregroundStyle(V5.ink)
            Text(sub).font(.callout).foregroundStyle(V5.sub).fixedSize(horizontal: false, vertical: true)
        }.multilineTextAlignment(.leading).padding(.vertical, 5)
    }
}

/// 一块状态：大图标 + 一句话 + 一行说明。
struct StatusHero: View {
    let ok: Bool?, title: String, sub: String
    var chain: [(String, Bool)] = []
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: ok == true ? "checkmark" : ok == false ? "clock" : "person")
                .font(.system(size: 20, weight: .semibold)).foregroundStyle(ok == true ? Color.green : ok == false ? .orange : .secondary)
                .frame(width: 44, height: 44).background((ok == true ? Color.green : ok == false ? .orange : .gray).opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(sub).font(.callout).foregroundStyle(.secondary)
                if !chain.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(Array(chain.enumerated()), id: \.offset) { i, c in
                            if i > 0 { Image(systemName: "arrow.right").font(.system(.callout)).foregroundStyle(.secondary) }
                            Text(c.0).font(.system(.callout)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, L10n.zh ? 7 : 5).padding(.vertical, 3)
                                .background(Color.soft, in: RoundedRectangle(cornerRadius: 6)).opacity(c.1 ? 1 : 0.4).strikethrough(!c.1)
                        }
                    }.padding(.top, 4)
                }
            }
        }.padding(.vertical, 4)
    }
}

// MARK: 转录服务

struct ServiceView: View {
    @EnvironmentObject var link: ServerLink
    @EnvironmentObject var store: ChunkStore
    @State private var adding = false
    @State private var msg: String?
    @State private var editing = EditMode.inactive

    private var blockedByCellular: Bool { link.active != nil && link.expensive && !link.cellularOK && link.active?.kind != "lan" }

    private var hero: StatusHero {
        let engine = link.engine == "fast" ? "SenseVoice" : "Qwen3-ASR"
        let pend = String(localized: "吊坠"), phone = String(localized: "手机"), net = String(localized: "网络"), home = String(localized: "家里的电脑")
        if !link.paired {
            return StatusHero(ok: false, title: String(localized: "还没配对"), sub: "",
                              chain: [(pend, true), (phone, true), (net, false), (home, false)])
        }
        guard let a = link.active else {
            return StatusHero(ok: false, title: String(localized: "现在连不上"), sub: link.online ? String(localized: "地址无响应") : String(localized: "没有网络"),
                              chain: [(pend, true), (phone, true), (net, false), (home, false)])
        }
        let via = a.kind == "lan" ? "Wi-Fi" : String(localized: "公网")
        if blockedByCellular {
            return StatusHero(ok: false, title: String(localized: "能连上，但没开流量上传"), sub: "",
                              chain: [(pend, true), (phone, true), (via, false), (home, false)])
        }
        var ms = ""
        if case .ok(let v) = link.probes[a.id] { ms = " · " + String(localized: "\(v) 毫秒") }
        let host = URL(string: a.url)?.host ?? a.url
        return StatusHero(ok: true, title: a.kind == "lan" ? String(localized: "正在用：家里 Wi-Fi 直连") : String(localized: "正在用：公网"),
                          sub: String(localized: "\(host)\(ms) · 引擎 \(engine)"), chain: [(pend, true), (phone, true), (via, true), (home, true)])
    }

    var body: some View {
        List {
            Section { hero }
            Section("怎么连") {
                choice("auto", "自动", nil)
                choice("lan", "只在家里 Wi-Fi 传", nil)
                choice("wan", "只走公网", nil)
            }
            Section {
                ForEach(link.endpoints) { e in row(e) }
                    .onDelete { link.endpoints.remove(atOffsets: $0) }
                    .onMove { link.endpoints.move(fromOffsets: $0, toOffset: $1) }
                Button("添加地址…") { adding = true }
            } header: { Text("地址") }
            Section {
                LabeledContent("钥匙", value: link.paired ? String(localized: "已保存在钥匙串") : String(localized: "还没有"))
                Button("粘贴配对链接") {
                    guard let s = UIPasteboard.general.string, s.contains("yuyin://pair") else { msg = String(localized: "剪贴板里没有配对链接。"); return }
                    msg = String(localized: "在配对…")
                    Task { let r = await link.pair(link: s); msg = String(localized: "\(r)。") }
                }
            } footer: { if let msg { Text(msg) } }
            Section {
                Toggle(isOn: $link.follow) { TwoLine(title: "跟着家里的电脑更新", sub: "电脑换了地址，手机下次连上时自动改这张表") }
            }
            Section {
                Button(link.testing ? "在试…" : "全部测试一遍") { Task { await link.probeAll(); store.kick() } }.disabled(link.testing)
            }
        }
        .navigationTitle("转录服务").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button(editing.isEditing ? "完成" : "编辑") { withAnimation { editing = editing.isEditing ? .inactive : .active } } }
        .environment(\.editMode, $editing)
        .sheet(isPresented: $adding) { AddEndpointSheet() }
    }

    private func choice(_ v: String, _ title: LocalizedStringKey, _ sub: LocalizedStringKey?) -> some View {
        Button { link.policy = v } label: {
            HStack {
                if let sub { TwoLine(title: title, sub: sub) } else { Text(title).foregroundStyle(Color.primary) }
                Spacer()
                if link.policy == v { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
        }
    }

    private func row(_ e: Endpoint) -> some View {
        let p = link.probes[e.id] ?? .unknown
        let (text, color): (String, Color?) = {
            if !link.allowed(e) { return (String(localized: "没在用"), nil) }
            switch p {
            case .trying: return (String(localized: "在试…"), .gray)
            case .ok(let ms): return (String(localized: "\(ms) 毫秒"), .green)
            case .down: return (e.kind == "lan" ? String(localized: "不在这个网络") : String(localized: "连不上"), .red)
            case .unknown: return ("", nil)
            }
        }()
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(e.name)
                    if link.active?.id == e.id { Text("正在用").font(.system(.callout)).foregroundStyle(.green).padding(.horizontal, 6).padding(.vertical, 1).background(Color.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 5)) }
                    if e.custom == true { Text("手动加的").font(.system(.callout)).foregroundStyle(.secondary) }
                }
                Text(e.url).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let color { Circle().fill(color).frame(width: 8, height: 8) }
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct AddEndpointSheet: View {
    @EnvironmentObject var link: ServerLink
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var key = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名字", text: $name)
                    TextField("https://… 或 http://192.168.…", text: $url).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField("钥匙（留空 = 用现在的）", text: $key)
                }
                Section {
                    Button("保存并测试") {
                        if !key.trimmingCharacters(in: .whitespaces).isEmpty { link.setToken(key) }
                        link.add(name: name.trimmingCharacters(in: .whitespaces), url: url)
                        dismiss()
                    }.disabled(URL(string: url.trimmingCharacters(in: .whitespaces))?.host == nil)
                }
            }
            .navigationTitle("添加地址").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

// MARK: 转录引擎

struct EngineView: View {
    @EnvironmentObject var link: ServerLink
    @State private var note: String?
    @State private var redo: String?
    @State private var redoing = false
    @State private var confirmRedo = false
    @State private var changing = false

    var body: some View {
        List {
            Section {
                pick("accurate", "更准", "Qwen3-ASR 支持中英混说和标点")
                pick("fast", "快", "SenseVoice 优先出字速度")
            } footer: { if let note { Text(note) } }
            Section {
                Button("重新转写全部录音") { confirmRedo = true }
                    .disabled(redoing || changing || Config.demo)
            } header: { Text("以前的记录") } footer: { if let redo { Text(redo).font(.callout) } }
        }
        .navigationTitle("转录引擎").navigationBarTitleDisplayMode(.inline)
        .task { if !Config.demo { await link.refreshConfig() } }
        .confirmationDialog("重新转写全部录音？", isPresented: $confirmRedo, titleVisibility: .visible) {
            Button("重新转写全部录音", role: .destructive) { retranscribe() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将处理电脑上保留的全部录音。旧版服务可能覆盖手改或隐藏的原文。")
        }
    }

    private func pick(_ v: String, _ title: LocalizedStringKey, _ sub: LocalizedStringKey) -> some View {
        Button {
            guard !changing, !redoing, !Config.demo, link.engine != v else { return }
            changing = true
            let old = link.engine
            link.engine = v
            Task {
                defer { changing = false }
                do { try await Server.call("/v1/settings", method: "POST", json: ["engine": v]); note = nil }
                catch { link.engine = old; note = String(localized: "没改成：\(error.localizedDescription)。") }
            }
        } label: {
            HStack { TwoLine(title: title, sub: sub); Spacer(); if link.engine == v { Image(systemName: "checkmark").fontWeight(.semibold) } }
        }.disabled(changing || redoing || Config.demo)
    }

    private func retranscribe() {
        redoing = true
        Task {
            defer { redoing = false }
            do {
                try await Server.call("/v1/retranscribe?all=1", method: "POST")
                redo = String(localized: "已交给家里的电脑，在转…")
                for _ in 0..<200 {
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                    guard let r = try await Server.call("/v1/status")["rebuild"] as? [String: Any] else { continue }
                    if r["error"] != nil { redo = String(localized: "重转未完成，请检查电脑连接和转写服务"); return }
                    if r["running"] as? Bool == true { let done = r["done"] as? Int ?? 0, total = r["total"] as? Int ?? 0
                        redo = String(localized: "在转：第 \(done) / \(total) 段…") }
                    else { let n = r["sentences"] as? Int ?? 0; redo = String(localized: "转完了，共 \(n) 句。时间轴下拉刷新就是新的文字。"); return }
                }
                redo = String(localized: "电脑仍在处理，稍后再看")
            } catch { redo = String(localized: "没转成：\(error.localizedDescription)。") }
        }
    }
}

// MARK: 我的声音

struct VoiceView: View {
    enum Sheet: String, Identifiable { case teach, test, pick; var id: String { rawValue } }
    @EnvironmentObject var link: ServerLink
    @AppStorage("onlyMe") private var onlyMe = false
    @State private var enrolled: Bool?
    @State private var samples = 0
    @State private var seconds = 0.0
    @State private var today: [String: Int] = [:]
    @State private var err: String?
    @State private var sheet: Sheet? = {                      // 截图、调试用：-sheet pick | teach | test
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-sheet"), i + 1 < a.count else { return nil }
        return Sheet(rawValue: a[i + 1])
    }()
    @State private var askForget = false

    var body: some View {
        List {
            Section {
                if enrolled == true {
                    let all = today.values.reduce(0, +)
                    let mine = today["me"] ?? 0, secs = Int(seconds)
                    StatusHero(ok: true, title: String(localized: "认得你了"), sub: String(localized: "教过 \(samples) 次，共 \(secs) 秒。") + (all > 0 ? String(localized: "今天 \(all) 句里，\(mine) 句是你说的。") : ""))
                } else if enrolled == false {
                    StatusHero(ok: nil, title: String(localized: "还不认识你的声音"), sub: "")
                } else {
                    StatusHero(ok: false, title: err == nil ? String(localized: "在问家里的电脑…") : String(localized: "现在问不到"), sub: err ?? "")
                }
            }
            Section {
                Button { sheet = .teach } label: { HStack { TwoLine(title: "现在教", sub: "戴着吊坠念一段话，约 20 秒"); Spacer(); Image(systemName: "chevron.right").font(.callout).foregroundStyle(.tertiary) } }
                Button { sheet = .pick } label: { HStack { TwoLine(title: "从最近的话里挑", sub: "听一听，勾出是你说的那几句"); Spacer(); Image(systemName: "chevron.right").font(.callout).foregroundStyle(.tertiary) } }
            } header: { Text("教它认识你") }
            if enrolled == true {
                Section {
                    Button("试一下：说一句话，看认不认得") { sheet = .test }
                    Toggle("时间轴只看我说的", isOn: $onlyMe)
                }
                Section { Button("忘掉我的声音", role: .destructive) { askForget = true } }
            }
        }
        .navigationTitle("我的声音").navigationBarTitleDisplayMode(.inline)
        .task(id: link.active?.id) { await load() }               // 换了地址（或刚连上）就重新问一次
        .refreshable { await load() }
        .sheet(item: $sheet, onDismiss: { Task { await load() } }) { s in
            if s == .pick { PickSheet() } else { ListenSheet(test: s == .test) }
        }
        .confirmationDialog("忘掉之后，所有句子上的「我 / 别人」都会清掉。", isPresented: $askForget, titleVisibility: .visible) {
            Button("忘掉我的声音", role: .destructive) { Task { _ = try? await Server.call("/v1/voice", method: "DELETE"); await load() } }
            Button("取消", role: .cancel) {}
        }
    }

    private func load() async {
        for _ in 0..<12 where apiBase.value == nil { try? await Task.sleep(nanoseconds: 250_000_000) }      // 刚打开时地址还在试：等一下
        do {
            let o = try await Server.call("/v1/voice")
            enrolled = o["enrolled"] as? Bool ?? false
            samples = o["samples"] as? Int ?? 0
            seconds = o["seconds"] as? Double ?? 0
            today = o["today"] as? [String: Int] ?? [:]
            link.voiceEnrolled = enrolled
            err = nil
        } catch { enrolled = nil; err = error.localizedDescription }
    }
}

/// 现在教（20 秒）/ 试一下（5 秒）：记下开始和结束的时刻，让吊坠的声音先传回家，再告诉家里「这一段是我」。
struct ListenSheet: View {
    let test: Bool
    @EnvironmentObject var store: ChunkStore
    @EnvironmentObject var pendant: Pendant
    @Environment(\.dismiss) private var dismiss
    @State private var n = 0
    @State private var stage = 0                 // 0 还没开始 · 1 在听 · 2 在传、在认 · 3 完了
    @State private var result = ""
    @State private var good = false
    @State private var job: Task<Void, Never>?

    private var total: Int { test ? 5 : 20 }
    private var blocker: String? {
        if pendant.link != .connected { return String(localized: "吊坠没连上，连上再来。") }
        if pendant.paused { return String(localized: "吊坠暂停着，先回第一栏继续聆听。") }
        if uploadBase.value == nil { let r = holdReason.value ?? String(localized: "现在连不上家里"); return String(localized: "\(r)。") }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if !test {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("戴好吊坠，用平时说话的声音念").font(.callout).foregroundStyle(.secondary)
                            Text("今天天气不错，我打算下午出门走一走。路上先去买杯咖啡，再顺便看看有没有新到的书。晚上回来把这周的事情理一理，早点休息。念完可以接着随便说几句，说到圈走完为止。")
                                .font(.system(.body)).lineSpacing(6).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.card, in: RoundedRectangle(cornerRadius: 14))
                        }
                    } else {
                        Text("戴着吊坠随便说一句话，说满 5 秒。").font(.callout).foregroundStyle(.secondary).padding(.top, 8)
                    }
                    ZStack {
                        Circle().stroke(Color.soft, lineWidth: 9)
                        Circle().trim(from: 0, to: CGFloat(n) / CGFloat(total)).stroke(Color.tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90)).animation(.linear(duration: 0.3), value: n)
                        VStack(spacing: 0) { Text(verbatim: "\(n)").font(.system(size: 30, weight: .bold)); Text("/ \(total) 秒").font(.callout).foregroundStyle(.secondary) }
                    }.frame(width: 132, height: 132).padding(.top, 4)
                    Group {
                        switch stage {
                        case 0: Text(blocker ?? String(localized: "点「开始」后就说。")).foregroundStyle(blocker == nil ? Color.secondary : Color.orange)
                        case 1: Text("正在听吊坠…").foregroundStyle(.secondary)
                        case 2: HStack(spacing: 8) { ProgressView(); Text("正在把这段声音传回家…").foregroundStyle(.secondary) }
                        default: Label(result, systemImage: good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(good ? Color.green : .orange)
                        }
                    }.font(.callout).multilineTextAlignment(.center)
                    if stage == 0 || stage == 3 {
                        Button(stage == 0 ? "开始" : "再来一次") { job = Task { await run() } }
                            .buttonStyle(.borderedProminent).controlSize(.large).disabled(blocker != nil)
                    }
                }.padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(test ? "试一下" : "教它认识你").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(stage == 3 && good ? "完成" : "取消") { dismiss() } } }
            .onDisappear { job?.cancel() }
        }
    }

    private func finish(_ text: String, _ ok: Bool) { result = text; good = ok; stage = 3 }

    private func run() async {
        n = 0
        guard let t0 = await store.position() else { finish(String(localized: "吊坠现在没在传声音。"), false); return }
        stage = 1
        for i in 1...total {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            n = i
        }
        guard let t1 = await store.position(), t1 - t0 > (total - 2) * 1000 else { finish(String(localized: "中间吊坠断过，声音不全，再来一次。"), false); return }
        stage = 2
        store.flushNow()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        var waited = 0.0
        while (store.pendingMs > 0 || store.uploading) && waited < 45 && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 500_000_000)
            waited += 0.5
        }
        if Task.isCancelled { return }
        if store.pendingMs > 0 { let why = store.lastError ?? String(localized: "网络慢"); finish(String(localized: "这段声音还没传回家（\(why)），等传完再来。"), false); return }
        let body: [String: Any] = ["start_ms": t0, "end_ms": t1, "device": Config.deviceID]
        do {
            if test {
                let o = try await Server.call("/v1/voice/test", method: "POST", json: body, timeout: 25)
                let score = (o["score"] as? Double).map { v in let x = String(format: "%.2f", v); return String(localized: "（像 \(x)，过线是 0.38）") } ?? ""
                if o["me"] as? Bool == true { finish(String(localized: "是你\(score)"), true) } else { finish(String(localized: "没认出是你\(score)。多教几句会更准。"), false) }
            } else {
                let o = try await Server.call("/v1/voice/enroll", method: "POST", json: body, timeout: 40)
                let added = Int(o["added_s"] as? Double ?? 0), times = o["samples"] as? Int ?? 1
                finish(String(localized: "记住了：这次听到 \(added) 秒人声，一共教了 \(times) 次。以前的句子正在重新认一遍。"), true)
            }
        } catch { finish("\(error.localizedDescription)", false) }
    }
}

/// 从最近两天的话里勾出「这几句是我说的」。
struct PickSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [Line] = []
    @State private var picked = Set<Int>()
    @State private var msg: String?
    @State private var busy = false
    @State private var loaded = false
    @State private var playing: Int?
    @State private var player: AVAudioPlayer?

    private var seconds: Int { lines.filter { picked.contains($0.id) }.reduce(0) { $0 + ($1.dur ?? 0) } / 1000 }
    private var hint: String {
        if let msg { return msg }
        if loaded && lines.isEmpty { return String(localized: "最近两天还没有够长的句子。先用「现在教」。") }
        if seconds == 0 { return String(localized: "至少挑够 10 秒。只挑你一个人在说的句子。") }
        let s = seconds
        return s < 10 ? String(localized: "已挑 \(s) 秒，再挑几句（至少 10 秒）。") : String(localized: "已挑 \(s) 秒，够了。")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(lines) { l in
                        HStack(spacing: 12) {
                            Button { play(l) } label: {
                                Image(systemName: playing == l.id ? "speaker.wave.2.fill" : "play.fill").font(.system(.callout))
                                    .frame(width: 30, height: 30).background(Color.soft, in: Circle())
                            }.buttonStyle(.borderless)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l.text).font(.system(.body))
                                Text("\(day(l.t)) \(clock(l.t)) · \(max(1, (l.dur ?? 0) / 1000)) 秒").font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: picked.contains(l.id) ? "checkmark.circle.fill" : "circle").font(.system(size: 22))
                                .foregroundStyle(picked.contains(l.id) ? Color.tint : Color(uiColor: .tertiaryLabel))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { if picked.contains(l.id) { picked.remove(l.id) } else { picked.insert(l.id) }; msg = nil }
                    }
                } header: { Text("最近两天 · 点左边听一听") } footer: { Text(hint) }
            }
            .overlay { if !loaded { ProgressView() } }
            .navigationTitle("哪几句是你说的").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(busy ? "在教…" : "完成") { submit() }.disabled(seconds < 10 || busy) }
            }
            .task { await load() }
            .onDisappear { player?.stop() }
        }
    }

    private func day(_ ms: Int) -> String { Calendar.current.isDateInToday(Date(timeIntervalSince1970: Double(ms) / 1000)) ? String(localized: "今天") : String(localized: "昨天") }

    private func load() async {
        for _ in 0..<12 where apiBase.value == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
        let from = Int((Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 - 86_400) * 1000)     // 今天和昨天
        let all = (try? await Server.recentLines(from: from, to: nowMs() + 60_000, minDur: 1500, limit: 80)) ?? []
        lines = all.sorted { $0.t > $1.t }
        loaded = true
    }

    private func play(_ l: Line) {
        Task {
            do {
                let data = try await Server.audio(lineID: l.id)
                try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
                try AVAudioSession.sharedInstance().setActive(true)
                player = try AVAudioPlayer(data: data)
                player?.play()
                playing = l.id
            } catch { msg = String(localized: "放不了：\(error.localizedDescription)。") }
        }
    }

    private func submit() {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Server.call("/v1/voice/enroll", method: "POST", json: ["ids": Array(picked)], timeout: 40)
                dismiss()
            } catch { msg = String(localized: "没教成：\(error.localizedDescription)。") }
        }
    }
}
