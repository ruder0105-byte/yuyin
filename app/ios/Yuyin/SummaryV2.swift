import SwiftUI

// MARK: - Calendar helpers

enum CrpDates {
    static var cal: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func key(_ d: Date) -> String { dayFormatter.string(from: d) }
    static func date(_ key: String) -> Date? { dayFormatter.date(from: key) }

    static func todayKey() -> String { key(Date()) }

    static func monthStart(_ d: Date) -> Date {
        let c = cal.dateComponents([.year, .month], from: d)
        return cal.date(from: c) ?? d
    }

    static func shiftMonth(_ d: Date, _ delta: Int) -> Date {
        cal.date(byAdding: .month, value: delta, to: monthStart(d)) ?? d
    }

    static func bounds(_ key: String) -> (Int, Int)? {
        guard let d = date(key) else { return nil }
        let a = cal.startOfDay(for: d)
        guard let b = cal.date(byAdding: .day, value: 1, to: a) else { return nil }
        return (Int(a.timeIntervalSince1970 * 1000), Int(b.timeIntervalSince1970 * 1000))
    }

    static func monthTitle(_ d: Date) -> String {
        if L10n.zh {
            let c = cal.dateComponents([.year, .month], from: d)
            return String(format: "%d年%d月", c.year ?? 0, c.month ?? 0)
        }
        let f = DateFormatter(); f.locale = L10n.locale; f.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return f.string(from: d)
    }

    static func dayTitle(_ key: String) -> String {
        guard let d = date(key) else { return key }
        return L10n.date(d, zh: "M月d日 EEE", en: "MMMd EEE")
    }

    /// 周一开头的日历格；包含本月前后补齐的日期。
    static func monthCells(_ month: Date, selected: String, today: String, data: Set<String>) -> [CrpCalCell] {
        let first = monthStart(month)
        let weekday = cal.component(.weekday, from: first)              // 1 = 周日
        let leading = (weekday + 5) % 7                                 // 周一为 0
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        let rows = (leading + count + 6) / 7
        return (0..<(rows * 7)).compactMap { i in
            guard let d = cal.date(byAdding: .day, value: i - leading, to: first) else { return nil }
            let k = key(d)
            return CrpCalCell(id: k, key: k, day: cal.component(.day, from: d), inMonth: cal.isDate(d, equalTo: first, toGranularity: .month),
                              isToday: k == today, isSelected: k == selected, hasData: data.contains(k))
        }
    }
}

struct CrpCalCell: Identifiable {
    let id: String
    let key: String
    let day: Int
    let inMonth: Bool
    let isToday: Bool
    let isSelected: Bool
    let hasData: Bool
}

// MARK: - Summary model

struct CrpSummaryV2Response: Decodable {
    let date: String
    var busy: Bool? = nil
    var dirty: Bool? = nil
    var scenes: [TimelineScene] = []
}

private struct CrpV2DaysResponse: Decodable {
    let days: [String: CrpV2DayInfo]
}

private struct CrpV2DayInfo: Decodable {
    var sentences: Int? = nil
    var recorded_ms: Int? = nil
}

private struct CrpV2RefreshAck: Decodable {
    var ok: Bool? = nil
    var busy: Bool? = nil
}

@MainActor
final class CrpSummaryV2Model: ObservableObject {
    @Published var days: Set<String> = []
    @Published var daySentences: [String: Int] = [:]
    @Published var selected = CrpDates.todayKey()
    @Published var month = CrpDates.monthStart(Date())
    @Published var summary: CrpSummaryV2Response?
    @Published var dayData: DayData?
    @Published var loading = false
    @Published var error: String?
    @Published var refreshing = false
    @Published var daysLoaded = false
    private let demo = Config.demo
    private var requestID = 0
    private var picked = false
    private var lastToday = CrpDates.todayKey()
    @Published private(set) var refreshID = 0
    @Published var offline = false

    var busy: Bool { refreshing || summary?.busy == true }
    var dirty: Bool { summary?.dirty == true }
    var hasData: Bool {
        if let d = dayData { return d.sentences > 0 || !(summary?.scenes.isEmpty ?? true) }
        return days.contains(selected) || !(summary?.scenes.isEmpty ?? true)
    }
    var dayCount: Int {
        dayData?.sentences ?? daySentences[selected] ?? summary?.scenes.reduce(0) { $0 + ($1.n ?? 0) } ?? 0
    }
    var visibleScenes: [TimelineScene] {
        (summary?.scenes ?? []).filter { $0.sum != nil || $0.state == "todo" }
    }

