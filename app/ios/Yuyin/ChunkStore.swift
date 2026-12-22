import Foundation

/// 吊坠发来的蓝牙小包 → 拼成 Opus 帧 → 每 10 秒存成一个文件 → 一个一个传给家里，传到了才删。
/// 文件名：<这一包第一帧的时间毫秒>-<帧数>[-f].opk，-f 表示这一条流到此结束。
final class ChunkStore: ObservableObject {
    static let chunkFrames = 1000            // 一帧 10 毫秒，1000 帧 = 10 秒

    @Published private(set) var storageIssue: String?
    @Published var pendingMs = 0             // 手机里还没传回家的声音
    @Published var uploading = false
    @Published var lastUpload: Date?
    @Published var lastError: String?
    @Published var packetsPerSec = 0
    @Published var lost = 0
    @Published var levels: [Double] = Array(repeating: 0, count: 16)   // 最近 16 秒的声音大小（0–1）

    private let q = DispatchQueue(label: "yuyin.chunks")
    private let dir: URL
    private var cur = Data(), frames: [Data] = []
    private var lastID: Int?, streamStart = 0, closedFrames = 0, streamOpen = false
    private var secPackets = 0, secBytes = 0, lostTotal = 0, busy = false
    // Only q touches the outbox. Keep it newest-first so the oldest item leaves in O(1).
    private var outbox: [URL]?
    private var queuedMs = 0
    private var deferred: [(url: URL, bytes: Data, ms: Int)] = []
    private var volatileMs = 0
    private var droppedAudio = false
    private var retryAfter = Date.distantPast
    private var failures = 0
    private var timer: DispatchSourceTimer?, ticks = 0

