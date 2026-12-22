import SwiftUI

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
    @Published private var demoFavorites: Set<String> = []
    private var demoHidden: Set<Int> = []
    private var demoText: [Int: String] = [:]
    private var generation = 0
    private var sparksAt = Date.distantPast
    private var savedKeys: Set<String> = []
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
        return "\(t)|\(quote.prefix(400))"
    }

    func isFavorite(_ line: Line) -> Bool {
        let key = sparkKey(t: line.t, quote: line.text)
        if demo { return demoFavorites.contains(key) }
        return savedKeys.contains(key)
    }

    func load(force: Bool = false) async {
        guard force || !loading else { return }
        generation &+= 1
        let ticket = generation
        if lines.isEmpty { loading = true }
        defer { if ticket == generation { loading = false } }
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
            return
        }
        do {
            let now = nowMs()
            // 真实数据里「我」可能只占一小部分；多取一些，选中「只看我」后才不会只剩一两条。
            let raw = try await Server.recentLines(from: now - 7 * 86_400_000, to: now + 60_000, minDur: 0, limit: 200)
            guard ticket == generation, !Task.isCancelled else { return }
            let visible = raw.filter { $0.hide != true && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if lines != visible { lines = visible }
            if error != nil { error = nil }
        } catch {
            guard ticket == generation, !Task.isCancelled else { return }
            self.error = String(localized: "连接中断")
            return
        }
        if force || Date().timeIntervalSince(sparksAt) >= 60 { await refreshSparks() }
    }

    private var sparkVersion = 0
    private func refreshSparks() async {
        sparkVersion &+= 1
        let ticket = sparkVersion
        async let recentTask = try? V5API.get("/v1/sparks?view=recent", as: SparkList.self)
        async let savedTask = try? V5API.get("/v1/sparks?view=saved", as: SparkList.self)
        let (recent, saved) = await (recentTask, savedTask)
        guard ticket == sparkVersion, !Task.isCancelled, let saved else { return }
        sparksAt = Date()
        var byID: [Int: SparkItem] = [:]
        for sp in (recent?.sparks ?? []) + saved.sparks { byID[sp.id] = sp }
        savedKeys = Set(byID.values.filter(\.saved).map { sparkKey(t: $0.t_ms, quote: $0.quote) })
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
            await load(force: true)
            error = nil
            return true
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            var body: [String: Any] = ["text": trimmed]
            if whoChanged { body["who"] = who ?? NSNull() }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: body, as: OK.self)
            generation &+= 1
            if let index = lines.firstIndex(where: { $0.id == line.id }) {
                lines[index] = Line(id: line.id, t: line.t, text: trimmed, lang: line.lang,
                                    who: whoChanged ? who : line.who, dur: line.dur, draft: line.draft,
                                    low: line.low, spk: line.spk, hide: line.hide)
            }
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
            generation &+= 1
            lines.removeAll { $0.id == line.id }
            return true
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: ["hidden": true], as: OK.self)
            generation &+= 1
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
            await load(force: true)
            error = nil
            return true
        } catch {
            self.error = String(localized: "恢复失败")
            return false
        }
    }
}

/// Shared transcript row. Playback is explicit so scrolling or selecting text cannot start audio.
struct TranscriptRow: View {
    let line: Line
    let stamp: String
    @ObservedObject var player: LinePlayer
    let editing: Bool
    let saved: Bool
    let disabled: Bool
    let edit: () -> Void
    let hide: () -> Void
    let favorite: () -> Void

    private var byline: String {
        switch line.who {
        case "me": return stamp + "  ·  " + String(localized: "我")
        case "other": return stamp + "  ·  " + String(localized: "别人")
        default: return stamp
        }
    }

    private func icon(_ name: String, _ text: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.body.weight(.medium)).foregroundStyle(color)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(Text(text))
    }

    var body: some View {
        let playing = player.playing == line.id
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(byline).font(CrpStyle.caption).monospacedDigit().foregroundStyle(playing ? V5.accent : V5.sub)
                Spacer(minLength: 4)
                icon(playing ? "stop.circle.fill" : "play.circle", playing ? String(localized: "停止播放") : String(localized: "听原声"), V5.accent) {
                    if playing { player.stop() } else { player.play([line]) }
                }
                if editing {
                    icon("pencil", String(localized: "编辑识别"), V5.accent) { player.stop(); edit() }
                    icon("eye.slash", String(localized: "不显示这条"), V5.sub) { player.stop(); hide() }
                } else {
                    icon(saved ? "star.fill" : "star", saved ? String(localized: "取消收藏") : String(localized: "收藏为灵感"),
                         saved ? V5.amber : V5.sub, favorite)
                }
            }
            .disabled(disabled)
            Text(verbatim: line.text)
                .font(.system(.title3, design: .default).weight(.regular))
                .lineSpacing(5).foregroundStyle(V5.ink)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if player.failed == line.id {
                Text(Config.demo ? String(localized: "演示记录没有原声") : String(localized: "暂时无法播放原声"))
                    .font(.callout).foregroundStyle(V5.amber).padding(.top, 8)
            }
        }.padding(.top, 4).padding(.bottom, 17)
    }
}

