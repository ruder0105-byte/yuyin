import SwiftUI

// MARK: - 整理这一天
// 所有改动都真正写回家里服务：编辑文字/说话人、软隐藏。服务端据此把当天摘要标成待重算。

struct CrpEditBlock: Identifiable {
    let id: Int
    let a: Int
    let b: Int
    var lines: [Line]
}

private struct CrpLinesV2Response: Decodable {
    let lines: [Line]
    let next: String?
}

@MainActor
final class CrpDayEditV2Model: ObservableObject {
    let date: String
    @Published var blocks: [CrpEditBlock] = []
    @Published var hidden: [Line] = []
    @Published var loading = false
    @Published var working = false
    @Published var error: String?

    private let demo = Config.demo
    private let scope: TimelineScene?
    private var demoHidden: [Line] = []
    private var demoEdits: [Int: Line] = [:]
    private func pageLines(_ a: Int, _ b: Int, hidden: Bool) async throws -> [Line] {
        var cursor: String?
        var result: [Line] = []
        repeat {
            try Task.checkCancellation()
            let path = "/v1/lines?from=\(a)&to=\(b)&hidden=\(hidden ? 1 : 0)&limit=500" + (cursor.map { "&after=" + $0 } ?? "")
            let page = try await V5API.get(path, as: CrpLinesV2Response.self, cache: false)
            result.append(contentsOf: page.lines)
            guard page.next == nil || page.next != cursor else { throw Server.Failure(errorDescription: nil) }
            cursor = page.next
        } while cursor != nil
        return hidden ? Array(result.reversed()) : result
    }

    init(date: String, scope: TimelineScene? = nil) {
        self.date = date
        self.scope = scope
    }

    private func visibleBlocks() async throws -> [CrpEditBlock] {
        if let scope {
            // Fetch only this interval, including both sides of midnight for a bookmark.
            let lines = try await pageLines(scope.a, scope.b, hidden: false).filter { $0.hide != true }
            return lines.isEmpty ? [] : [CrpEditBlock(id: scope.a, a: scope.a, b: scope.b, lines: lines)]
        }
        let day = try await V5API.get("/v1/day?date=\(date)", as: DayData.self, timeout: 30, cache: false)
        return day.segments.map { seg in
            CrpEditBlock(id: seg.start_ms, a: seg.start_ms, b: seg.end_ms,
                         lines: seg.lines.filter { $0.hide != true }.sorted { $0.t < $1.t })
        }.filter { !$0.lines.isEmpty }
    }

