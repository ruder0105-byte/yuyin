import SwiftUI

// MARK: - Status home v2
// 顶部的 3D 吊坠沿用原来的 PendantWeb（WKWebView / WebGL，模型和动画都在 App 包里）。
// 最新识别支持「只看我」、改字、改说话人、软隐藏和撤销。

private struct CrpHeroPullKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// 靛蓝暮色 / 晨雾：明暗两套完整色标，最后都落到 V5.bg，避免经过亮带再掉黑。
private enum CrpHeroPalette {
    static func top(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(uiColor: UIColor(hex: 0x0D1224)) : Color(uiColor: UIColor(hex: 0x1A2038))
    }

    static func glow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(uiColor: UIColor(hex: 0x8791E0)).opacity(0.22)
                        : Color(red: 0.62, green: 0.65, blue: 0.95).opacity(0.30)
    }

    static func stops(_ scheme: ColorScheme) -> [Gradient.Stop] {
        let values: [(CGFloat, UInt32)] = scheme == .dark
            ? [(0.00, 0x0D1224), (0.18, 0x131A31), (0.36, 0x1D2745), (0.52, 0x253057),
               (0.65, 0x2B365F), (0.76, 0x252E51), (0.86, 0x1A213A), (0.94, 0x111522)]
            : [(0.00, 0x1A2038), (0.18, 0x29314F), (0.36, 0x4C547E), (0.52, 0x7179A2),
               (0.66, 0x9298BA), (0.78, 0xB0B5D0), (0.88, 0xCED1E2), (0.95, 0xE2E4EF)]
        let base: [(CGFloat, Color)] = values.map { ($0.0, Color(uiColor: UIColor(hex: $0.1))) }
        return base.map { Gradient.Stop(color: $0.1, location: $0.0) } + [.init(color: V5.bg, location: 1.0)]
    }
}

@MainActor
final class CrpFeedV2Model: ObservableObject {
    @Published private(set) var lines: [Line] = []
    @Published private(set) var sparks: [SparkItem] = []
    @Published private(set) var busy: Set<Int> = []
    @Published var loading = false
    @Published var error: String?
    @Published var onlyMine: Bool
    @Published var editing = false

    private let demo = Config.demo
    private var demoFavorites: Set<String> = []
    private var demoHidden: Set<Int> = []
    private var demoText: [Int: String] = [:]
    private var demoWho: [Int: String] = [:]

    init() {
        onlyMine = UserDefaults.standard.bool(forKey: "crp.feed.onlyMine")
    }

    var shownLines: [Line] {
        let filtered = onlyMine ? lines.filter { $0.who == "me" } : lines
        return Array(filtered.prefix(24))
    }

    func setOnlyMine(_ value: Bool) {
        onlyMine = value
        UserDefaults.standard.set(value, forKey: "crp.feed.onlyMine")
    }

    private func sparkKey(t: Int?, quote: String) -> String {
        guard let t else { return "nil|\(quote)" }
        return "\(t)|\(quote)"
    }