struct CrpStatusHomeV2: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var feed = CrpFeedV2Model()
    @StateObject private var player = LinePlayer()
    @State private var editingLine: Line?
    @State private var undoLine: Line?
    @State private var undoing = false
    @State private var deviceOpen = false
    @State private var searching = false
    @State private var query = ""
    @FocusState private var typing: Bool

    private var active: Bool { app.tab == 0 && scenePhase == .active && !deviceOpen && editingLine == nil }
    private var results: [Line] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return feed.shownLines }
        return feed.lines.filter { (!feed.onlyMine || $0.who == "me") && $0.text.localizedStandardContains(needle) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text(verbatim: "Cyber Ruder Plan").font(CrpStyle.brand).foregroundStyle(V5.ink)
                    Spacer(minLength: 0)
                    Button {
                        searching.toggle()
                        if !searching { query = "" }
                    } label: {
                        Image(systemName: searching ? "xmark" : "magnifyingglass")
                            .font(.title3.weight(.medium)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel(searching ? Text("取消") : Text("搜索最近的转写"))
                }.padding(.vertical, 9)
                if searching {
                    TextField("搜索最近的转写", text: $query).font(.body).focused($typing)
                        .textFieldStyle(.roundedBorder).submitLabel(.search)
                        .onAppear { typing = true }.padding(.bottom, 12)
                } else {
                    CapturePanel(active: active) { deviceOpen = true }
                }
                latest
            }.padding(.horizontal, 20).padding(.bottom, 30)
        }
        .background(V5Background())
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await feed.load(force: true) }
        .task(id: active) {
            guard active else { player.stop(); return }
            var first = true
            while !Task.isCancelled {
                await feed.load(force: first)
                first = false
                let seconds: UInt64 = feed.error == nil ? 6 : 20
                do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            }
        }
        .onDisappear { player.stop() }
        .safeAreaInset(edge: .bottom) {
            if let line = undoLine {
                HStack {
                    Text("已隐藏这条识别")
                    Spacer()
                    Button("撤销") {
                        guard !undoing else { return }
                        undoing = true
                        Task {
                            if await feed.unhide(line), undoLine?.id == line.id { undoLine = nil }
                            undoing = false
                        }
                    }.font(.headline).frame(minWidth: 56, minHeight: 44).disabled(undoing)
                }
                .padding(.horizontal, 18).padding(.vertical, 4).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 16).padding(.bottom, 6)
            }
        }
        .task(id: undoLine?.id) {
            guard undoLine != nil else { return }
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            if !undoing { undoLine = nil }
        }
        .sheet(isPresented: $deviceOpen) {
            DeviceCenterView(day: app.todayData).task { await app.refreshToday() }
        }
        .sheet(item: $editingLine) { line in
            CrpLineEditorSheet(line: line) { text, who, whoChanged in
                await feed.edit(line, text: text, who: who, whoChanged: whoChanged)
            }
        }
    }

    private func stamp(_ t: Int) -> String {
        let d = Date(timeIntervalSince1970: Double(t) / 1000)
        if Calendar.current.isDateInToday(d) { return clock(t) }
        if Calendar.current.isDateInYesterday(d) { return String(localized: "昨天") + " " + clock(t) }
        return L10n.date(d, zh: "M月d日", en: "MMMd") + " " + clock(t)
    }

    private var actions: some View {
        HStack(spacing: 14) {
            filter(String(localized: "全部"), mine: false)
            filter(String(localized: "只看我"), mine: true)
            Button(feed.editing ? String(localized: "完成") : String(localized: "编辑")) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { feed.editing.toggle() }
            }.font(.body.weight(.medium)).frame(minWidth: 44, minHeight: 44)
        }
    }

    private func filter(_ title: String, mine: Bool) -> some View {
        let selected = feed.onlyMine == mine
        return Button { feed.setOnlyMine(mine) } label: {
            Text(title).font(.body.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? V5.accent : V5.sub).frame(minWidth: 44, minHeight: 44)
                .overlay(alignment: .bottom) {
                    if selected { Capsule().fill(V5.accent).frame(height: 3) }
                }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var latest: some View {
        let rows = results
        let heading = Text("最新识别").font(CrpStyle.section).foregroundStyle(V5.ink)
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack { heading.fixedSize(); Spacer(minLength: 6); actions.fixedSize() }
                VStack(alignment: .leading, spacing: 6) { heading; actions }
            }.padding(.top, 19)
            Divider()
            if let error = feed.error {
                HStack {
                    Text(error).font(.callout).foregroundStyle(V5.amber)
                    Spacer()
                    Button("重新加载") { Task { await feed.load(force: true) } }.frame(minHeight: 44)
                }.padding(.top, 10)
            }
            if rows.isEmpty {
                if feed.loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 48)
                } else if feed.error == nil {
                    Text(!query.isEmpty ? String(localized: "没有匹配的转写") : feed.onlyMine ? String(localized: "最近没有识别到我的声音") : String(localized: "暂无识别"))
                        .font(.body).foregroundStyle(V5.sub).padding(.top, 28)
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { line in
                        TranscriptRow(line: line, stamp: stamp(line.t), player: player, editing: feed.editing,
                            saved: feed.isFavorite(line), disabled: feed.busy.contains(line.id),
                            edit: { editingLine = line },
                            hide: { Task { if await feed.hide(line) { undoLine = line } } },
                            favorite: { Task { await feed.toggle(line) } })
                        Divider()
                    }
                }
            }
        }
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
                            .font(.body)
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
            .interactiveDismissDisabled(saving || trimmed != line.text || who != originalWho)
        }
    }
}