    var visibleCount: Int { blocks.reduce(0) { $0 + $1.lines.count } }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if demo {
            if let d = CrpDates.date(date), let day = Demo.day(for: d) {
                blocks = day.segments.map { seg in
                    CrpEditBlock(id: seg.start_ms, a: seg.start_ms, b: seg.end_ms,
                                 lines: seg.lines.filter { $0.hide != true }
                            .filter { line in !demoHidden.contains(where: { $0.id == line.id }) }
                            .map { demoEdits[$0.id] ?? $0 }.sorted { $0.t < $1.t })
                }.filter { !$0.lines.isEmpty }
                hidden = demoHidden.sorted { $0.t > $1.t }
                error = nil
            }
            return
        }
        do {
            guard let (a, b) = CrpDates.bounds(date) else { error = String(localized: "日期不对"); return }
            async let dReq = visibleBlocks()
            async let hReq = pageLines(scope?.a ?? a, scope?.b ?? b, hidden: true)
            let visible = try await dReq
            let hiddenPage = try? await hReq
            try Task.checkCancellation()
            blocks = visible
            if let hiddenPage { hidden = hiddenPage }
            error = hiddenPage == nil ? String(localized: "隐藏记录加载失败，请下拉重试") : nil
        } catch {
            if !Task.isCancelled { self.error = String(localized: "加载失败") }
        }
    }

    private func removeLine(_ id: Int) {
        blocks = blocks.compactMap { block in
            var b = block
            b.lines.removeAll { $0.id == id }
            return b.lines.isEmpty ? nil : b
        }
    }

    private func replace(_ line: Line) {
        guard let bi = blocks.firstIndex(where: { $0.lines.contains(where: { $0.id == line.id }) }),
              let li = blocks[bi].lines.firstIndex(where: { $0.id == line.id }) else { return }
        blocks[bi].lines[li] = line
        if demo { demoEdits[line.id] = line }
    }

    private func editedCopy(_ line: Line, text: String, who: String?) -> Line {
        Line(id: line.id, t: line.t, text: text, lang: line.lang, who: who, dur: line.dur,
             draft: line.draft, low: line.low, spk: line.spk, hide: line.hide)
    }

    func edit(_ line: Line, text: String, who: String?, whoChanged: Bool) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { error = String(localized: "文字不能为空"); return false }
        if demo {
            replace(editedCopy(line, text: trimmed, who: whoChanged ? who : line.who))
            error = nil
            return true
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            var body: [String: Any] = ["text": trimmed]
            if whoChanged { body["who"] = who ?? NSNull() }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: body, as: OK.self)
            replace(editedCopy(line, text: trimmed, who: whoChanged ? who : line.who))
            error = nil
            return true
        } catch {
            self.error = String(localized: "保存失败")
            return false
        }
    }

    func hide(_ line: Line) async -> Bool {
        guard !working && !loading else { return false }
        working = true
        defer { working = false }
        guard !demo else {
            removeLine(line.id)
            if !demoHidden.contains(where: { $0.id == line.id }) { demoHidden.append(line) }
            hidden = demoHidden.sorted { $0.t > $1.t }
            return true
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: ["hidden": true], as: OK.self)
            removeLine(line.id)
            if !hidden.contains(where: { $0.id == line.id }) { hidden.insert(line, at: 0) }
            hidden.sort { $0.t > $1.t }
            error = nil
            return true
        } catch {
            self.error = String(localized: "隐藏失败")
            return false
        }
    }

    func hideBlock(_ block: CrpEditBlock) async {
        guard !working else { return }
        working = true
        defer { working = false }
        var completed: [Line] = []
        do {
            for line in block.lines {
                if !demo {
                    struct OK: Decodable { let ok: Bool }
                    let ack = try await V5API.send("/v1/utt/\(line.id)", json: ["hidden": true], as: OK.self)
                    guard ack.ok else { throw Server.Failure(errorDescription: nil) }
                }
                completed.append(line)
            }
            error = nil
        } catch {
            self.error = String(localized: "部分隐藏未完成，请下拉确认")
        }
        let ids = Set(completed.map(\.id))
        blocks = blocks.compactMap { block in
            var copy = block
            copy.lines.removeAll { ids.contains($0.id) }
            return copy.lines.isEmpty ? nil : copy
        }
        if demo { demoHidden.append(contentsOf: completed) }
        hidden = (hidden + completed).sorted { $0.t > $1.t }
    }

    func restore(_ line: Line) async {
        guard !working && !loading else { return }
        working = true
        defer { working = false }
        if demo {
            demoHidden.removeAll { $0.id == line.id }
            await load()
            return
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: ["hidden": false], as: OK.self)
            await load()
        } catch {
            self.error = String(localized: "恢复失败")
        }
    }
}

struct CrpDayEditV2View: View {
    let date: String
    let scope: TimelineScene?
    @State private var query = ""
    @StateObject private var player = LinePlayer()
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @StateObject private var m: CrpDayEditV2Model
    @State private var editingLine: Line?
    @State private var showHidden = false
    @State private var pendingBlock: CrpEditBlock?

    init(date: String, scope: TimelineScene? = nil) {
        self.scope = scope
        self.date = date
        _m = StateObject(wrappedValue: CrpDayEditV2Model(date: date, scope: scope))
    }