    func loadInitial() async {
        let current = CrpDates.todayKey()
        if selected == lastToday && current != lastToday { select(current) }
        lastToday = current
        if demo {
            days = Set((0..<3).compactMap { CrpDates.cal.date(byAdding: .day, value: -$0, to: Date()).map(CrpDates.key) })
        } else {
            let live = try? await V5API.get("/v1/days", as: CrpV2DaysResponse.self)
            guard !Task.isCancelled else { return }
            if let r = live ?? V5API.cached("/v1/days", as: CrpV2DaysResponse.self) {
                days = Set(r.days.keys)
                daySentences = r.days.mapValues { $0.sentences ?? 0 }
            }
        }
        if !daysLoaded && !picked && !days.contains(selected), let last = days.max() {
            select(last)
        }
        daysLoaded = true
    }

    func loadSelected() async {
        requestID &+= 1
        let ticket = requestID
        let key = selected
        if demo {
            guard days.contains(key), let d = CrpDates.date(key), let day = Demo.day(for: d) else {
                summary = CrpSummaryV2Response(date: key, busy: false, dirty: false, scenes: [])
                dayData = nil
                return
            }
            let scenes: [TimelineScene] = day.dayScenes().map { sc in
                let sum = sc.summ.map { TimelineSummary(title: $0.title, gist: $0.gist, points: $0.points, todos: $0.todos) }
                return TimelineScene(a: sc.a, b: sc.b, title: sc.judge?.doing ?? sc.name, state: sum == nil ? "few" : "ok", sum: sum)
            }
            summary = CrpSummaryV2Response(date: key, busy: false, dirty: false, scenes: scenes)
            dayData = day
            error = nil
            return
        }
        let path = "/v1/summary?date=\(key)"
        if summary == nil { loading = true }
        defer { if ticket == requestID && loading { loading = false } }
        do {
            async let summaryRequest = V5API.get(path, as: CrpSummaryV2Response.self)
            let revision = dayData?.date == key ? dayData?.rev : nil
            async let dayRequest = Server.day(key, rev: revision)
            let fresh = try await summaryRequest
            let day = try? await dayRequest
            guard ticket == requestID, selected == key, fresh.date == key, !Task.isCancelled else { return }
            summary = fresh
            if let day, day.date == key {
                dayData = day
                if day.sentences > 0 { days.insert(key) }
            }
            offline = false
            error = nil
        } catch {
            guard ticket == requestID, selected == key, !Task.isCancelled else { return }
            if summary == nil, let cached = V5API.cached(path, as: CrpSummaryV2Response.self), cached.date == key {
                summary = cached
                dayData = Cache.load("day-" + key, as: DayData.self)?.0
            }
            offline = true
            self.error = summary == nil ? String(localized: "加载失败") : String(localized: "连接中断，显示上次保存的总结")
        }
    }

    func monitor() async {
        while !Task.isCancelled {
            await loadSelected()
            if demo { return }
            // One foreground loop per selection, including user-initiated long jobs.
            let delay: UInt64 = offline ? 25 : busy ? 8 : selected == CrpDates.todayKey() ? 35 : 180
            do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) } catch { return }
            if selected == lastToday, lastToday != CrpDates.todayKey() {
                await loadInitial()
                return
            }
        }
    }

    func select(_ key: String) {
        picked = true
        if let d = CrpDates.date(key) { month = CrpDates.monthStart(d) }
        guard key != selected else { return }
        requestID &+= 1
        selected = key
        summary = nil
        dayData = nil
        loading = false
        refreshing = false
        offline = false
        error = nil
    }

    func shift(_ amount: Int, expanded: Bool) {
        if expanded { month = CrpDates.shiftMonth(month, amount) }
        else if let d = CrpDates.date(selected), let day = CrpDates.cal.date(byAdding: .day, value: 7 * amount, to: d) {
            select(CrpDates.key(day))
        }
    }

    func reSummarize() async {
        guard !busy, !offline else { return }
        let key = selected
        refreshing = true
        defer { if key == selected { refreshing = false } }
        do {
            let ack = try await V5API.send("/v1/summary/refresh", json: ["date": key], as: CrpV2RefreshAck.self)
            guard selected == key else { return }
            guard ack.ok == true else { error = String(localized: "重新总结没启动，请重试"); return }
            summary?.busy = ack.busy
            refreshID &+= 1
        } catch {
            if selected == key { self.error = String(localized: "重新总结没启动，请重试") }
        }
    }
}

// MARK: - Day reader