    func isFavorite(_ line: Line) -> Bool {
        let key = sparkKey(t: line.t, quote: line.text)
        if demo { return demoFavorites.contains(key) }
        return sparks.contains { $0.saved && sparkKey(t: $0.t_ms, quote: $0.quote) == key }
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if demo {
            if let day = Demo.day(for: Date()) {
                let raw = day.segments.flatMap(\.lines)
                    .filter { $0.hide != true && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .sorted { $0.t > $1.t }
                lines = raw.compactMap { line -> Line? in
                    guard !demoHidden.contains(line.id) else { return nil }
                    let text = demoText[line.id] ?? line.text
                    let rawWho = demoWho[line.id] ?? line.who ?? ""
                    let who: String? = rawWho.isEmpty ? nil : rawWho
                    return Line(id: line.id, t: line.t, text: text, lang: line.lang, who: who, dur: line.dur,
                                draft: line.draft, low: line.low, spk: line.spk, hide: line.hide)
                }
            }
            await refreshSparks()
            return
        }
        do {
            let now = nowMs()
            // 真实数据里「我」只占一小部分；多取一些，选中「只看我」后才不会只剩一两条。
            let raw = try await Server.recentLines(from: now - 7 * 86_400_000, to: now + 60_000, minDur: 0, limit: 200)
            lines = raw.filter { $0.hide != true && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            error = nil
        } catch {
            if lines.isEmpty { self.error = String(localized: "连接中断") }
        }
        await refreshSparks()
    }

    private func refreshSparks() async {
        async let recentTask = try? V5API.get("/v1/sparks?view=recent", as: SparkList.self)
        async let savedTask = try? V5API.get("/v1/sparks?view=saved", as: SparkList.self)
        let (recent, saved) = await (recentTask, savedTask)
        if recent == nil && saved == nil { return }
        var byID: [Int: SparkItem] = [:]
        for sp in (recent?.sparks ?? []) + (saved?.sparks ?? []) { byID[sp.id] = sp }
        sparks = Array(byID.values)
    }

    func toggle(_ line: Line) async {
        guard !busy.contains(line.id) else { return }
        let key = sparkKey(t: line.t, quote: line.text)
        if demo {
            if demoFavorites.contains(key) { demoFavorites.remove(key) } else { demoFavorites.insert(key) }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return
        }
        busy.insert(line.id)
        defer { busy.remove(line.id) }
        do {
            struct OK: Decodable { let ok: Bool }
            let matches = sparks.filter { sparkKey(t: $0.t_ms, quote: $0.quote) == key }
            if matches.contains(where: { $0.saved }) {
                for sp in matches where sp.saved {
                    _ = try await V5API.send("/v1/sparks/\(sp.id)", json: ["saved": false], as: OK.self)
                }
            } else if let sp = matches.first {
                _ = try await V5API.send("/v1/sparks/\(sp.id)", json: ["saved": true], as: OK.self)
            } else {
                _ = try await V5API.send("/v1/sparks", json: ["quote": line.text, "utt": line.id, "origin": "manual", "saved": true], as: OK.self)
            }
            await refreshSparks()
            error = nil
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch {
            self.error = String(localized: "保存失败")
        }
    }

    /// 修改文字 / 说话人。返回是否成功；成功后会重新拉取最新识别，让排序、说话人筛选跟着更新。
    func edit(_ line: Line, text: String, who: String?, whoChanged: Bool) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { error = String(localized: "文字不能为空"); return false }
        if demo {
            demoText[line.id] = trimmed
            if whoChanged { demoWho[line.id] = who ?? "" }
            await load()
            error = nil
            return true
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            var body: [String: Any] = ["text": trimmed]
            if whoChanged { body["who"] = who ?? NSNull() }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: body, as: OK.self)
            await load()
            error = nil
            return true
        } catch {
            self.error = String(localized: "保存失败")
            return false
        }
    }

    /// 软隐藏：从最新识别和总结输入里去掉，但不删原录音。返回是否成功。
    func hide(_ line: Line) async -> Bool {
        if demo {
            demoHidden.insert(line.id)
            lines.removeAll { $0.id == line.id }
            return true
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: ["hidden": true], as: OK.self)
            lines.removeAll { $0.id == line.id }
            error = nil
            return true
        } catch {
            self.error = String(localized: "隐藏失败")
            return false
        }
    }

    func unhide(_ line: Line) async -> Bool {
        if demo {
            demoHidden.remove(line.id)
            await load()
            return true
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: ["hidden": false], as: OK.self)
            await load()
            error = nil
            return true
        } catch {
            self.error = String(localized: "恢复失败")
            return false
        }
    }
}

private struct CrpV2Status {
    let icon: String
    let title: String
    let value: String
    let detail: String
    let tone: Color
}

