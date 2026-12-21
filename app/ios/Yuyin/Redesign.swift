import SwiftUI

// MARK: - Shared presentation tokens

/// 新三栏的固定文字层级：页面标题 / 分节 / 行标题 / 正文 / 说明性小字。
/// 同一种信息只用同一套字号、字重和颜色。
enum CrpStyle {
    static let pageTitle = Font.system(size: 30, weight: .bold)
    static let brand = Font.custom("Georgia", size: 29)
    static let section = Font.system(size: 18, weight: .bold)
    static let rowTitle = Font.system(size: 16, weight: .semibold)
    static let body = Font.system(size: 15.5)
    static let label = Font.system(size: 13, weight: .semibold)
    static let caption = Font.system(size: 12, weight: .medium)
    static let number = Font.system(size: 22, weight: .bold).monospacedDigit()
}

// MARK: - Status home

@MainActor
final class DashboardModel: ObservableObject {
    @Published private(set) var lines: [Line] = []
    @Published private(set) var sparks: [SparkItem] = []
    @Published private(set) var busy: Set<Int> = []
    @Published private(set) var loading = false
    @Published var error: String?
    @Published private var demoFavorites: Set<String> = []

    private let demo = Config.demo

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
                lines = Array(day.segments.flatMap(\.lines).filter { $0.hide != true }.sorted { $0.t > $1.t }.prefix(24))
            }
            await refreshSparks()
            return
        }
        do {
            let now = nowMs()
            let raw = try await Server.recentLines(from: now - 7 * 86_400_000, to: now + 60_000, minDur: 0, limit: 24)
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
}

private struct CrpStatus {
    let icon: String
    let title: String
    let value: String
    let detail: String
    let tone: Color
}

