import SwiftUI

// MARK: - Calendar helpers

enum CrpDates {
    static let cal = Calendar(identifier: .gregorian)

    static func key(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func date(_ key: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }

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
        if demo {
            let now = Date()
            days = Set((0..<3).compactMap { CrpDates.cal.date(byAdding: .day, value: -$0, to: now).map(CrpDates.key) })
            daysLoaded = true
            if !days.contains(selected), let latest = days.sorted().last { selected = latest }
            month = CrpDates.monthStart(CrpDates.date(selected) ?? now)
            await loadSelected()
            return
        }
        do {
            let r = try await V5API.get("/v1/days", as: CrpV2DaysResponse.self)
            let wasLoaded = daysLoaded
            days = Set(r.days.keys)
            daySentences = r.days.mapValues { $0.sentences ?? 0 }
            daysLoaded = true
            if !wasLoaded || !days.contains(selected) {
                if days.contains(CrpDates.todayKey()) {
                    selected = CrpDates.todayKey()
                } else if let latest = days.sorted().last {
                    selected = latest
                }
                month = CrpDates.monthStart(CrpDates.date(selected) ?? Date())
            }
        } catch {
            if days.isEmpty { self.error = String(localized: "加载失败") }
        }
        await loadSelected()
    }

    func loadSelected() async {
        let key = selected
        if demo {
            guard let d = CrpDates.date(key), let day = Demo.day(for: d) else {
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
        loading = true
        defer { if selected == key { loading = false } }
        do {
            async let a = V5API.get("/v1/summary?date=\(key)", as: CrpSummaryV2Response.self)
            async let b = V5API.get("/v1/day?date=\(key)", as: DayData.self)
            let s = try await a
            let d = try? await b
            guard selected == key else { return }
            summary = s
            if let d { dayData = d }
            error = nil
        } catch {
            guard selected == key else { return }
            if summary == nil { self.error = String(localized: "加载失败") }
        }
    }

    func select(_ key: String) {
        guard key != selected || summary == nil else { return }
        selected = key
        summary = nil
        dayData = nil
        if let d = CrpDates.date(key) { month = CrpDates.monthStart(d) }
        Task { await loadSelected() }
    }

    func previousMonth() { withAnimation(.easeInOut(duration: 0.16)) { month = CrpDates.shiftMonth(month, -1) } }
    func nextMonth() { withAnimation(.easeInOut(duration: 0.16)) { month = CrpDates.shiftMonth(month, 1) } }

    func goToday() {
        let today = CrpDates.todayKey()
        selected = today
        summary = nil
        dayData = nil
        month = CrpDates.monthStart(Date())
        Task { await loadSelected() }
    }

    /// 点「重新总结」：服务端后台按修订后的转写重算分段与全天；这里轮询到 busy 结束。
    func reSummarize() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        if demo {
            try? await Task.sleep(nanoseconds: 900_000_000)
            await loadSelected()
            return
        }
        let key = selected
        do {
            _ = try await V5API.send("/v1/summary/refresh", json: ["date": key], as: CrpV2RefreshAck.self)
        } catch {
            self.error = String(localized: "重新总结没启动，请重试")
            return
        }
        for _ in 0..<300 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if selected != key { return }
            await loadSelected()
            if key == selected, summary?.busy != true {
                if summary?.dirty == true {
                    self.error = String(localized: "重新总结没完成，请重试")
                }
                return
            }
        }
        if selected == key { self.error = String(localized: "重新总结还在进行，稍后再看") }
    }
}

// MARK: - Summary view

