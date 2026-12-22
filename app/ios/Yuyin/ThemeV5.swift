import SwiftUI

/// 全局色板。纸色底，深松绿用于选择和交互，告警单独用色。
enum V5 {
    static func dyn(_ light: UInt32, _ dark: UInt32, _ la: CGFloat = 1, _ da: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { t in t.userInterfaceStyle == .dark ? UIColor(hex: dark, alpha: da) : UIColor(hex: light, alpha: la) })
    }
    static let bg = dyn(0xF8F8F5, 0x111513)
    static let washTop = dyn(0xEDF3ED, 0x17231E)
    static let card = dyn(0xFFFFFF, 0x1D2421, 0.94, 0.92)
    static let cardSolid = dyn(0xFFFFFF, 0x1D2421)
    static let cardSoft = dyn(0xE6EDE8, 0x28322E)
    static let border = dyn(0x0F172A, 0xFFFFFF, 0.08, 0.09)
    static let borderHi = dyn(0xFFFFFF, 0xFFFFFF, 0.92, 0.08)
    static let ink = dyn(0x17251F, 0xF2F5EF)
    static let sub = dyn(0x4B5A54, 0xBFCBC5)
    static let faint = dyn(0x56655E, 0xACBDB4)
    static let accent = dyn(0x08604D, 0x80DBC0)
    static let onAccent = dyn(0xFFFFFF, 0x17251F)      // 选中态前景：浅色白，深色深墨
    static let accentSoft = dyn(0x08604D, 0x80DBC0, 0.10, 0.16)
    static let green = dyn(0x12674B, 0x34D399)
    static let greenSoft = dyn(0x12674B, 0x34D399, 0.12, 0.15)
    static let blue = dyn(0x1D4ED8, 0x60A5FA)
    static let blueSoft = dyn(0x1D4ED8, 0x60A5FA, 0.10, 0.15)
    static let amber = dyn(0x92440A, 0xFBBF24)
    static let amberSoft = dyn(0xD97706, 0xFBBF24, 0.13, 0.15)
    static let red = dyn(0xB3362B, 0xFF9187)
    static let redSoft = dyn(0xB3362B, 0xFF9187, 0.12, 0.16)
    static let xray = dyn(0x0E7490, 0x22D3EE)
    static let xraySoft = dyn(0x0E7490, 0x22D3EE, 0.10, 0.14)
    static let purple = dyn(0x6D28D9, 0xA78BFA)
    static let purpleSoft = dyn(0x6D28D9, 0xA78BFA, 0.10, 0.16)
    static let curveEnd = dyn(0x8B5CF6, 0xA78BFA)
    static let shadow = Color(red: 0.094, green: 0.118, blue: 0.22)

    /// 一段的颜色：压力高 = 橙，和人聊 = 蓝，其余 = 绿（专注 / 独处）
    static func tone(stress: Int?, social: Bool) -> Color {
        if let s = stress, s >= 50 { return amber }
        return social ? blue : green
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// 单层分组底，不为每行重复绘制阴影。
struct Porcelain: ViewModifier {
    var radius: CGFloat = 22
    var fill: Color = V5.card
    var stroke: Color = V5.border
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(radius, 18), style: .continuous)
        content.background(fill, in: shape).overlay(shape.strokeBorder(stroke, lineWidth: 0.5))
    }
}

extension View {
    func porcelain(_ radius: CGFloat = 22, fill: Color = V5.card, stroke: Color = V5.border) -> some View { modifier(Porcelain(radius: radius, fill: fill, stroke: stroke)) }
}

struct V5Background: View {
    var body: some View { V5.bg.ignoresSafeArea() }
}

/// 小胶囊标签
struct V5Chip: View {
    var text: String, color: Color = V5.sub, bg: Color = V5.cardSoft
    var body: some View {
        Text(text).font(.system(.callout, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2.5).background(bg, in: Capsule())
    }
}

/// 分节标题：左边粗字，右边一行小字
struct V5Section: View {
    var title: String, right: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(.body, weight: .bold)).foregroundStyle(V5.ink)
            Spacer()
            if let right { Text(right).font(.system(.callout)).foregroundStyle(V5.faint) }
        }
    }
}

// MARK: v5 的数据（服务端 0.18）

struct SceneV5: Decodable, Equatable {
    struct Quote: Decodable, Equatable { var t: Int?; var who: String?; var text: String; var id: Int? }
    var good: String? = nil
    var improve: String? = nil
    var quote: Quote? = nil
    var stress: Int? = nil
    var sparks: Int? = nil
}
struct DayGap: Decodable, Equatable, Identifiable { let a: Int; let b: Int; let min: Int; let why: String; var open: Bool? = nil; var id: Int { a } }

