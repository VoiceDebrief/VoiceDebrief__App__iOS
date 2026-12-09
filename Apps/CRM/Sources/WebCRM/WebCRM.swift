import Foundation

/// The CRM as the web CRM keeps it (AgentiCCells__Cell__Email, branch work/crm.dev.a, `crm/model/crm.mjs`):
/// the one model both apps read and write (agreed with cl-1.conductor.crm, 1 December 2026). This is the part
/// the decision screen needs, ported line for line: reading the vault, `checkDecision`, `answerFiles`,
/// `leadEditFile` and `decisionGraph`. Files are written exactly as the web CRM writes them.
struct WebCRM: Sendable {
    struct Stage: Equatable, Sendable {
        let id: String
        let name: String
        /// The one stage an answered decision moves its lead to (crm.stages/1 `done: true`, patch B2).
        var done = false
    }

    /// One file to write: its path, the record, and the exact text.
    struct FileOut: Equatable, Sendable {
        let path: String
        let record: OrderedJSON
        var text: String { record.fileText }
        var data: Data { Data(text.utf8) }
    }

    enum Problem: LocalizedError, Equatable {
        case refused(String)
        var errorDescription: String? { if case .refused(let why) = self { return why }; return nil }
    }

    static let defaultStages: [Stage] = [
        Stage(id: "new", name: "New"), Stage(id: "contacted", name: "Contacted"), Stage(id: "talking", name: "Talking"),
        Stage(id: "proposal", name: "Proposal"), Stage(id: "won", name: "Won"), Stage(id: "parked", name: "Parked"),
    ]

    var manifest: OrderedJSON?
    var orgs: [OrderedJSON] = []
    var people: [OrderedJSON] = []
    var stages: [Stage] = WebCRM.defaultStages
    var leads: [OrderedJSON] = []
    var decisions: [OrderedJSON] = []
    var tasks: [OrderedJSON] = []
    /// ux/<person-id>.json, crm.ux/1: what each person sees.
    var uxFiles: [OrderedJSON] = []
    /// Files that are not valid JSON, by path: shown, never written over.
    var unreadable: [String] = []

    /// The prefixes the decision screen reads; the rest of a vault (mail, drafts, files) is left on the server.
    static func wanted(_ path: String) -> Bool {
        path == "manifest.json" || (path.hasSuffix(".json") && (path.hasPrefix("crm/") || path.hasPrefix("orgs/") || path.hasPrefix("people/") || path.hasPrefix("ux/")))
    }

    // MARK: readVault

    init(files: [String: Data]) {
        var parsed: [String: OrderedJSON] = [:]
        for (path, data) in files where Self.wanted(path) {
            if let v = try? OrderedJSON.parse(data) { parsed[path] = v } else { unreadable.append(path) }
        }
        unreadable.sort()
        manifest = parsed["manifest.json"]
        orgs = Self.readFolders(parsed, dir: "orgs", leaf: "org")
        people = Self.readFolders(parsed, dir: "people", leaf: "person")
        if let list = parsed["crm/stages.json"]?["stages"]?.array {
            stages = list.compactMap { s in s["id"]?.string.map { Stage(id: $0, name: s["name"]?.string ?? $0, done: s["done"] == .bool(true)) } }
        }
        leads = Self.under(parsed, "crm/leads/")
        decisions = Self.under(parsed, "crm/decisions/")
        tasks = Self.under(parsed, "crm/tasks/")
        uxFiles = Self.under(parsed, "ux/")
    }

    /// checkCrm's stage rule: at most one stage may be marked done.
    var stageProblems: [String] { stages.filter(\.done).count > 1 ? ["stages: more than one stage marked done"] : [] }

    /// `decisionKey`: a decision is about a task or a company; its file is crm/decisions/<that id>.json.
    static func key(of d: OrderedJSON) -> String? {
        if let t = d["task"], t != .null { return t.string }
        return d["org"]?.string
    }

    /// Whether a decision is about a task (crm.task/1), which iOS shows but does not answer yet.
    static func isTaskDecision(_ d: OrderedJSON) -> Bool { if let t = d["task"], t != .null { return true }; return false }