struct CrpSummaryCalendarV2: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @StateObject private var m = CrpSummaryV2Model()
    @State private var showEditor = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("总结").font(CrpStyle.pageTitle).foregroundStyle(V5.ink)
                    .padding(.top, 8).padding(.bottom, 12)
                calendar
                if m.summary == nil && m.loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 44)
                } else if let e = m.error, m.summary == nil {
                    VStack(spacing: 12) {
                        Text(e).font(CrpStyle.body).foregroundStyle(V5.amber)
                        Button("重新加载") { Task { await m.loadInitial() } }
                            .font(CrpStyle.label).foregroundStyle(V5.accent)
                    }.frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    daySection
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 30)
        }
        .background(V5Background())
        .refreshable { await m.loadInitial() }
        .task {
            while !Task.isCancelled {
                if app.tab == 1 {
                    if !m.daysLoaded { await m.loadInitial() } else { await m.loadSelected() }
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        .sheet(isPresented: $showEditor, onDismiss: { Task { await m.loadSelected() } }) {
            CrpDayEditV2View(date: m.selected)
        }
    }

    // MARK: calendar card

    private var calendar: some View {
        let cells = CrpDates.monthCells(m.month, selected: m.selected, today: CrpDates.todayKey(), data: m.days)
        let week = L10n.zh ? ["一", "二", "三", "四", "五", "六", "日"] : ["M", "T", "W", "T", "F", "S", "S"]
        return VStack(spacing: 0) {
            HStack(alignment: .center) {
                Text(CrpDates.monthTitle(m.month)).font(.system(size: 15, weight: .bold)).foregroundStyle(V5.ink)
                Spacer()
                Button { m.previousMonth() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(V5.sub).accessibilityLabel(Text("上个月"))
                Button { m.nextMonth() } label: {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(V5.sub).accessibilityLabel(Text("下个月"))
                Button("今天") { m.goToday() }
                    .font(.system(size: 11.5, weight: .bold)).foregroundStyle(V5.accent)
                    .padding(.horizontal, 8).frame(height: 27)
                    .background(V5.accent.opacity(0.10), in: Capsule())
                    .padding(.leading, 3)
            }
            .padding(.top, 13).padding(.horizontal, 14).padding(.bottom, 8)
            HStack(spacing: 0) {
                ForEach(Array(week.enumerated()), id: \.offset) { _, w in
                    Text(w).font(.system(size: 11, weight: .semibold)).foregroundStyle(V5.faint).frame(maxWidth: .infinity)
                }
            }.padding(.horizontal, 8).padding(.bottom, 3)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 1) {
                ForEach(cells) { cell in calendarCell(cell) }
            }
            .padding(.horizontal, 8).padding(.bottom, 9)
        }
        .porcelain(23)
    }

    private func calendarCell(_ c: CrpCalCell) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { m.select(c.key) }
        } label: {
            ZStack {
                if c.isSelected {
                    Circle().fill(V5.accent).frame(width: 33, height: 33)
                } else if c.isToday {
                    Circle().stroke(V5.accent.opacity(0.55), lineWidth: 1.2).frame(width: 31, height: 31)
                }
                Text("\(c.day)")
                    .font(.system(size: 14, weight: c.isSelected || c.isToday ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(c.isSelected ? V5.onAccent : !c.inMonth ? V5.faint.opacity(0.55) : c.isToday ? V5.accent : V5.ink)
                if c.hasData {
                    Circle().fill(c.isSelected ? V5.onAccent : V5.accent).frame(width: 4, height: 4).offset(y: 13)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 35)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(dayAccessibility(c)))
        .accessibilityAddTraits(c.isSelected ? .isSelected : [])
    }

    private func dayAccessibility(_ c: CrpCalCell) -> String {
        let parts = c.key.split(separator: "-")
        if parts.count == 3 { return "\(parts[0])-\(parts[1])-\(parts[2])" }
        return c.key
    }

    // MARK: selected day

    @ViewBuilder private var daySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(CrpDates.dayTitle(m.selected)).font(CrpStyle.section).foregroundStyle(V5.ink)
                if m.dayCount > 0 {
                    Text("\(m.dayCount) 句").font(CrpStyle.caption).foregroundStyle(V5.faint)
                }
                Spacer()
                Button {
                    showEditor = true
                } label: {
                    Label("整理这一天", systemImage: "square.and.pencil")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(m.hasData ? V5.accent : V5.faint)
                        .padding(.horizontal, 9).frame(height: 30)
                        .background((m.hasData ? V5.accent : V5.faint).opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!m.hasData || m.busy)
            }
            .padding(.top, 14).padding(.bottom, 9)

            if m.busy || m.dirty {
                HStack(spacing: 8) {
                    if m.busy { ProgressView().controlSize(.small) }
                    Text(m.busy ? String(localized: "正在重新总结…") : String(localized: "有改动，待重新总结"))
                        .font(CrpStyle.caption).foregroundStyle(V5.accent)
                    Spacer()
                    if !m.busy {
                        Button("重新总结") { Task { await m.reSummarize() } }
                            .font(.system(size: 12.5, weight: .bold)).foregroundStyle(V5.onAccent)
                            .padding(.horizontal, 11).frame(height: 30)
                            .background(V5.accent, in: Capsule())
                            .disabled(m.refreshing)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(V5.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                .padding(.bottom, 9)
            }

            if !m.hasData {
                VStack(spacing: 7) {
                    Image(systemName: "calendar").font(.system(size: 24, weight: .light)).foregroundStyle(V5.faint)
                    Text("这一天没有记录").font(CrpStyle.body).foregroundStyle(V5.sub)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 36)
            } else {
                dailyCard.padding(.bottom, 13)
                segments
            }

            if let e = m.error, m.summary != nil {
                Text(e).font(CrpStyle.caption).foregroundStyle(V5.amber).padding(.top, 8)
            }
        }
    }

    private var dailyCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("全天总结").font(.system(size: 11, weight: .bold)).tracking(0.8).foregroundStyle(V5.accent).padding(.bottom, 6)
            if let ai = m.dayData?.day_ai, !ai.headline.isEmpty {
                Text(ai.headline)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(V5.ink)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 7)
                if let body = ai.body, !body.isEmpty {
                    Text(body).font(.system(size: 14)).foregroundStyle(V5.sub).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                }
                if let points = ai.highlights, !points.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Circle().fill(V5.accent).frame(width: 4, height: 4)
                                Text(p).font(.system(size: 13.5)).foregroundStyle(V5.ink).lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.padding(.bottom, 4)
                }
                if let tip = ai.tip, !tip.isEmpty {
                    Divider().overlay(V5.accent.opacity(scheme == .dark ? 0.30 : 0.14)).padding(.top, 4).padding(.bottom, 8)
                    Text(tip).font(.system(size: 12, weight: .semibold)).foregroundStyle(V5.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) {
                    if m.busy { ProgressView().controlSize(.small) }
                    Text(m.busy ? String(localized: "正在重新总结…") : m.dirty ? String(localized: "有改动，待重新总结") : String(localized: "—"))
                        .font(CrpStyle.body).foregroundStyle(V5.sub)
                }.padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [V5.dyn(0xFFFFFF, 0x1A1E2D), V5.dyn(0xF2F2FF, 0x20243A)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(V5.accent.opacity(scheme == .dark ? 0.28 : 0.22), lineWidth: 0.7))
        .shadow(color: scheme == .dark ? .black.opacity(0.34) : V5.shadow.opacity(0.07),
                radius: 12, y: scheme == .dark ? 6 : 4)
    }

    @ViewBuilder private var segments: some View {
        let scenes = m.visibleScenes
        HStack(alignment: .firstTextBaseline) {
            Text("分段总结").font(CrpStyle.section).foregroundStyle(V5.ink)
            Spacer()
            if !scenes.isEmpty {
                Text("\(scenes.count) 段").font(CrpStyle.caption).foregroundStyle(V5.faint)
            }
        }
        .padding(.horizontal, 2).padding(.bottom, 9)
        if scenes.isEmpty {
            Text(m.dirty ? String(localized: "有改动，待重新总结") : String(localized: "—"))
                .font(CrpStyle.body).foregroundStyle(V5.sub).padding(.vertical, 12)
        } else {
            ForEach(scenes) { s in timelineRow(s) }
        }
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
                        Text(m.dirty ? String(localized: "待重新总结") : String(localized: "生成中"))
                            .font(CrpStyle.caption).foregroundStyle(V5.faint)
                        if m.busy || m.dirty == false { ProgressView().controlSize(.mini) }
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
        .padding(.bottom, 6)
    }
}