struct CrpStatusHomeV2: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var pendant: Pendant
    @EnvironmentObject var store: ChunkStore
    @EnvironmentObject var link: ServerLink
    @StateObject private var feed = CrpFeedV2Model()
    @AppStorage("finish") private var finish = "white"
    @State private var editingLine: Line?
    @State private var undoLine: Line?
    @State private var undoing = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var topPull: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    Color.clear.preference(key: CrpHeroPullKey.self, value: proxy.frame(in: .named("crpScroll")).minY)
                }
                .frame(height: 0)
                hero
                VStack(alignment: .leading, spacing: 18) {
                    connections
                    latest
                }
                .padding(.horizontal, 18)
                .padding(.top, 2)
                .padding(.bottom, 30)
            }
        }
        .coordinateSpace(name: "crpScroll")
        .background {
            ZStack(alignment: .top) {
                V5Background()
                if topPull > 0.5 {
                    CrpHeroPalette.top(scheme)
                        .frame(height: topPull + 0.5)
                        .allowsHitTesting(false)
                }
            }
        }
        .onPreferenceChange(CrpHeroPullKey.self) { value in
            let next = max(0, value)
            if abs(next - topPull) > 0.5 { topPull = next }
        }
        .ignoresSafeArea(edges: .top)
        .refreshable {
            await app.refreshToday()
            await feed.load()
        }
        .task {
            while !Task.isCancelled {
                if app.tab == 0 {
                    await app.refreshToday()
                    await feed.load()
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        .overlay(alignment: .bottom) {
            if let line = undoLine {
                HStack(spacing: 10) {
                    Text("已隐藏这条识别").font(.system(size: 13, weight: .medium))
                    Button("撤销") {
                        guard !undoing else { return }
                        undoing = true
                        Task {
                            if await feed.unhide(line) { undoLine = nil }
                            undoing = false
                        }
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(red: 0.73, green: 0.70, blue: 1))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color(red: 0.12, green: 0.14, blue: 0.21), in: Capsule())
                .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
                .padding(.bottom, 80)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .task(id: undoLine?.id) {
            guard undoLine != nil else { return }
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            if !Task.isCancelled { withAnimation { undoLine = nil } }
        }
        .sheet(item: $editingLine) { line in
            CrpLineEditorSheet(line: line) { text, who, whoChanged in
                await feed.edit(line, text: text, who: who, whoChanged: whoChanged)
            }
        }
    }

    // MARK: hero

    private var pendantOn: Bool {
        if Config.demo { return true }
        return pendant.link == .connected && !pendant.paused
    }

    private var hero: some View {
        ZStack(alignment: .top) {
            LinearGradient(stops: CrpHeroPalette.stops(scheme), startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [CrpHeroPalette.glow(scheme), .clear],
                           center: UnitPoint(x: 0.5, y: 0.58), startRadius: 0, endRadius: 230)
                .allowsHitTesting(false)

            PendantWeb(state: reduceMotion ? "paused" : Config.demo ? "on" : pendant.link == .connected ? (pendant.paused ? "paused" : "on") : "off",
                       finish: finish, active: app.tab == 0)
                .frame(width: 310, height: 235)
                .padding(.top, 60)
                .opacity(pendantOn || Config.demo ? 1 : 0.58)
                .saturation(pendantOn || Config.demo ? 1 : 0.2)
                .accessibilityIdentifier("crp-hero-pendant")

            HStack(alignment: .center, spacing: 8) {
                Text("Cyber Ruder Plan")
                    .font(CrpStyle.brand)
                    .tracking(0.3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 2)
                Spacer(minLength: 6)
                heroPill
            }
            .padding(.horizontal, 18)
            .padding(.top, 65)
        }
        .frame(height: 302)
    }

    private var heroPill: some View {
        let on = Config.demo || pendant.link == .connected
        let text: String = Config.demo ? "在听 · 77%" :
            (pendant.link == .connected ? (pendant.paused ? String(localized: "已暂停") : (pendant.battery.map { String(localized: "在听 · \($0)%") } ?? String(localized: "在听"))) : String(localized: "未连接"))
        return HStack(spacing: 5) {
            Circle().fill((on && !pendant.paused) || Config.demo ? Color(red: 0.35, green: 0.89, blue: 0.69) : Color.white.opacity(0.5))
                .frame(width: 6, height: 6)
            Text(text).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(.white.opacity(0.16), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.24), lineWidth: 0.6))
    }

    // MARK: status

    private var connections: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("连接状态").font(CrpStyle.section).foregroundStyle(V5.ink)
            CrpV2StatusCard(status: pendantStatus)
            CrpV2StatusCard(status: phoneStatus)
            CrpV2StatusCard(status: computerStatus)
        }
    }

    private var pendantStatus: CrpV2Status {
        let connected = pendant.link == .connected
        let battery = connected ? pendant.battery : (pendant.lastBattery ?? pendant.battery)
        let value = battery.map { "\($0)%" } ?? "—"
        var parts: [String] = []
        if connected {
            if pendant.paused { parts.append(String(localized: "已暂停")) }
            if pendant.charging {
                parts.append(pendant.chargeFull ? String(localized: "已充满") : String(localized: "充电中"))
            } else if pendant.batteryBouncing {
                parts.append(String(localized: "读数异常"))
            } else if let b = battery {
                parts.append(String(localized: "约 \(max(1, b * 39 / 100)) 小时"))
            }
        } else if pendant.lastBattery != nil {
            parts.append(String(localized: "上次"))
        }
        if let fw = pendant.fw, !fw.isEmpty { parts.append(String(localized: "固件") + " " + fw) }
        let tone: Color = connected ? ((battery ?? 100) < 20 ? V5.amber : V5.green) : V5.sub
        return CrpV2Status(icon: "dot.radiowaves.left.and.right", title: String(localized: "吊坠"), value: value,
                           detail: parts.isEmpty ? "—" : parts.joined(separator: " · "), tone: tone)
    }

    private var phoneStatus: CrpV2Status {
        switch pendant.link {
        case .connected:
            let paused = pendant.paused
            var parts: [String] = []
            if !paused { parts.append(String(localized: "每秒 \(store.packetsPerSec) 包")) }
            if let r = pendant.rssi { parts.append("\(r) dBm") }
            return CrpV2Status(icon: "iphone", title: String(localized: "手机"), value: paused ? String(localized: "已暂停") : String(localized: "已连接"),
                               detail: parts.isEmpty ? "—" : parts.joined(separator: " · "), tone: paused ? V5.amber : V5.green)
        case .scanning, .connecting:
            return CrpV2Status(icon: "iphone", title: String(localized: "手机"), value: String(localized: "连接中"), detail: "—", tone: V5.amber)
        case .bluetoothOff:
            return CrpV2Status(icon: "iphone", title: String(localized: "手机"), value: String(localized: "蓝牙关着"), detail: "—", tone: V5.red)
        case .denied:
            return CrpV2Status(icon: "iphone", title: String(localized: "手机"), value: String(localized: "没有蓝牙权限"), detail: "—", tone: V5.red)
        case .unsupported:
            return CrpV2Status(icon: "iphone", title: String(localized: "手机"), value: String(localized: "这台设备没有蓝牙"), detail: "—", tone: V5.sub)
        case .off:
            return CrpV2Status(icon: "iphone", title: String(localized: "手机"), value: String(localized: "未连接"), detail: "—", tone: V5.red)
        }
    }

    private var computerStatus: CrpV2Status {
        if Config.demo {
            return CrpV2Status(icon: "desktopcomputer", title: String(localized: "电脑"), value: String(localized: "已连接"), detail: "12 ms", tone: V5.green)
        }
        let state = link.summary
        if state.1 == 0 {
            let transfer = store.uploading ? String(localized: "在传…") :
                store.pendingMs > 0 ? String(localized: "还有 \(dur(store.pendingMs)) 没传") : String(localized: "都传了")
            return CrpV2Status(icon: "desktopcomputer", title: String(localized: "电脑"), value: String(localized: "已连接"),
                               detail: state.0 + " · " + transfer, tone: V5.green)
        }
        let detail = store.pendingMs > 0 ? String(localized: "还有 \(dur(store.pendingMs)) 没传") : "—"
        return CrpV2Status(icon: "desktopcomputer", title: String(localized: "电脑"), value: state.0,
                           detail: detail, tone: state.1 == 2 ? V5.red : V5.amber)
    }

    // MARK: latest

    private func who(_ line: Line) -> String? {
        if line.who == "me" { return String(localized: "我") }
        if line.who == "other" { return String(localized: "别人") }
        return nil
    }

    private func stamp(_ t: Int) -> String {
        let d = Date(timeIntervalSince1970: Double(t) / 1000)
        if Calendar.current.isDateInToday(d) { return clock(t) }
        if Calendar.current.isDateInYesterday(d) { return String(localized: "昨天") + " " + clock(t) }
        return L10n.date(d, zh: "M月d日", en: "MMMd") + " " + clock(t)
    }

    private var latest: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("最新识别").font(CrpStyle.section).foregroundStyle(V5.ink)
                Spacer(minLength: 2)
                HStack(spacing: 0) {
                    filterButton(String(localized: "全部"), on: !feed.onlyMine) { feed.setOnlyMine(false) }
                    filterButton(String(localized: "只看我"), on: feed.onlyMine) { feed.setOnlyMine(true) }
                }
                .padding(2).background(V5.cardSoft, in: Capsule())
                .accessibilityElement(children: .contain)
                Button(feed.editing ? String(localized: "完成") : String(localized: "编辑")) {
                    withAnimation(.easeInOut(duration: 0.16)) { feed.editing.toggle() }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(V5.accent)
                .padding(.leading, 2)
            }
            if feed.shownLines.isEmpty {
                if feed.loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
                } else {
                    Text(feed.error ?? String(localized: "暂无识别"))
                        .font(CrpStyle.body)
                        .foregroundStyle(feed.error == nil ? V5.sub : V5.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 18)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(feed.shownLines.enumerated()), id: \.element.id) { i, line in
                        if i > 0 { Divider().overlay(V5.border).padding(.vertical, 12) }
                        lineRow(line)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .porcelain(22)
                if let e = feed.error {
                    Text(e).font(CrpStyle.caption).foregroundStyle(V5.amber).padding(.leading, 4)
                }
            }
        }
    }

    private func filterButton(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? V5.onAccent : V5.sub)
                .padding(.horizontal, 9)
                .frame(height: 27)
                .background(on ? V5.accent : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private func lineRow(_ line: Line) -> some View {
        let fav = feed.isFavorite(line)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Text(stamp(line.t)).font(CrpStyle.caption).monospacedDigit().foregroundStyle(V5.faint)
                    if let w = who(line) {
                        Text("·").font(CrpStyle.caption).foregroundStyle(V5.faint)
                        Text(w).font(CrpStyle.caption).foregroundStyle(V5.faint)
                    }
                }
                Text(line.text)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(line.low == true ? V5.sub : V5.ink)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            if feed.editing {
                HStack(spacing: 0) {
                    Button {
                        editingLine = line
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(V5.accent)
                            .frame(width: 32, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("编辑识别"))
                    Button {
                        Task {
                            if await feed.hide(line) { withAnimation { undoLine = line } }
                        }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(V5.red)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("不显示这条"))
                }
            } else {
                Button {
                    Task { await feed.toggle(line) }
                } label: {
                    Image(systemName: fav ? "star.fill" : "star")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(fav ? V5.amber : V5.faint)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(feed.busy.contains(line.id))
                .accessibilityLabel(Text(fav ? String(localized: "取消收藏") : String(localized: "收藏为灵感")))
            }
        }
    }
}