struct Rhythm: Decodable {
    struct Pt: Decodable { let t: Int; let v: Double? }
    struct Node: Decodable, Identifiable { let kind: String; let a: Int; let b: Int; let t: Int; let label: String; var stress: Int?; var metric: String?; var id: Int { a } }
    struct Today: Decodable { let from: Int; let to: Int; let now: Int; let mode: String; let base_hr: Int?; let pts: [Pt]; let nodes: [Node]; let marks: [Int] }
    struct Window: Decodable, Identifiable { let id: String; let label: String; let from: String; let to: String; let days: Int; let pct: Int?; let hr_delta: Int? }
    let date: String
    let today: Today
    let windows: [Window]
    let days: Int
}

struct Insight: Decodable, Identifiable, Equatable {
    let id: Int
    let tag: String
    var span: String? = nil
    var short: String? = nil
    let title: String
    var sub: String? = nil
    var evidence: [String] = []
    var tip: String? = nil
    var can_done: Bool? = nil
}
struct InsightList: Decodable { let insights: [Insight]; let at: Int?; let busy: Bool? }

struct SparkItem: Decodable, Identifiable, Equatable {
    let id: Int
    let created_ms: Int
    var day: String? = nil
    var t_ms: Int? = nil
    var dur_ms: Int? = nil
    var who: String? = nil
    var source: String? = nil       // solo 独白 / chat 聊出来的 / ask 问 AI 存的
    var place: String? = nil
    var topic: String? = nil
    let title: String
    let quote: String
    var conf: Double? = nil
    var status: String? = nil
    var saved: Bool
    var origin: String? = nil
    var left_h: Double? = nil
    var when: String? = nil
}
struct SparkList: Decodable { let view: String; let ttl_h: Int; let sparks: [SparkItem]; let counts: [String: Int] }

struct Observability: Decodable {
    struct Coverage: Decodable { let pend: Int; let watch: Int; let phone: Int; let cal: Int }
    struct Funnel: Decodable { let recorded_ms: Int; let speech_ms: Int; let scenes: Int; let sparks: Int; let insights: Int; let noise_pct: Int? }
    struct CalEv: Decodable { let a: Int; let b: Int; let title: String? }
    struct ServerInfo: Decodable { let version: String; let engine: String; let model: String; let retain_days: Int?; let asr: String? }
    let date: String
    let from: Int
    let to: Int
    let coverage: Coverage
    let lanes: Lanes
    let cal: [CalEv]
    let gaps: [DayGap]
    let funnel: Funnel
    let rescue: [SparkItem]
    let server: ServerInfo
}

struct FocusPrefs: Codable, Equatable {
    struct Topic: Codable, Equatable, Identifiable { var label: String; var on: Bool; var id: String { label } }
    var topics: [Topic]
    var insight_cap: Int
    var spark_ttl_h: Int
    var filter_media: Bool
    var today_focus_only: Bool
    var default_xray: Bool
}

struct AskResult: Decodable {
    struct Q: Decodable, Identifiable { let n: Int; let id: Int; let t: Int; let when: String; let who: String; let text: String }
    let q: String
    let answer: String
    let quotes: [Q]
    var spark: String? = nil
}

struct MarkItem: Decodable, Identifiable { let t: Int; var note: String?; var scene: String?; var a: Int?; var doing: String?; var id: Int { t } }

enum V5API {
    static func get<T: Decodable>(_ path: String, as: T.Type, timeout: TimeInterval = 12, cache: Bool = true) async throws -> T {
        if DemoV5.on, let d = DemoV5.response(path) { return try JSONDecoder().decode(T.self, from: d) }
        await Server.ready()
        var r = try Server.request(path)
        r.timeoutInterval = timeout
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Server.Failure(errorDescription: code == 401 ? String(localized: "钥匙不对") : String(localized: "家里的服务出错了（\(code)）")) }
        try Task.checkCancellation()
        let result = try JSONDecoder().decode(T.self, from: data)
        if cache {
            Cache.save("v5" + path.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "?", with: "_"), data)
        }
        return result
    }
    /// 连不上时用手机里上次存的那份
    static func cached<T: Decodable>(_ path: String, as: T.Type) -> T? {
        if DemoV5.on { return DemoV5.response(path).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        return Cache.load("v5" + path.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "?", with: "_"), as: T.self)?.0
    }
    static func send<T: Decodable>(_ path: String, method: String = "POST", json: [String: Any] = [:], as: T.Type, timeout: TimeInterval = 20) async throws -> T {
        if DemoV5.on, let d = DemoV5.response(path, method: method, json: json) { try await Task.sleep(nanoseconds: 600_000_000); return try JSONDecoder().decode(T.self, from: d) }
        await Server.ready()
        var r = try Server.request(path)
        r.httpMethod = method; r.timeoutInterval = timeout
        r.httpBody = try JSONSerialization.data(withJSONObject: json)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw Server.Failure(errorDescription: o?["error"] as? String ?? String(localized: "家里的服务出错了（\(code)）"))
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
