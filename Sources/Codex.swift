import Darwin
import Foundation

enum Activity {
    case idle, thinking, running, writing, waiting, done, stopped, tool, reading

    var title: String {
        switch self {
        case .idle: return tr("На связи", "Ready")
        case .thinking: return tr("Думаю", "Thinking")
        case .running: return tr("Выполняю команду", "Running command")
        case .writing: return tr("Пишу код", "Writing code")
        case .waiting: return tr("Жду ответа", "Waiting for input")
        case .done: return tr("Готово", "Done")
        case .stopped: return tr("Остановлено", "Stopped")
        case .tool: return tr("Работаю", "Working")
        case .reading: return tr("Изучаю файлы", "Reading files")
        }
    }
}

struct Limit {
    var used: Double
    var reset: Date?

    var remaining: Double { min(100, max(0, 100 - used)) }

    func label(at date: Date) -> String {
        guard let reset else { return "" }
        let minutes = ceil(reset.timeIntervalSince(date) / 60)
        guard minutes.isFinite, abs(minutes) < 1_000_000 else { return "" }
        let m = Int(minutes)
        if m <= 0 { return "…" }
        if m >= 1440 { return tr("\(m/1440)д \(m%1440/60)ч", "\(m/1440)d \(m%1440/60)h") }
        if m >= 60 { return tr("\(m/60)ч \(m%60)м", "\(m/60)h \(m%60)m") }
        return tr("\(m)м", "\(m)m")
    }
}