private struct CrpV2StatusCard: View {
    let status: CrpV2Status
    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: status.icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(status.tone)
                .frame(width: 38, height: 38)
                .background(status.tone.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title).font(CrpStyle.caption).foregroundStyle(V5.sub)
                Text(status.value).font(CrpStyle.number).foregroundStyle(V5.ink).lineLimit(1).minimumScaleFactor(0.75)
                Text(status.detail).font(CrpStyle.caption).foregroundStyle(V5.sub).lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15).padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .porcelain(20)
    }
}

// MARK: - 单句编辑（首页与「整理这一天」共用）

struct CrpLineEditorSheet: View {
    let line: Line
    let onSave: (String, String?, Bool) async -> Bool

    @Environment(\.dismiss) private var dismiss
    private let originalWho: String
    @State private var text: String
    @State private var who: String
    @State private var saving = false
    @State private var failed = false

    init(line: Line, onSave: @escaping (String, String?, Bool) async -> Bool) {
        self.line = line
        self.onSave = onSave
        originalWho = line.who ?? ""
        _text = State(initialValue: line.text)
        _who = State(initialValue: line.who ?? "")
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 6) {
                        Text(clock(line.t)).font(CrpStyle.caption).monospacedDigit()
                        Text("·").font(CrpStyle.caption)
                        Text((line.dur ?? 0) > 0 ? "\(String(localized: "时长")) \((line.dur ?? 0) / 1000) 秒" : "")
                            .font(CrpStyle.caption)
                    }
                    .foregroundStyle(V5.faint)

