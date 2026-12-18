import Darwin
import Foundation

enum PickerKind: String {
    case model = "/model"
    case effort = "/reasoning"
}

struct BarCommand {
    enum Mode: Equatable {
        case hold, manual, picker(PickerKind)
    }
    let id: String
    let filter: String
    let mode: Mode

    init(_ id: String, _ filter: String? = nil, _ mode: Mode = .hold) {
        self.id = id
        self.filter = filter ?? id
        self.mode = mode
    }

    func filter(for language: Language) -> String {
        guard language == .en else { return filter }
        switch id {
        case "/page": return "/new page"
        case "/slides": return "/new presentation"
        default: return id
        }
    }

    static let all: [BarCommand] = [
        .init("/plan"), .init("/model", "/модель", .picker(.model)),
        .init("/reasoning", "/рассуждение", .picker(.effort)),
        .init("/fast", "/быстрый"), .init("/status"), .init("/compact"),
        .init("/goal", nil, .manual), .init("/persistent", "/persistent", .manual),
        .init("/side"), .init("/fork"), .init("/mcp"),
        .init("/new", "/новый чат"), .init("/pet", "/питомец"), .init("/memory", "/память"),
        .init("/draw", "/рисовать", .manual), .init("/page", "/новая страница", .manual),
        .init("/slides", "/новая презентация", .manual), .init("/feedback", nil, .manual),
        .init("/usage", "/использование", .manual), .init("/pin", "/закрепить"),
        .init("/rename", "/переименовать", .manual), .init("/init", "/инициализировать", .manual),
        .init("/share", "/поделиться", .manual), .init("/archive", "/архивировать", .manual),
        .init("/delete", "/удалить", .manual),
    ]

    static func named(_ id: String) -> BarCommand? { all.first { $0.id == id } }
}

struct PickerOption: Equatable {
    let kind: PickerKind
    let id: String
    let title: String
    let energy: Int
    let aliases: [String]

    var displayTitle: String {
        guard kind == .effort, Language.interface == .en else { return title }
        if id == "xhigh" { return "Extra High" }
        return id.capitalized
    }

    static let efforts: [PickerOption] = [
        .init(kind: .effort, id: "minimal", title: "Минимум", energy: 0, aliases: ["минимальное", "minimal"]),
        .init(kind: .effort, id: "low", title: "Лёгкое", energy: 0, aliases: ["low", "низкий", "низкое", "легкое", "light"]),
        .init(kind: .effort, id: "medium", title: "Среднее", energy: 1, aliases: ["medium", "средний"]),
        .init(kind: .effort, id: "high", title: "Высокое", energy: 2, aliases: ["high", "высокий"]),
        .init(kind: .effort, id: "xhigh", title: "Очень высокое", energy: 3,
              aliases: ["extra high", "xhigh", "очень высокий", "сверхвысокое", "очень высокое"]),
        .init(kind: .effort, id: "max", title: "Max", energy: 4,
              aliases: ["максимум", "maximum", "макс.", "максимальное", "максимальный"]),
        .init(kind: .effort, id: "ultra", title: "Ultra", energy: 5, aliases: ["ультра"]),
        .init(kind: .effort, id: "persistent", title: "Persistent", energy: 6, aliases: ["режим persistent"]),
    ]

    static func normalize(_ label: String) -> String {
        label.lowercased().split { $0.isWhitespace || $0 == "-" || $0 == "‑" || $0 == "–" }.joined(separator: " ")
    }

    func matches(_ label: String) -> Bool {
        guard label.count < 300 else { return false }
        let first = label.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
        let key = Self.normalize(first)
        return ([title, id] + aliases).contains { Self.normalize($0) == key }
    }
}

struct ModelCatalog {
    private struct Response: Decodable {
        struct Model: Decodable {
            struct Level: Decodable { let effort: String }
            let slug: String
            let display_name: String?
            let visibility: String?
            let supported_reasoning_levels: [Level]?
        }
        let models: [Model]
    }

    private(set) var models = [PickerOption]()
    private var levels = [String: [PickerOption]]()

    init() {}

    init(data: Data) throws {
        let response = try JSONDecoder().decode(Response.self, from: data)
        for entry in response.models.prefix(100) where entry.visibility == "list" {
            let id = entry.slug
            guard id.range(of: "^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$", options: .regularExpression) != nil,
                levels[id] == nil else { continue }
            let name = entry.display_name ?? id
            guard !name.isEmpty, name.count <= 64, name.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
            let title = name.replacingOccurrences(of: "(?<=[0-9])-(?=[A-Za-z])", with: " ", options: .regularExpression)
            models.append(PickerOption(kind: .model, id: id, title: title, energy: 0, aliases: [name]))
            let allowed = Set((entry.supported_reasoning_levels ?? []).map(\.effort))
            levels[id] = PickerOption.efforts.filter { allowed.contains($0.id) }
        }
    }

    static func load(_ file: URL) -> ModelCatalog? {
        let fd = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var meta = stat()
        guard fstat(fd, &meta) == 0, meta.st_mode & S_IFMT == S_IFREG, meta.st_uid == geteuid(),
            meta.st_size > 0, meta.st_size <= 8 * 1024 * 1024,
            let data = try? handle.read(upToCount: Int(meta.st_size)), data.count == meta.st_size
        else { return nil }
        return try? ModelCatalog(data: data)
    }

    func options(_ kind: PickerKind, model: String) -> [PickerOption] {
        if kind == .model { return models }
        guard let current = models.first(where: { $0.matches(model) }) else { return [] }
        return levels[current.id] ?? []
    }
}