    init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("chunks")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var local = dir
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? local.setResourceValues(flags)
        if Config.demo { levels = (0..<16).map { 0.25 + 0.5 * abs(sin(Double($0) * 1.3)) }; packetsPerSec = 100; return }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in self?.everySecond() }
        t.resume()
        timer = t
        kick()
    }

    // MARK: 收

    /// 蓝牙通知原样丢进来：前 3 个字节是 包号低位、包号高位、这一帧的第几片。
    func ingest(_ d: Data) { q.async { self._ingest([UInt8](d)) } }

    private func _ingest(_ b: [UInt8]) {
        guard b.count > 3 else { return }
        let pid = Int(b[0]) | (Int(b[1]) << 8), frag = b[2]
        if frag == 0 && pid == lastID { return }  // Duplicate BLE notification.
        if !streamOpen { streamOpen = true; streamStart = nowMs(); closedFrames = 0 }
        if let l = lastID {
            let gap = (pid - l - 1) & 0xFFFF
            if gap > 0 && gap < 50 {                       // 丢了几包：用空帧占位，家里解码时会补上
                flushCur()
                frames.append(contentsOf: Array(repeating: Data(), count: gap))
                lostTotal += gap
            }
        }
        lastID = pid
        if frag == 0 { flushCur() }
        guard cur.count + b.count - 3 <= Int(UInt16.max) else {
            cur.removeAll()
            lostTotal += 1
            return
        }
        cur.append(contentsOf: b[3...])
        if frag == 0 && b.count < 180 { flushCur() }        // 一帧只有几十字节，一包装得下
        secPackets += 1; secBytes += b.count - 3
        if frames.count >= Self.chunkFrames { closeChunk(final: false) }
    }

    private func flushCur() { if !cur.isEmpty { frames.append(cur); cur = Data() } }

    /// 吊坠断开或暂停时调用：把手上不满 10 秒的也存下来，并标成「这条流结束了」。
    func endStream() {
        q.async {
            self.flushCur()
            if !self.frames.isEmpty { self.closeChunk(final: true) }
            self.streamOpen = false; self.lastID = nil
        }
    }

    /// 不等凑满 10 秒，把手上的先存成一包传走（教声音、试一下的时候用）。流不断。
    func flushNow() {
        q.async { if !self.frames.isEmpty { self.closeChunk(final: false) } else { self.uploadNext() } }
    }

    /// 「现在」在这条流的时间线上是几点（毫秒）。家里按这个时间取声音，比手机的钟对得准。没在收声音时是 nil。
    func position() async -> Int? {
        await withCheckedContinuation { c in
            q.async { c.resume(returning: self.streamOpen ? self.streamStart + (self.closedFrames + self.frames.count) * 10 : nil) }
        }
    }

    private func closeChunk(final: Bool) {
        let n = final ? frames.count : min(frames.count, Self.chunkFrames)
        var body = Data(capacity: n * 48)
        for f in frames[0..<n] {
            body.append(UInt8(f.count & 0xFF)); body.append(UInt8(f.count >> 8)); body.append(f)
        }
        let start = streamStart + closedFrames * 10
        let file = dir.appendingPathComponent("\(start)-\(n)\(final ? "-f" : "").opk")
        // Retain the serialized chunk until atomic persistence succeeds, including the final tail.
        if volatileMs < 300_000 {
            deferred.append((file, body, n * 10))
            volatileMs += n * 10
        } else {
            droppedAudio = true
        }
        frames.removeFirst(n)
        closedFrames += n
        uploadNext()
    }

    // MARK: 传

    func kick() { q.async { self.retryAfter = .distantPast; self.uploadNext() } }

    private func duration(_ f: URL) -> Int {
        let parts = f.deletingPathExtension().lastPathComponent.split(separator: "-")
        return (Int(parts.dropFirst().first ?? "0") ?? 0) * 10
    }

    private func scanIfNeeded() throws {
        guard outbox == nil else { return }
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "opk" && duration($0) > 0 && Int($0.lastPathComponent.split(separator: "-").first ?? "") != nil }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        queuedMs = files.reduce(0) { $0 + duration($1) }
        outbox = files
    }

    private func persist() {
        do {
            try scanIfNeeded()
            while let chunk = deferred.first {
                guard !FileManager.default.fileExists(atPath: chunk.url.path) else {
                    throw CocoaError(.fileWriteFileExists)
                }
                try chunk.bytes.write(to: chunk.url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                if let newest = outbox?.first, newest.lastPathComponent > chunk.url.lastPathComponent {
                    outbox?.append(chunk.url)
                    outbox?.sort { $0.lastPathComponent > $1.lastPathComponent }
                } else {
                    outbox?.insert(chunk.url, at: 0)
                }
                queuedMs += chunk.ms
                volatileMs -= chunk.ms
                deferred.removeFirst()
            }
        } catch {
            // Existing files can still be uploaded to release space. Retry on the next tick.
            log("录音缓存暂时无法写入")
        }
        let issue: String? = droppedAudio ? String(localized: "部分录音未保存，请检查手机空间")
            : volatileMs > 0 ? String(localized: "录音暂存在内存，请腾出空间并保持应用打开") : nil
        DispatchQueue.main.async { if self.storageIssue != issue { self.storageIssue = issue } }
    }

    private func publish(uploading u: Bool? = nil, error: String?? = nil, done: Bool = false) {
        let ms = queuedMs + volatileMs
        DispatchQueue.main.async {
            if self.pendingMs != ms { self.pendingMs = ms }
            if let u, self.uploading != u { self.uploading = u }
            if let error, self.lastError != error { self.lastError = error }
            if done { self.lastUpload = Date() }
        }
    }

    private func uploadNext() {
        persist()
        guard !busy, Date() >= retryAfter else { publish(); return }
        guard let f = outbox?.last, let base = uploadBase.value, !Config.token.isEmpty else {
            if outbox?.isEmpty == false { Task { @MainActor in ServerLink.shared.nudge() } }
            publish(uploading: false, error: .some(outbox?.isEmpty == false ? holdReason.value : nil))
            return
        }
        let parts = f.deletingPathExtension().lastPathComponent.split(separator: "-")
        var c = URLComponents(url: base.appendingPathComponent("v1/chunks"), resolvingAgainstBaseURL: false)!
        c.queryItems = [.init(name: "device", value: Config.deviceID), .init(name: "start_ms", value: String(parts[0])),
                        .init(name: "final", value: parts.last == "f" ? "1" : "0")]
        var r = URLRequest(url: c.url!)
        r.httpMethod = "POST"; r.timeoutInterval = 20
        r.setValue("Bearer \(Config.token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        busy = true
        publish(uploading: true)
        URLSession.shared.uploadTask(with: r, fromFile: f) { data, resp, err in
            self.q.async {
                self.busy = false
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                log("上传 \(f.lastPathComponent) → \(code) \(err?.localizedDescription ?? "")")
                struct Receipt: Decodable { let ok: Bool; let frames: Int?; let duplicate: Bool? }
                if code == 200, err == nil, let data,
                   let ack = try? JSONDecoder().decode(Receipt.self, from: data), ack.ok,
                   ack.duplicate == true || ack.frames == self.duration(f) / 10 {
                    do {
                        if FileManager.default.fileExists(atPath: f.path) { try FileManager.default.removeItem(at: f) }
                        if let i = self.outbox?.lastIndex(of: f) {
                            self.outbox?.remove(at: i)
                            self.queuedMs -= self.duration(f)
                        }
                    } catch {
                        self.retryAfter = Date().addingTimeInterval(30)
                        self.publish(uploading: false, error: .some(String(localized: "已上传，稍后重试清理手机缓存")))
                        return
                    }
                    self.failures = 0
                    self.publish(error: .some(nil), done: true)
                    self.uploadNext()
                } else {
                    self.failures = min(self.failures + 1, 5)
                    let delay = code == 429 ? 600 : code == 401 ? 120 : min(120, 5 << (self.failures - 1))
                    self.retryAfter = Date().addingTimeInterval(TimeInterval(delay))
                    let why = code == 401 ? String(localized: "钥匙不对") : code == 429 ? String(localized: "试错太多次，10 分钟后再试") : err != nil ? String(localized: "家里连不上，先存在手机里") : String(localized: "家里的服务出错了（\(code)）")
                    self.publish(uploading: false, error: .some(why))
                    if err != nil { Task { @MainActor in ServerLink.shared.reprobeSoon() } }      // 多半是换了网络：把地址重新试一遍
                }
            }
        }.resume()
    }

    private func everySecond() {
        // 固件用的是可变码率：一帧越大，声音越响、越复杂。拿它当音量条，不用在手机上解码。
        let avg = secPackets > 0 ? Double(secBytes) / Double(secPackets) : 0
        let level = secPackets > 0 ? max(0.04, min(1, (avg - 12) / 60)) : 0
        let pps = secPackets, lostNow = lostTotal
        secPackets = 0; secBytes = 0
        ticks += 1
        if ticks % 10 == 0, pps > 0 || lostNow > 0 { log("每秒 \(pps) 包，累计丢 \(lostNow) 包，待传 \(outbox?.count ?? 0) 个文件") }
        if ticks % 15 == 0 || (!deferred.isEmpty && ticks % 5 == 0) { uploadNext() }                 // 上次没传成的，每 15 秒再试一次
        DispatchQueue.main.async {
            if self.packetsPerSec != pps { self.packetsPerSec = pps }          // 没变就不赋值：每赋一次值，看着它的界面都要重画
            if self.lost != lostNow { self.lost = lostNow }
            if level > 0 || self.levels.contains(where: { $0 > 0 }) { self.levels.removeFirst(); self.levels.append(level) }      // 没声音、条也都是空的：不动它
        }
    }

    /// 删掉手机里最近 10 分钟还没传回家的声音。
    func deleteRecent(minutes: Int = 10) {
        q.async {
            let cut = nowMs() - minutes * 60_000
            try? self.scanIfNeeded()
            for f in self.outbox ?? [] where (Int(f.lastPathComponent.split(separator: "-").first ?? "0") ?? 0) >= cut {
                try? FileManager.default.removeItem(at: f)
            }
            self.deferred.removeAll { (Int($0.url.lastPathComponent.split(separator: "-").first ?? "0") ?? 0) >= cut }
            self.volatileMs = self.deferred.reduce(0) { $0 + $1.ms }
            self.frames.removeAll(); self.cur = Data()
            self.streamOpen = false
            self.lastID = nil
            self.outbox = nil
            try? self.scanIfNeeded()
            self.publish()
        }
    }
}
