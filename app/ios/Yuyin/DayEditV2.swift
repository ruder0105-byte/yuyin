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
    private var demoHidden: [Line] = []

    init(date: String) { self.date = date }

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
                            .sorted { $0.t < $1.t })
                }.filter { !$0.lines.isEmpty }
                hidden = demoHidden.sorted { $0.t > $1.t }
                error = nil
            }
            return
        }
        do {
            guard let (a, b) = CrpDates.bounds(date) else { error = String(localized: "日期不对"); return }
            async let dReq = V5API.get("/v1/day?date=\(date)", as: DayData.self)
            async let hReq = V5API.get("/v1/lines?from=\(a)&to=\(b)&desc=1&limit=200&hidden=1", as: CrpLinesV2Response.self)
            let day = try await dReq
            let hiddenPage = try? await hReq
            blocks = day.segments.map { seg in
                CrpEditBlock(id: seg.start_ms, a: seg.start_ms, b: seg.end_ms,
                             lines: seg.lines.filter { $0.hide != true }.sorted { $0.t < $1.t })
            }.filter { !$0.lines.isEmpty }
            hidden = hiddenPage?.lines ?? []
            error = nil
        } catch {
            if blocks.isEmpty { self.error = String(localized: "加载失败") }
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
        if demo {
            for line in block.lines {
                removeLine(line.id)
                if !demoHidden.contains(where: { $0.id == line.id }) { demoHidden.append(line) }
            }
            hidden = demoHidden.sorted { $0.t > $1.t }
            return
        }
        for line in block.lines {
            do {
                struct OK: Decodable { let ok: Bool? }
                _ = try await V5API.send("/v1/utt/\(line.id)", json: ["hidden": true], as: OK.self)
                removeLine(line.id)
                if !hidden.contains(where: { $0.id == line.id }) { hidden.insert(line, at: 0) }
            } catch {
                self.error = String(localized: "隐藏失败，已刷新")
                await load()
                return
            }
        }
        hidden.sort { $0.t > $1.t }
        error = nil
    }

    func restore(_ line: Line) async {
        if demo {
            demoHidden.removeAll { $0.id == line.id }
            await load()
            return
        }
        do {
            struct OK: Decodable { let ok: Bool? }
            _ = try await V5API.send("/v1/utt/\(line.id)", json: ["hidden": false], as: OK.self)
            await load()
            error = nil
        } catch {
            self.error = String(localized: "恢复失败")
        }
    }
}

struct CrpDayEditV2View: View {
    let date: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var m: CrpDayEditV2Model
    @State private var editingLine: Line?
    @State private var showHidden = false
    @State private var pendingBlock: CrpEditBlock?

    init(date: String) {
        self.date = date
        _m = StateObject(wrappedValue: CrpDayEditV2Model(date: date))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(CrpDates.dayTitle(date)).font(.system(size: 24, weight: .bold)).foregroundStyle(V5.ink)
                            Text("\(m.visibleCount) 句").font(CrpStyle.caption).foregroundStyle(V5.faint)
                        }
                        Spacer()
                        if !m.hidden.isEmpty {
                            Button {
                                showHidden = true
                            } label: {
                                Label("已隐藏 \(m.hidden.count) 条", systemImage: "eye.slash")
                                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(V5.accent)
                                    .padding(.horizontal, 9).frame(height: 30)
                                    .background(V5.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 8)

                    if let e = m.error {
                        Text(e).font(CrpStyle.caption).foregroundStyle(V5.amber).padding(.horizontal, 2)
                    }
                    if m.loading && m.blocks.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 50)
                    } else if m.blocks.isEmpty && m.error == nil {
                        Text("这一天没有可整理的转写").font(CrpStyle.body).foregroundStyle(V5.sub)
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        ForEach(m.blocks) { block in blockView(block) }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .background(V5Background())
            .navigationTitle("整理这一天")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.disabled(m.working)
                }
            }
            .task { await m.load() }
            .sheet(item: $editingLine) { line in
                CrpLineEditorSheet(line: line) { text, who, whoChanged in
                    await m.edit(line, text: text, who: who, whoChanged: whoChanged)
                }
            }
            .sheet(isPresented: $showHidden) {
                CrpHiddenLinesV2View(model: m)
            }
            .confirmationDialog("隐藏整段？", isPresented: Binding(get: { pendingBlock != nil }, set: { if !$0 { pendingBlock = nil } }), titleVisibility: .visible) {
                Button("隐藏整段", role: .destructive) {
                    if let block = pendingBlock {
                        pendingBlock = nil
                        Task { await m.hideBlock(block) }
                    }
                }
                Button("取消", role: .cancel) { pendingBlock = nil }
            } message: {
                Text("这段的 \(pendingBlock?.lines.count ?? 0) 句不再参与总结，可在已隐藏里恢复。")
            }
            .overlay {
                if m.working {
                    ZStack {
                        Color.black.opacity(0.10).ignoresSafeArea()
                        ProgressView().padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
    }

    private func blockView(_ block: CrpEditBlock) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text("\(clock(block.a))–\(clock(block.b))").font(.system(size: 12.5, weight: .semibold)).monospacedDigit().foregroundStyle(V5.faint)
                Spacer()
                Button {
                    pendingBlock = block
                } label: {
                    Label("隐藏整段", systemImage: "eye.slash")
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(V5.sub)
                        .padding(.horizontal, 7).frame(height: 27)
                        .background(V5.cardSoft, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(m.working)
            }
            VStack(spacing: 0) {
                ForEach(Array(block.lines.enumerated()), id: \.element.id) { i, line in
                    if i > 0 { Divider().overlay(V5.border).padding(.vertical, 11) }
                    editLineRow(line)
                }
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
            .porcelain(20)
        }
    }

    private func who(_ line: Line) -> String? {
        if line.who == "me" { return String(localized: "我") }
        if line.who == "other" { return String(localized: "别人") }
        return nil
    }

    private func editLineRow(_ line: Line) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Text(clock(line.t)).font(CrpStyle.caption).monospacedDigit().foregroundStyle(V5.faint)
                    if let w = who(line) {
                        Text("·").font(CrpStyle.caption).foregroundStyle(V5.faint)
                        Text(w).font(CrpStyle.caption).foregroundStyle(V5.faint)
                    }
                }
                Text(line.text)
                    .font(.system(size: 16))
                    .foregroundStyle(line.low == true ? V5.sub : V5.ink)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            HStack(spacing: 0) {
                Button {
                    editingLine = line
                } label: {
                    Image(systemName: "pencil").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(V5.accent).frame(width: 32, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(Text("编辑识别"))
                Button {
                    Task { await m.hide(line) }
                } label: {
                    Image(systemName: "minus.circle.fill").font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(V5.red).frame(width: 34, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(Text("不显示这条"))
            }
        }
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
                                Text(clock(line.t)).font(CrpStyle.caption).monospacedDigit().foregroundStyle(V5.faint)
                                Text(line.text).font(.system(size: 15.5)).foregroundStyle(V5.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 3)
                            Button("恢复") { Task { await model.restore(line) } }
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(V5.accent)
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