    /// `under(files, prefix)`: every JSON file under the prefix, by path order.
    static func under(_ files: [String: OrderedJSON], _ prefix: String) -> [OrderedJSON] {
        files.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }.sorted().compactMap { files[$0] }
    }

    /// `readFolders`: people/<id>.json or people/<id>/person.json (likewise orgs); the folder wins when both exist.
    static func readFolders(_ files: [String: OrderedJSON], dir: String, leaf: String) -> [OrderedJSON] {
        var order: [String] = []
        var byId: [String: OrderedJSON] = [:]
        for path in files.keys.sorted() {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.first == dir else { continue }
            let id: String
            let inFolder: Bool
            if parts.count == 2, parts[1].hasSuffix(".json"), parts[1].count > 5 { id = String(parts[1].dropLast(5)); inFolder = false }
            else if parts.count == 3, parts[2] == "\(leaf).json", !parts[1].isEmpty { id = parts[1]; inFolder = true }
            else { continue }
            if byId[id] != nil {
                if !inFolder { continue }
            } else {
                order.append(id)
            }
            byId[id] = files[path]
        }
        return order.compactMap { byId[$0] }
    }

    // MARK: Lookups

    func org(_ id: String) -> OrderedJSON? { orgs.first { $0["id"]?.string == id } }
    func lead(_ org: String) -> OrderedJSON? { leads.first { $0["org"]?.string == org } }
    func decision(for id: String) -> OrderedJSON? { decisions.first { Self.key(of: $0) == id } }
    func task(_ id: String) -> OrderedJSON? { tasks.first { $0["id"]?.string == id } }
    func person(_ id: String) -> OrderedJSON? { people.first { $0["id"]?.string == id } }

    /// Whether the open vault says it holds only made-up data.
    var synthetic: Bool { manifest?["synthetic"] == .bool(true) }

    // MARK: checkDecision

    static func matches(_ text: String?, _ pattern: String) -> Bool {
        guard let text else { return false }
        return text.range(of: pattern, options: .regularExpression) != nil
    }
    /// ISO times are read with or without fractional seconds, and written without them (crm.mjs ISO, isoSeconds).
    static func isISO(_ t: String?) -> Bool { matches(t, #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?Z$"#) }
    static func isoSeconds(_ t: String) -> String { t.replacingOccurrences(of: #"\.\d{1,9}Z$"#, with: "Z", options: .regularExpression) }
    /// `wIso`: the time without fractional seconds, or nil when it is not an ISO time.
    static func writeISO(_ t: String) -> String? { isISO(t) ? isoSeconds(t) : nil }
    static func isDay(_ t: String?) -> Bool { matches(t, #"^\d{4}-\d{2}-\d{2}$"#) }
    static func isOptionID(_ t: String?) -> Bool { matches(t, #"^[a-z0-9-]{1,32}$"#) }

    func checkDecision(_ d: OrderedJSON) -> [String] {
        let whereText = "decision \(Self.key(of: d).flatMap { $0.isEmpty ? nil : $0 } ?? "?")"
        guard d.isObject, d["schema"]?.string == "crm.decision/1" else { return ["\(whereText): not crm.decision/1"] }
        var e: [String] = []
        let hasOrg = d["org"].map { $0 != .null } ?? false, hasTask = Self.isTaskDecision(d)
        if hasOrg && hasTask { e.append("\(whereText): about a company or a task, not both") }
        else if hasTask { if !tasks.contains(where: { $0["id"]?.string == d["task"]?.string }) { e.append("\(whereText): no such task") } }
        else if !orgs.contains(where: { $0["id"]?.string == d["org"]?.string }) { e.append("\(whereText): no such company") }
        if (d["question"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { e.append("\(whereText): no question") }
        let options = d["options"]?.array
        if let options, (2...6).contains(options.count) {
            for o in options where !Self.isOptionID(o["id"]?.string)
                || (o["label"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                e.append("\(whereText): an option needs an id and a label")
            }
        } else {
            e.append("\(whereText): needs 2 to 6 options")
        }
        let ids = (options ?? []).map { $0["id"]?.string }
        if Set(ids).count != ids.count { e.append("\(whereText): repeated option id") }
        if let r = d["recommendation"], r != .null, !ids.contains(r.string) { e.append("\(whereText): the recommendation is not an option") }
        if let c = d["context"], c != .null, c.array == nil { e.append("\(whereText): context must be a list") }
        if let b = d["blocks"], b != .null, b.array == nil { e.append("\(whereText): blocks must be a list") }
        if let due = d["due"], due != .null, !Self.isDay(due.string) {
            e.append("\(whereText): due must be yyyy-mm-dd")
        }
        if let a = d["answer"], a != .null {
            let okOption = ids.contains(a["option"]?.string)
            let okAt = Self.isISO(a["at"]?.string)
            let okBy = !(a["by"]?.string ?? "").isEmpty
            if !okOption || !okAt || !okBy { e.append("\(whereText): the answer needs an option, by and at") }
        }
        return e
    }

    // MARK: leadEditFile

    func leadEditFile(org: String, stage: String, owner: String, nextStep: String = "", nextStepDue: String = "", at: String) throws -> [FileOut] {
        guard self.org(org) != nil else { throw Problem.refused("no such company \(org)") }
        guard stages.contains(where: { $0.id == stage }) else { throw Problem.refused("unknown stage \(stage)") }
        guard !owner.isEmpty else { throw Problem.refused("a lead needs an owner") }
        if !nextStepDue.isEmpty, !Self.isDay(nextStepDue) { throw Problem.refused("the due date must be yyyy-mm-dd") }
        guard let at = Self.writeISO(at) else { throw Problem.refused("needs the time, as an ISO time") }
        var lead = lead(org) ?? .object([])
        lead = lead.setting("schema", .string("crm.lead/1")).setting("org", .string(org)).setting("stage", .string(stage))
            .setting("owner", .string(owner)).setting("updated_at", .string(at))
        lead = nextStep.isEmpty ? lead.removing("next_step") : lead.setting("next_step", .string(nextStep))
        lead = nextStepDue.isEmpty ? lead.removing("next_step_due") : lead.setting("next_step_due", .string(nextStepDue))
        return [FileOut(path: "crm/leads/\(org).json", record: lead)]
    }

    // MARK: answerFiles

    /// The files an answer writes: the decision with its answer, and the board item moved to Done.
    func answerFiles(org: String, option: String, note: String = "", by: String, at: String) throws -> [FileOut] {
        guard let d = decision(for: org) else { throw Problem.refused("no decision for \(org)") }
        if Self.isTaskDecision(d) { throw Problem.refused("a decision about a task: answer it on the web CRM for now") }
        guard let opt = (d["options"]?.array ?? []).first(where: { $0["id"]?.string == option }) else { throw Problem.refused("unknown option \(option)") }
        guard !by.isEmpty else { throw Problem.refused("an answer needs who gave it") }
        guard let at = Self.writeISO(at) else { throw Problem.refused("needs the time, as an ISO time") }
        var answer: [(String, OrderedJSON)] = [("option", .string(option))]
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { answer.append(("note", .string(Self.slice(trimmed, 500)))) }
        answer.append(("by", .string(by)))
        answer.append(("at", .string(at)))
        let record = d.setting("answer", .object(answer))
        // The lead moves only to the stage the vault marks done; with none marked, only the decision is written (B2).
        let record0 = record
        guard let done = stages.first(where: \.done)?.id else { return [FileOut(path: "crm/decisions/\(org).json", record: record0)] }
        let label = opt["label"]?.string ?? option
        let then = opt["then"]?.string ?? ""
        let nextStep = Self.slice("Decided: \(label)" + (then.isEmpty ? "" : " (\(then))"), 200)
        let owner = lead(org)?["owner"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? by
        let leadFiles = try leadEditFile(org: org, stage: done, owner: owner, nextStep: nextStep, at: at)
        return [FileOut(path: "crm/decisions/\(org).json", record: record)] + leadFiles
    }

    // MARK: decisionGraph

    struct GraphPerson: Equatable, Sendable { let id: String; let name: String; let type: String }
    struct Graph: Equatable, Sendable { let org: String; let name: String; let answered: Bool; let owner: String?; let blocks: [GraphPerson] }

    func decisionGraph(org: String) -> Graph? {
        guard let d = decision(for: org) else { return nil }
        let isTask = Self.isTaskDecision(d)
        let blocks = (d["blocks"]?.array ?? []).compactMap(\.string).map { id -> GraphPerson in
            if let p = person(id) { return GraphPerson(id: id, name: p["name"]?.string ?? id, type: p["type"]?.string ?? "contact") }
            return GraphPerson(id: id, name: id, type: "unknown")
        }
        let answered: Bool = { if let a = d["answer"], a != .null { return true }; return false }()
        if isTask {
            let t = task(org)
            return Graph(org: org, name: t?["title"]?.string ?? org, answered: answered, owner: t?["owner"]?.string, blocks: blocks)
        }
        return Graph(org: org, name: self.org(org)?["name"]?.string ?? org, answered: answered,
                     owner: lead(org)?["owner"]?.string, blocks: blocks)
    }

    /// An ISO time to the second, as the web CRM writes it.
    static func isoNow(_ date: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }
}

extension WebCRM {
    /// JavaScript's `slice(0, n)`: the first n UTF-16 units. A pair split at the end is dropped whole.
    static func slice(_ s: String, _ n: Int) -> String {
        var out = String.UnicodeScalarView()
        var units = 0
        for scalar in s.unicodeScalars {
            let w = scalar.value > 0xFFFF ? 2 : 1
            if units + w > n { break }
            units += w
            out.append(scalar)
        }
        return String(out)
    }
}