    private var results: [CrpEditBlock] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard scope != nil || !needle.isEmpty else { return m.blocks }
        return m.blocks.compactMap { block in
            let matched = block.lines.filter { line in
                if let scope, !(scope.a..<max(scope.a, scope.b)).contains(line.t) { return false }
                return needle.isEmpty || line.text.localizedStandardContains(needle)
            }
            guard let first = matched.first, let last = matched.last else { return nil }
            return CrpEditBlock(id: block.id, a: first.t, b: last.t + (last.dur ?? 0), lines: matched)
        }
    }

    var body: some View {
        NavigationStack {
            content
                .background(V5Background())
                .navigationTitle(scope == nil ? String(localized: "整理这一天") : String(localized: "查看原文"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }.disabled(m.working)
                    }
                }
                .task { await m.load() }
                .refreshable { if !m.working { await m.load() } }
                .onDisappear { player.stop() }
                .onChange(of: phase) { _, p in if p != .active { player.stop() } }
                .sheet(item: $editingLine) { line in
                    CrpLineEditorSheet(line: line) { text, who, whoChanged in
                        await m.edit(line, text: text, who: who, whoChanged: whoChanged)
                    }
                }
                .sheet(isPresented: $showHidden) { CrpHiddenLinesV2View(model: m) }
                .confirmationDialog("隐藏整段？", isPresented: Binding(get: { pendingBlock != nil }, set: { if !$0 { pendingBlock = nil } }),
                                    titleVisibility: .visible, presenting: pendingBlock) { block in
                    Button("隐藏整段", role: .destructive) {
                        player.stop()
                        Task { await m.hideBlock(block) }
                    }
                    Button("取消", role: .cancel) { pendingBlock = nil }
                } message: { block in
                    Text("这段的 \(block.lines.count) 句不再参与总结，可在已隐藏里恢复。")
                }
                .overlay {
                    if m.working {
                        ZStack {
                            Color.black.opacity(0.10).ignoresSafeArea()
                            ProgressView().padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
        }.interactiveDismissDisabled(m.working)
    }

    private var content: some View {
        let blocks = results
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(CrpDates.dayTitle(date)).font(CrpStyle.section)
                    Spacer()
                    if !m.hidden.isEmpty {
                        Button {
                            player.stop(); showHidden = true
                        } label: { Text("已隐藏 \(m.hidden.count) 条").font(.body).frame(minHeight: 44) }
                    }
                }.padding(.top, 12)
                if let scope {
                    Text(scope.sum?.title ?? scope.title).font(.headline).padding(.top, 8)
                }
                TextField("搜索原文", text: $query).textFieldStyle(.roundedBorder)
                    .submitLabel(.search).padding(.vertical, 12)
                if let e = m.error { Text(e).font(.callout).foregroundStyle(V5.amber) }
                if m.loading && m.blocks.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 50)
                } else if blocks.isEmpty && m.error == nil {
                    Text(!query.isEmpty ? String(localized: "没有匹配的转写") :
                         scope == nil ? String(localized: "这一天没有可整理的转写") : String(localized: "这段时间没有转写"))
                        .font(.body).foregroundStyle(V5.sub).padding(.top, 40)
                } else {
                    ForEach(blocks) { block in
                        HStack {
                            Text("\(clock(block.a))–\(clock(block.b))").font(.headline).monospacedDigit()
                            Spacer()
                            if scope == nil && query.isEmpty {
                                Button("隐藏整段") { pendingBlock = block }.font(.body)
                                    .foregroundStyle(V5.sub).frame(minHeight: 44).disabled(m.working || m.loading)
                            }
                        }.padding(.top, 14).padding(.bottom, 4)
                        ForEach(block.lines) { line in
                            Divider()
                            TranscriptRow(line: line, stamp: clock(line.t), player: player, editing: true, saved: false,
                                          disabled: m.working || m.loading, edit: { editingLine = line },
                                          hide: { Task { _ = await m.hide(line) } }, favorite: {})
                        }
                    }
                }
            }
            .foregroundStyle(V5.ink).padding(.horizontal, 20).padding(.bottom, 28)
        }.scrollDismissesKeyboard(.interactively)
    }
}

private struct CrpHiddenLinesV2View: View {
    @ObservedObject var model: CrpDayEditV2Model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.hidden.isEmpty {
                    Text("没有隐藏的记录").font(CrpStyle.body).foregroundStyle(V5.sub)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(model.hidden) { line in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(clock(line.t)).font(.callout).monospacedDigit().foregroundStyle(V5.sub)
                                Text(line.text).font(.body).foregroundStyle(V5.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 3)
                            Button("恢复") { Task { await model.restore(line) } }.disabled(model.working || model.loading)
                                .font(.headline).frame(minHeight: 44).foregroundStyle(V5.accent)
                                .buttonStyle(.plain)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(V5Background())
            .navigationTitle("已隐藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}