                    VStack(alignment: .leading, spacing: 7) {
                        Text("编辑这句话").font(CrpStyle.label).foregroundStyle(V5.sub)
                        TextEditor(text: $text)
                            .font(.system(size: 17))
                            .foregroundStyle(V5.ink)
                            .frame(minHeight: 118)
                            .padding(10)
                            .scrollContentBackground(.hidden)
                            .background(V5.cardSoft, in: RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(V5.border, lineWidth: 0.6))
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        Text("谁说的").font(CrpStyle.label).foregroundStyle(V5.sub)
                        Picker("谁说的", selection: $who) {
                            Text("未指定").tag("")
                            Text("我").tag("me")
                            Text("别人").tag("other")
                        }
                        .pickerStyle(.segmented)
                    }

                    if failed {
                        Text("保存失败，请重试").font(CrpStyle.caption).foregroundStyle(V5.red)
                    }
                }
                .padding(18)
            }
            .background(V5Background())
            .navigationTitle("改这一句")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard !trimmed.isEmpty, !saving else { return }
                        saving = true
                        failed = false
                        let value = trimmed
                        let speaker: String? = who.isEmpty ? nil : who
                        let whoChanged = who != originalWho
                        Task {
                            let ok = await onSave(value, speaker, whoChanged)
                            saving = false
                            if ok { dismiss() } else { failed = true }
                        }
                    } label: {
                        if saving { ProgressView() } else { Text("保存") }
                    }
                    .disabled(trimmed.isEmpty || saving)
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }
}