struct Snapshot {
    var activity = Activity.idle
    var started: Date?
    var ended: Date?
    var updated: Date?
    var project = "—", model = "—", effort = ""
    var context: Int?, window: Int?
    var short: Limit?, week: Limit?
    var tokens = 0, prompts = 0, sessions = 0
    var commands = [String]()
    var catalog = ModelCatalog()
    func elapsed(_ now: Date) -> String {
        guard let started else { return "—" }
        let s = max(0, Int((ended ?? now).timeIntervalSince(started)))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

protocol AgentSource {
    var commands: [String] { get }
    func read(now: Date) -> Snapshot
}

private typealias Object = [String: Any]
private let timestamp: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()
private let simpleTime = ISO8601DateFormatter()

private func tokenCount(_ value: Any?) -> Int? {
    guard let count = value as? Int, (0...1_000_000_000_000).contains(count) else { return nil }
    return count
}

private final class Rollout {
    static let maxRecordBytes = 4 * 1024 * 1024
    private var skippingRecord = false
    var inode: ino_t?
    var offset: UInt64 = 0
    var tail = Data()
    var accepted: Bool?
    var state = Snapshot()
    var lastLimit: Date?
    var dailyTokens = 0, dailyPrompts = 0
    var day: Date?
    var previousTotal: Int?
    var hasUsageRecords = false
    var pending = [String: Activity]()

    func receive(_ data: Data, today: Date) {
        if day != today {
            day = today
            dailyPrompts = 0
            dailyTokens = 0
        }
        var rest = data[...]
        while !rest.isEmpty {
            let end = rest.firstIndex(of: 10) ?? rest.endIndex
            if tail.count + rest.distance(from: rest.startIndex, to: end) > Self.maxRecordBytes {
                tail = Data()
                skippingRecord = true
            }
            if !skippingRecord { tail.append(rest[..<end]) }
            guard end != rest.endIndex else { return }
            rest = rest[(end + 1)...]
            if skippingRecord {
                skippingRecord = false
                continue
            }
            let line = tail
            tail = Data()
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? Object,
                let category = obj["type"] as? String, let p = obj["payload"] as? Object
            else { continue }
            if category == "session_meta" {
                accepted =
                    p["originator"] as? String == "Codex Desktop" && p["parent_thread_id"] as? String == nil
                    && !(p["source"] is Object)
                if accepted != true {
                    tail = Data()
                    return
                }
                setProject(p)
                continue
            }
            guard accepted == true, let iso = obj["timestamp"] as? String,
                let date = timestamp.date(from: iso) ?? simpleTime.date(from: iso)
            else { continue }
            let isToday = date >= today
            let type = p["type"] as? String ?? ""
            switch category {
            case "turn_context":
                setProject(p)
                state.model = p["model"] as? String ?? "—"
                state.effort = p["effort"] as? String ?? ""
            case "token_usage_record":
                hasUsageRecords = true
                if isToday, let usage = p["usage"] as? Object {
                    dailyTokens += tokenCount(usage["total_tokens"]) ?? 0
                }
            case "response_item":
                guard state.started != nil, state.ended == nil else { continue }
                let id = p["call_id"] as? String ?? ""
                if type == "custom_tool_call" || type == "function_call" {
                    let action = classify(p)
                    pending[id] = action
                    state.activity = action
                } else if type.hasSuffix("_call_output") {
                    pending[id] = nil
                    state.activity = pending.values.first ?? .thinking
                } else if type == "reasoning", pending.isEmpty {
                    state.activity = .thinking
                }
            case "event_msg":
                switch type {
                case "task_started", "turn_started":
                    state.started = date
                    state.ended = nil
                    state.activity = .thinking
                    state.window = tokenCount(p["model_context_window"]) ?? state.window
                    pending.removeAll()
                    if isToday { dailyPrompts += 1 }
                case "task_complete", "turn_complete", "turn_aborted", "task_aborted", "error":
                    state.ended = date
                    state.activity = type.contains("complete") ? .done : .stopped
                case "token_count":
                    if let info = p["info"] as? Object {
                        state.window = tokenCount(info["model_context_window"]) ?? state.window
                        if let usage = info["last_token_usage"] as? Object {
                            state.context = tokenCount(usage["total_tokens"])
                        }
                        if let total = tokenCount((info["total_token_usage"] as? Object)?["total_tokens"]) {
                            if !hasUsageRecords && isToday {
                                dailyTokens += max(0, previousTotal.map { total - $0 } ?? state.context ?? 0)
                            }
                            previousTotal = total
                        }
                    }
                    if let limits = p["rate_limits"] as? Object,
                        (limits["limit_id"] as? String ?? "codex") == "codex"
                    {
                        for key in ["primary", "secondary"] {
                            guard let item = limits[key] as? Object, let pct = item["used_percent"] as? Double,
                                let window = item["window_minutes"] as? Int, [300, 10080].contains(window)
                            else { continue }
                            let reset = (item["resets_at"] as? Double).map(Date.init(timeIntervalSince1970:))
                            let value = Limit(used: pct, reset: reset)
                            if window == 300 { state.short = value } else { state.week = value }
                            lastLimit = date
                        }
                    }
                default: continue
                }
            default: continue
            }
            state.updated = date
        }
    }

    private func setProject(_ p: Object) {
        if let cwd = p["cwd"] as? String { state.project = URL(fileURLWithPath: cwd).lastPathComponent }
    }

    private func classify(_ p: Object) -> Activity {
        let name = p["name"] as? String ?? ""
        if name.contains("request_user_input") { return .waiting }
        if name.contains("apply_patch") { return .writing }
        let input = String((p["input"] as? String ?? p["arguments"] as? String ?? "").prefix(2048))
        if input.contains("apply_patch") || input.contains("cat >") { return .writing }
        if name == "exec_command" || input.contains("exec_command") { return .running }
        if name.contains("read_file") { return .reading }
        return .tool
    }
}

final class CodexSource: AgentSource {
    let commands = BarCommand.all.map(\.id)
    private var catalog = ModelCatalog()
    private var checkedCatalog = Date.distantPast
    let root: URL
    private var files = [URL: Rollout]()
    private var scanned = Date.distantPast
    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions"))
    {
        self.root = root
    }

    func read(now: Date = Date()) -> Snapshot {
        let today = Calendar.current.startOfDay(for: now)
        if now.timeIntervalSince(scanned) >= 5 || scanned < today {
            let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
            var paths = [(URL, Date)]()
            if let items = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
            {
                for case let url as URL in items where url.pathExtension == "jsonl" {
                    if let attrs = try? url.resourceValues(forKeys: Set(keys)), attrs.isRegularFile == true,
                        attrs.isSymbolicLink != true, let date = attrs.contentModificationDate
                    {
                        paths.append((url, date))
                    }
                }
            }
            var next = [URL: Rollout]()
            for (index, pair) in paths.sorted(by: { $0.1 > $1.1 }).enumerated()
            where index < 8 || pair.1 >= today {
                next[pair.0] = files[pair.0] ?? Rollout()
            }
            files = next
            scanned = now
        }
        for (url, existing) in files where existing.accepted != false {
            let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
            guard descriptor >= 0 else { continue }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var metadata = stat()
            guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
                metadata.st_uid == geteuid(), metadata.st_size >= 0
            else { continue }
            let size = UInt64(metadata.st_size)
            let file = size < existing.offset || existing.inode != metadata.st_ino ? Rollout() : existing
            file.inode = metadata.st_ino
            files[url] = file
            if file.day != today { file.receive(Data(), today: today) }
            guard size > file.offset, (try? handle.seek(toOffset: file.offset)) != nil else { continue }
            while file.offset < size, let bytes = try? handle.read(upToCount: 262144), !bytes.isEmpty {
                file.offset += UInt64(bytes.count)
                file.receive(bytes, today: today)
                if file.accepted == false { break }
            }
        }
        let live = files.values.filter { $0.accepted == true }
        var state =
            live.max { ($0.state.updated ?? .distantPast) < ($1.state.updated ?? .distantPast) }?.state
            ?? Snapshot()
        let limits = live.max { ($0.lastLimit ?? .distantPast) < ($1.lastLimit ?? .distantPast) }?.state
        state.short = limits?.short
        state.week = limits?.week
        state.commands = commands
        if now.timeIntervalSince(checkedCatalog) > 30 {
            checkedCatalog = now
            let file = root.deletingLastPathComponent().appendingPathComponent("models_cache.json")
            catalog = ModelCatalog.load(file) ?? ModelCatalog()
        }
        state.catalog = catalog
        for file in live {
            state.tokens += file.dailyTokens
            state.prompts += file.dailyPrompts
            if file.dailyPrompts > 0 || file.dailyTokens > 0 { state.sessions += 1 }
        }
        if let date = state.updated, now.timeIntervalSince(date) > (state.ended == nil ? 600 : 45) {
            state.activity = .idle
            state.started = nil
        }
        return state
    }
}