struct StatusHomeView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var pendant: Pendant
    @EnvironmentObject var store: ChunkStore
    @EnvironmentObject var link: ServerLink
    @StateObject private var feed = DashboardModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Cyber Ruder Plan")
                    .font(CrpStyle.brand)
                    .tracking(0.3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(V5.ink)
                    .padding(.top, 8)
                VStack(alignment: .leading, spacing: 10) {
                    Text("连接状态").font(CrpStyle.section).foregroundStyle(V5.ink)
                    CrpStatusCard(status: pendantStatus)
                    CrpStatusCard(status: phoneStatus)
                    CrpStatusCard(status: computerStatus)
                }
                latest
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(V5Background())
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
    }

    // MARK: status values

    private var pendantStatus: CrpStatus {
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
        if let fw = pendant.fw, !fw.isEmpty {
            parts.append(String(localized: "固件") + " " + fw)
        }
        let tone: Color = connected ? ((battery ?? 100) < 20 ? V5.amber : V5.green) : V5.sub
        return CrpStatus(icon: "dot.radiowaves.left.and.right", title: String(localized: "吊坠"), value: value,
                         detail: parts.isEmpty ? "—" : parts.joined(separator: " · "), tone: tone)
    }

    private var phoneStatus: CrpStatus {
        switch pendant.link {
        case .connected:
            let paused = pendant.paused
            var parts: [String] = []
            if !paused { parts.append(String(localized: "每秒 \(store.packetsPerSec) 包")) }
            if let r = pendant.rssi { parts.append("\(r) dBm") }
            return CrpStatus(icon: "iphone", title: String(localized: "手机"), value: paused ? String(localized: "已暂停") : String(localized: "已连接"),
                             detail: parts.isEmpty ? "—" : parts.joined(separator: " · "), tone: paused ? V5.amber : V5.green)
        case .scanning, .connecting:
            return CrpStatus(icon: "iphone", title: String(localized: "手机"), value: String(localized: "连接中"), detail: "—", tone: V5.amber)
        case .bluetoothOff:
            return CrpStatus(icon: "iphone", title: String(localized: "手机"), value: String(localized: "蓝牙关着"), detail: "—", tone: V5.red)
        case .denied:
            return CrpStatus(icon: "iphone", title: String(localized: "手机"), value: String(localized: "没有蓝牙权限"), detail: "—", tone: V5.red)
        case .unsupported:
            return CrpStatus(icon: "iphone", title: String(localized: "手机"), value: String(localized: "这台设备没有蓝牙"), detail: "—", tone: V5.sub)
        case .off:
            return CrpStatus(icon: "iphone", title: String(localized: "手机"), value: String(localized: "未连接"), detail: "—", tone: V5.red)
        }
    }

    private var computerStatus: CrpStatus {
        if Config.demo {
            return CrpStatus(icon: "desktopcomputer", title: String(localized: "电脑"), value: String(localized: "已连接"), detail: "12 ms", tone: V5.green)
        }
        let state = link.summary
        if state.1 == 0 {
            let transfer = store.uploading ? String(localized: "在传…") :
                store.pendingMs > 0 ? String(localized: "还有 \(dur(store.pendingMs)) 没传") : String(localized: "都传了")
            return CrpStatus(icon: "desktopcomputer", title: String(localized: "电脑"), value: String(localized: "已连接"),
                             detail: state.0 + " · " + transfer, tone: V5.green)
        }
        let detail = store.pendingMs > 0 ? String(localized: "还有 \(dur(store.pendingMs)) 没传") : "—"
        return CrpStatus(icon: "desktopcomputer", title: String(localized: "电脑"), value: state.0,
                         detail: detail, tone: state.1 == 2 ? V5.red : V5.amber)
    }

    // MARK: latest utterances

    @ViewBuilder private var latest: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最新识别").font(CrpStyle.section).foregroundStyle(V5.ink)
            if feed.lines.isEmpty {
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
                    ForEach(Array(feed.lines.enumerated()), id: \.element.id) { i, line in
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

    private func lineRow(_ line: Line) -> some View {
        let fav = feed.isFavorite(line)
        return HStack(alignment: .top, spacing: 10) {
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

private struct CrpStatusCard: View {
    let status: CrpStatus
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

// MARK: - Date-grouped timeline summaries

struct TimelineSummary: Decodable, Equatable {
    let title: String
    let gist: String
    var points: [String]? = nil
    var todos: [String]? = nil
}

struct TimelineScene: Decodable, Identifiable {
    let a: Int
    let b: Int
    var scene: String? = nil
    var place: String? = nil
    let title: String
    var source: String? = nil
    var mode: String? = nil
    var n: Int? = nil
    var clear: Int? = nil
    var mine: Int? = nil
    var state: String? = nil
    var sum: TimelineSummary? = nil
    var id: Int { a }
}

struct DaySummaryItem: Decodable, Identifiable {
    let date: String
    var busy: Bool? = nil
    var model: String? = nil
    var scenes: [TimelineScene] = []
    var id: String { date }
}

private struct CrpDaysResponse: Decodable {
    let days: [String: CrpDayInfo]
}

private struct CrpDayInfo: Decodable {
    var sentences: Int? = nil
    var recorded_ms: Int? = nil
}

@MainActor
final class SummaryTimelineModel: ObservableObject {
    @Published private(set) var days: [DaySummaryItem] = []
    @Published private(set) var loading = false
    @Published private(set) var loadingMore = false
    @Published private(set) var hasMore = false
    @Published var error: String?

    private var allDates: [String] = []
    private var visible = 5
    private let pageSize = 5

    func load(reset: Bool = false) async {
        guard !loading, !loadingMore else { return }
        if reset { visible = pageSize }
        loading = true
        defer { loading = false }
        await fetch()
    }

    func loadMore() async {
        guard !loading, !loadingMore, hasMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        visible += pageSize
        await fetch()
    }

    private func fetch() async {
        if Config.demo {
            if let day = Demo.day(for: Date()) {
                let scenes: [TimelineScene] = day.dayScenes().map { sc in
                    let sum = sc.summ.map { TimelineSummary(title: $0.title, gist: $0.gist, points: $0.points, todos: $0.todos) }
                    return TimelineScene(a: sc.a, b: sc.b, title: sc.judge?.doing ?? sc.name, state: sum == nil ? "few" : "ok", sum: sum)
                }
                days = [DaySummaryItem(date: AppModel.key(Date()), busy: false, scenes: scenes)]
            } else {
                days = []
            }
            hasMore = false
            error = nil
            return
        }
        do {
            let response = try await V5API.get("/v1/days", as: CrpDaysResponse.self)
            allDates = response.days.keys.sorted(by: >)
        } catch {
            if days.isEmpty { self.error = String(localized: "加载失败") }
            return
        }
        let wanted = Array(allDates.prefix(visible))
        var out: [DaySummaryItem] = []
        for date in wanted {
            if let day = try? await V5API.get("/v1/summary?date=\(date)", as: DaySummaryItem.self) { out.append(day) }
        }
        if !wanted.isEmpty && out.isEmpty {
            self.error = String(localized: "加载失败")
        } else {
            self.error = nil
        }
        if !out.isEmpty || wanted.isEmpty { days = out }
        hasMore = visible < allDates.count
    }
}

struct SummaryTimelineView: View {
    @EnvironmentObject var app: AppModel
    @StateObject private var m = SummaryTimelineModel()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("总结").font(CrpStyle.pageTitle).foregroundStyle(V5.ink).padding(.top, 8).padding(.bottom, 14)
                if m.days.isEmpty {
                    if m.loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        VStack(spacing: 12) {
                            Text(m.error ?? String(localized: "暂无总结")).font(CrpStyle.body).foregroundStyle(m.error == nil ? V5.sub : V5.amber)
                            if m.error != nil {
                                Button(String(localized: "重新加载")) { Task { await m.load(reset: true) } }
                                    .font(CrpStyle.label).foregroundStyle(V5.accent)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                }
                ForEach(m.days) { day in
                    dayBlock(day)
                }
                if m.hasMore {
                    Button {
                        Task { await m.loadMore() }
                    } label: {
                        HStack(spacing: 8) {
                            if m.loadingMore { ProgressView() }
                            Text("加载更早").font(CrpStyle.label).foregroundStyle(V5.accent)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 14).porcelain(18)
                    }
                    .buttonStyle(.plain).disabled(m.loadingMore).padding(.top, 4)
                }
                if let e = m.error, !m.days.isEmpty {
                    Text(e).font(CrpStyle.caption).foregroundStyle(V5.amber).padding(.top, 8)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(V5Background())
        .refreshable { await m.load(reset: true) }
        .task {
            while !Task.isCancelled {
                if app.tab == 1 { await m.load() }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .onChange(of: app.tab) { _, t in
            if t == 1 { Task { await m.load() } }
        }
    }

    private func parseDay(_ key: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }

    private func dayTitle(_ key: String) -> String {
        guard let d = parseDay(key) else { return key }
        if Calendar.current.isDateInToday(d) { return String(localized: "今天") + " · " + L10n.date(d, zh: "M月d日 EEE", en: "MMMd EEE") }
        if Calendar.current.isDateInYesterday(d) { return String(localized: "昨天") + " · " + L10n.date(d, zh: "M月d日 EEE", en: "MMMd EEE") }
        return L10n.date(d, zh: "M月d日 EEE", en: "MMMd EEE")
    }

    @ViewBuilder private func dayBlock(_ day: DaySummaryItem) -> some View {
        let scenes = day.scenes.filter { $0.sum != nil || $0.state == "todo" }
        VStack(alignment: .leading, spacing: 10) {
            Text(dayTitle(day.date))
                .font(CrpStyle.section)
                .foregroundStyle(V5.ink)
                .padding(.top, 10)
            if scenes.isEmpty {
                Text("—").font(CrpStyle.body).foregroundStyle(V5.faint).padding(.vertical, 8)
            } else {
                ForEach(scenes) { s in
                    timelineRow(s)
                }
            }
        }
        .padding(.bottom, 16)
    }

    private func timelineRow(_ s: TimelineScene) -> some View {
        let hasSum = s.sum != nil
        let dot = hasSum ? V5.accent : V5.faint
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(clock(s.a)).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(V5.ink)
                Text(clock(s.b)).font(.system(size: 11).monospacedDigit()).foregroundStyle(V5.faint)
            }
            .frame(width: 40, alignment: .trailing)
            .padding(.top, 3)
            Spacer().frame(width: 10)
            VStack(alignment: .leading, spacing: 7) {
                if let sm = s.sum {
                    Text(sm.title.isEmpty ? s.title : sm.title)
                        .font(CrpStyle.rowTitle).foregroundStyle(V5.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !sm.gist.isEmpty {
                        Text(sm.gist).font(CrpStyle.body).foregroundStyle(V5.ink).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let pts = sm.points, !pts.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Circle().fill(V5.faint).frame(width: 4, height: 4)
                                    Text(p).font(.system(size: 14.5)).foregroundStyle(V5.sub).lineSpacing(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }.padding(.top, 1)
                    }
                    if let todos = sm.todos, !todos.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(todos.enumerated()), id: \.offset) { _, todo in
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Image(systemName: "checkmark.circle").font(.system(size: 12, weight: .semibold)).foregroundStyle(V5.accent)
                                    Text(todo).font(.system(size: 14.5)).foregroundStyle(V5.ink).lineSpacing(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }.padding(.top, 1)
                    }
                } else {
                    HStack(spacing: 8) {
                        Text(s.title.isEmpty ? "—" : s.title).font(CrpStyle.rowTitle).foregroundStyle(V5.sub)
                        Text("生成中").font(CrpStyle.caption).foregroundStyle(V5.faint)
                        ProgressView().controlSize(.mini)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .porcelain(18)
        }
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .top) {
                Rectangle().fill(V5.border).frame(width: 1.5).frame(maxHeight: .infinity)
                Circle().fill(dot).frame(width: 9, height: 9).padding(.top, 15)
            }
            .frame(width: 10)
            .offset(x: 53)
        }
    }
}
