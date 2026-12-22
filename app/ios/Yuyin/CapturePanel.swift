import SwiftUI

/// Isolate the once-per-second level updates from the transcript list.
struct CapturePanel: View {
    let active: Bool
    let openDevices: () -> Void
    @EnvironmentObject private var pendant: Pendant
    @EnvironmentObject private var store: ChunkStore
    @EnvironmentObject private var link: ServerLink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("finish") private var finish = "white"
    @State private var modelReady = false
    @State private var visible = false
    @State private var marking = false
    @State private var markResult: Bool?
    @State private var feedback = 0

    private var connected: Bool { pendant.link == .connected }
    private var live: Bool { connected && !pendant.paused && store.packetsPerSec > 0 }
    private var state: String {
        if pendant.paused { return String(localized: "已暂停") }
        switch pendant.link {
        case .connected: return live ? String(localized: "正在录音") : String(localized: "等待音频")
        case .scanning, .connecting: return String(localized: "连接中")
        case .bluetoothOff: return String(localized: "蓝牙关着")
        case .denied: return String(localized: "没有蓝牙权限")
        case .unsupported: return String(localized: "这台设备没有蓝牙")
        case .off: return String(localized: "未连接")
        }
    }
    private var power: String {
        guard connected else { return String(localized: "吊坠未连接") }
        if pendant.batteryBouncing { return String(localized: "电量读数异常") }
        let name = pendant.charging ? String(localized: "充电中") : String(localized: "吊坠")
        guard let b = pendant.battery else { return name + " · " + String(localized: "已连接") }
        return name + "  \(b)%"
    }
    private var syncState: String {
        if Config.demo { return String(localized: "电脑已连接") }
        if store.pendingMs > 0 {
            let status = store.uploading ? String(localized: "正在同步") : String(localized: "待同步")
            return status + "  " + dur(store.pendingMs)
        }
        return link.summary.1 == 0 ? String(localized: "电脑已连接") : link.summary.0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    VStack(alignment: .leading, spacing: 9) {
                        meter
                        Text(state).font(.title.bold()).foregroundStyle(V5.ink)
                            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("capture-state")
                        HStack(spacing: 7) {
                            if connected {
                                Image(systemName: pendant.charging ? "battery.100percent.bolt" : batterySymbol)
                                    .foregroundStyle((pendant.battery ?? 100) < 20 ? V5.red : V5.accent)
                            }
                            Text(power).font(.body).monospacedDigit().foregroundStyle(V5.sub)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    model
                }
                let controls = type >= .xxxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
                controls {
                    Button {
                        if connected { pendant.setPaused(!pendant.paused) }
                        else { pendant.connect(); openDevices() }
                    } label: {
                        Label(!connected ? String(localized: "连接吊坠") : pendant.paused ? String(localized: "继续录音") : String(localized: "暂停录音"),
                              systemImage: !connected ? "antenna.radiowaves.left.and.right" : pendant.paused ? "record.circle" : "pause.fill")
                            .frame(maxWidth: .infinity, minHeight: 48).padding(.vertical, 1)
                            .foregroundStyle(V5.onAccent).background(V5.accent, in: RoundedRectangle(cornerRadius: 14))
                    }.accessibilityIdentifier("capture-toggle")
                    Button { mark() } label: {
                        Label(markResult == true ? String(localized: "已标记") : String(localized: "标记此刻"),
                              systemImage: markResult == true ? "checkmark" : "bookmark")
                            .frame(maxWidth: .infinity, minHeight: 48).padding(.vertical, 1)
                            .foregroundStyle(V5.ink).background(V5.cardSolid, in: RoundedRectangle(cornerRadius: 14))
                    }.disabled(marking).accessibilityIdentifier("capture-mark")
                }
                .font(.headline).buttonStyle(.plain)
                if let message = store.storageIssue ?? store.lastError {
                    Text(message).font(.callout).foregroundStyle(V5.red).fixedSize(horizontal: false, vertical: true)
                }
                if markResult == false { Text("标记失败，请检查连接").font(.callout).foregroundStyle(V5.red) }
                Button(action: openDevices) {
                    HStack(spacing: 8) {
                        Image(systemName: store.pendingMs > 0 ? "arrow.triangle.2.circlepath" : "desktopcomputer")
                        Text(syncState)
                        Spacer(minLength: 2)
                        Text("设备中心").fontWeight(.medium)
                        Image(systemName: "chevron.right")
                    }
                    .font(.callout).foregroundStyle(V5.sub).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("capture-devices")
            }
            .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 4)
        }
        .background(V5.dyn(0xE4EEE6, 0x20342D), in: RoundedRectangle(cornerRadius: 25, style: .continuous))
        .task(id: feedback) {
            guard feedback > 0 else { return }
            do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
            markResult = nil
        }
    }

    private var batterySymbol: String {
        guard let b = pendant.battery else { return "bolt.slash" }
        return b < 13 ? "battery.0percent" : b < 38 ? "battery.25percent" : b < 63 ? "battery.50percent" : b < 88 ? "battery.75percent" : "battery.100percent"
    }

    private var meter: some View {
        HStack(spacing: 4) {
            ForEach(store.levels.indices, id: \.self) { i in
                Capsule().fill(live ? V5.accent : V5.sub)
                    .frame(width: 3, height: live ? 4 + CGFloat(store.levels[i]) * 26 : 4)
            }
        }.frame(height: 28).accessibilityHidden(true)
    }

    private var model: some View {
        ZStack {
            if !modelReady {
                Image("PendantHero").resizable().scaledToFit().padding(14).accessibilityHidden(true)
            }
            PendantWeb(state: live && !reduceMotion ? "on" : "paused", finish: finish,
                       active: active && visible, ready: { modelReady = $0 })
                .opacity(modelReady ? 1 : 0.01)
                .scaleEffect(1.22)
                .accessibilityIdentifier("crp-hero-pendant")
        }
        .frame(width: type >= .xxLarge ? 116 : 134, height: 136)
        .clipped().contentShape(Rectangle())
        .frame(maxWidth: type.isAccessibilitySize ? .infinity : nil)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func mark() {
        guard !marking else { return }
        marking = true
        let t = nowMs()
        Task {
            defer { marking = false; feedback += 1 }
            do {
                if !Config.demo {
                    let ack = try await Server.call("/v1/marks", method: "POST", json: ["device": Config.deviceID, "t": t])
                    guard ack["ok"] as? Bool == true else { markResult = false; return }
                }
                markResult = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } catch { markResult = false }
        }
    }
}