struct CrpSummaryCalendarV2: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @StateObject private var m = CrpSummaryV2Model()
    private struct Selection: Identifiable {
        let id = UUID()
        let date: String
        let scope: TimelineScene?
    }
    @State private var editor: Selection?
    @State private var expanded = false
    @State private var showTip = false
    @State private var open: Set<Int> = []

    private var active: Bool { app.tab == 1 && phase == .active && editor == nil }
    private var queryID: String { active && m.daysLoaded ? "\(m.selected)-\(m.refreshID)" : "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("总结").font(CrpStyle.pageTitle).foregroundStyle(V5.ink)
                    Spacer()
                    Button("今天") { m.select(CrpDates.todayKey()); expanded = false }
                        .font(.headline).frame(minWidth: 44, minHeight: 44)
                }.padding(.top, 10).padding(.bottom, 10)
                calendar
                if !m.daysLoaded || (m.summary == nil && m.error == nil) {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 48)
                } else {
                    if let e = m.error {
                        HStack {
                            Text(e).font(.callout).foregroundStyle(V5.amber)
                            Spacer()
                            Button("重新加载") { Task { await m.loadInitial(); await m.loadSelected() } }
                                .frame(minHeight: 44)
                        }.padding(.top, 10)
                    }
                    if m.summary != nil { daySection }
                }
            }.padding(.horizontal, 20).padding(.bottom, 36)
        }
        .background(V5Background())
        .refreshable { await m.loadInitial(); await m.loadSelected() }
        .task(id: active) {
            guard active else { return }
            if let t = app.openScene {
                let date = CrpDates.key(Date(timeIntervalSince1970: Double(t) / 1000))
                app.openScene = nil
                m.select(date)
                let scene = TimelineScene(a: t - 120_000, b: t + 120_000, title: clock(t))
                editor = Selection(date: date, scope: scene)
            } else {
                await m.loadInitial()
            }
        }
        .task(id: queryID) { if !queryID.isEmpty { await m.monitor() } }
        .onChange(of: type) { _, size in if size >= .xxLarge { expanded = false } }
        .onChange(of: m.selected) { _, _ in open = []; showTip = false }
        .sheet(item: $editor) { selection in
            CrpDayEditV2View(date: selection.date, scope: selection.scope)
        }
    }

    private var calendar: some View {
        let month = CrpDates.monthCells(m.month, selected: m.selected, today: CrpDates.todayKey(), data: m.days)
        let first = ((month.firstIndex { $0.isSelected } ?? 0) / 7) * 7
        let cells = expanded ? month : Array(month.dropFirst(first).prefix(7))
        let names = L10n.zh ? ["一","二","三","四","五","六","日"] : ["M","T","W","T","F","S","S"]
        return VStack(spacing: 6) {
            HStack(spacing: 0) {
                if type >= .xxLarge {
                    DatePicker("选择日期", selection: Binding(get: { CrpDates.date(m.selected) ?? Date() },
                        set: { m.select(CrpDates.key($0)); expanded = false }), displayedComponents: .date)
                        .datePickerStyle(.compact).labelsHidden()
                } else {
                    Button {
                        if let date = CrpDates.date(m.selected) { m.month = CrpDates.monthStart(date) }
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 7) {
                            Text(expanded ? CrpDates.monthTitle(m.month) : CrpDates.dayTitle(m.selected))
                                .font(.title3.weight(.semibold)).foregroundStyle(V5.ink)
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.body.weight(.medium))
                        }.frame(minHeight: 44)
                    }.accessibilityIdentifier("calendar-toggle")
                }
                Spacer()
                Button { m.shift(-1, expanded: expanded) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(expanded ? Text("上个月") : Text("上一周"))
                Button { m.shift(1, expanded: expanded) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(expanded ? Text("下个月") : Text("下一周"))
            }
            if type < .xxLarge {
                HStack(spacing: 0) {
                    ForEach(names.indices, id: \.self) { i in
                        Text(names[i]).font(.callout).foregroundStyle(V5.sub).frame(maxWidth: .infinity)
                    }
                }.accessibilityHidden(true)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                    ForEach(cells) { c in dayButton(c) }
                }
            }
        }.padding(.bottom, 15)
    }

    private func dayButton(_ c: CrpCalCell) -> some View {
        Button {
            m.select(c.key)
            expanded = false
        } label: {
            Text("\(c.day)").font(.body.weight(c.isSelected || c.isToday ? .bold : .regular))
                .monospacedDigit().foregroundStyle(c.isSelected ? V5.onAccent : c.isToday ? V5.accent : c.inMonth ? V5.ink : V5.sub)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background {
                    if c.isSelected { RoundedRectangle(cornerRadius: 15).fill(V5.accent) }
                    else if c.isToday { RoundedRectangle(cornerRadius: 15).strokeBorder(V5.accent, lineWidth: 1.5) }
                }
                .overlay(alignment: .bottom) {
                    if c.hasData { Circle().fill(c.isSelected ? V5.onAccent : V5.accent).frame(width: 5, height: 5).padding(.bottom, 5) }
                }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(Text(verbatim: c.key))
        .accessibilityValue(c.hasData ? Text("有记录") : Text(""))
        .accessibilityAddTraits(c.isSelected ? .isSelected : [])
    }

    @ViewBuilder private var daySection: some View {
        Divider()
        if !m.offline && (m.busy || m.dirty) {
            HStack(spacing: 10) {
                if m.busy { ProgressView() }
                Text(m.busy ? String(localized: "正在更新总结") : String(localized: "原文已改，以下是旧总结")).font(.callout)
                Spacer()
                if !m.busy {
                    Button("重新总结") { Task { await m.reSummarize() } }.font(.headline).frame(minHeight: 44)
                }
            }.padding(.vertical, 10).foregroundStyle(V5.accent)
        }
        HStack {
            Text("全天总结").font(.headline).foregroundStyle(V5.sub)
            Spacer()
            Button {
                editor = Selection(date: m.selected, scope: nil)
            } label: {
                Label("整理这一天", systemImage: "square.and.pencil").font(.body.weight(.medium)).frame(minHeight: 44)
            }.disabled(m.offline || (!m.hasData && !m.days.contains(m.selected)))
        }.padding(.top, 10)
        if !m.hasData {
            Text("这一天没有记录").font(.body).foregroundStyle(V5.sub)
                .frame(maxWidth: .infinity).padding(.vertical, 44)
        } else {
            if let ai = m.dayData?.day_ai, !ai.headline.isEmpty {
                article(ai)
            } else if !m.busy {
                Text("暂无全天总结").font(.body).foregroundStyle(V5.sub).padding(.vertical, 10)
            }
            HStack {
                Text("分段总结").font(CrpStyle.section).foregroundStyle(V5.ink)
                Spacer()
                Text("\(m.dayCount) 句").font(.callout).monospacedDigit().foregroundStyle(V5.sub)
            }.padding(.top, 26).padding(.bottom, 10)
            if m.visibleScenes.isEmpty {
                Text("暂无分段总结").font(.body).foregroundStyle(V5.sub).padding(.vertical, 12)
            } else {
                ForEach(m.visibleScenes) { s in
                    Divider()
                    sceneRow(s)
                }
            }
        }
    }

    private func article(_ ai: DayAI) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: ai.headline).font(.title2.weight(.semibold)).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let body = ai.body, !body.isEmpty {
                Text(verbatim: body).font(.body).lineSpacing(5).textSelection(.enabled)
            }
            items(ai.highlights ?? [], todo: false)
            if let tip = ai.tip, !tip.isEmpty {
                DisclosureGroup(isExpanded: $showTip) {
                    Text(verbatim: tip).font(.body).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
                } label: { Text("建议").font(.body).foregroundStyle(V5.sub).frame(minHeight: 44) }
            }
        }.foregroundStyle(V5.ink).padding(.top, 5)
    }

    private func items(_ strings: [String], todo: Bool) -> some View {
        ForEach(Array(strings.enumerated()), id: \.offset) { _, value in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if todo { Image(systemName: "square").foregroundStyle(V5.accent).accessibilityHidden(true) }
                else { Text("–").foregroundStyle(V5.accent).accessibilityHidden(true) }
                Text(verbatim: value).font(.body).lineSpacing(4).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sceneRow(_ s: TimelineScene) -> some View {
        let points = s.sum?.points ?? []
        let todos = s.sum?.todos ?? []
        let title = s.sum?.title ?? ""
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("\(clock(s.a)) – \(clock(s.b))").font(.callout).monospacedDigit().foregroundStyle(V5.sub)
                Spacer()
                Button {
                    editor = Selection(date: m.selected, scope: s)
                } label: {
                    Label("查看原文", systemImage: "text.alignleft").font(.callout.weight(.medium)).frame(minHeight: 44)
                }.disabled(m.offline).accessibilityIdentifier("scene-source-\(s.a)")
            }
            Text(verbatim: title.isEmpty ? s.title : title).font(CrpStyle.rowTitle)
                .fixedSize(horizontal: false, vertical: true)
            if let sm = s.sum, !sm.gist.isEmpty {
                Text(verbatim: sm.gist).font(.body).lineSpacing(5).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else if s.sum == nil {
                Text(m.busy ? String(localized: "正在更新总结") : String(localized: "暂无分段总结"))
                    .foregroundStyle(V5.sub)
            }
            if !points.isEmpty || !todos.isEmpty {
                DisclosureGroup(isExpanded: Binding(get: { open.contains(s.id) }, set: { on in
                    if on { open.insert(s.id) } else { open.remove(s.id) }
                })) {
                    VStack(alignment: .leading, spacing: 10) {
                        items(points, todo: false)
                        items(todos, todo: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } label: { Text("要点与待办").foregroundStyle(V5.accent).frame(minHeight: 44) }
            }
        }.foregroundStyle(V5.ink).padding(.top, 5).padding(.bottom, 19)
    }
}
