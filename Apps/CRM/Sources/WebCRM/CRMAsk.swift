import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// "Ask the CRM": Apple's on-device model (Foundation Models) answers one question about the open CRM vault
/// (Dinis Cruz, 1 December 2026: "we have access to Apple Intelligence ... which I really want to give a good
/// test drive"; org-task0047). The repository's pattern (SGit's VaultAsk, VoiceDebrief's Lab): one question in a
/// fresh session with no history; the model reaches the CRM only through read-only tools over a copy of the
/// records taken before the question; every call is recorded and shown. Nothing leaves the device, no tool
/// changes anything, and the model never answers a decision: that stays the person's own button.

/// The work behind the tools: plain functions over a copy of the CRM, tested without a model.
struct CRMAskToolbox: Sendable {
    let crm: WebCRM
    var now = Date()
    static let most = 40

    struct Result: Equatable, Sendable {
        let text: String
        let ok: Bool
    }

    /// Today as the CRM writes dates (yyyy-mm-dd, UTC).
    var today: String { String(WebCRM.isoNow(now).prefix(10)) }

    func orgName(_ id: String?) -> String {
        guard let id else { return "no company" }
        return crm.org(id)?["name"]?.string ?? id
    }

    func stageName(_ id: String?) -> String {
        guard let id else { return "no stage" }
        return crm.stages.first { $0.id == id }?.name ?? id
    }

    func isOpen(_ d: OrderedJSON) -> Bool { !(d["answer"].map { $0 != .null } ?? false) }

    /// A stage is done when it is marked done: true, or its id is won (as the browser's tools count it).
    func isDone(_ lead: OrderedJSON) -> Bool {
        let id = lead["stage"]?.string
        return id == "won" || (crm.stages.first { $0.id == id }?.done ?? false)
    }

    func isOverdue(_ lead: OrderedJSON) -> Bool {
        guard let due = lead["next_step_due"]?.string, WebCRM.isDay(due) else { return false }
        return due < today && !isDone(lead)
    }

    private func leadLine(_ l: OrderedJSON) -> String {
        var parts = ["\(orgName(l["org"]?.string)): \(stageName(l["stage"]?.string))"]
        if let owner = l["owner"]?.string { parts.append("owner \(owner)") }
        if let next = l["next_step"]?.string { parts.append("next step: \(next)") }
        if let due = l["next_step_due"]?.string { parts.append("due \(due)\(isOverdue(l) ? " (overdue)" : "")") }
        return parts.joined(separator: "; ")
    }

    static let maxCharacters = 4000

    /// At most 40 rows, then "and N more."; the whole text at most 4,000 characters (UTF-16, as JavaScript counts),
    /// cut at a whole row. Every row has secret-shaped text hidden first.
    private func capped(_ rows: [String], empty: String) -> Result {
        guard !rows.isEmpty else { return Result(text: empty, ok: true) }
        let lines = rows.map(Self.unsecret)
        var shown = Array(lines.prefix(Self.most))
        func text(_ s: [String]) -> String {
            let more = lines.count - s.count
            return (s + (more > 0 ? ["and \(more) more."] : [])).joined(separator: "\n")
        }
        while shown.count > 1 && text(shown).utf16.count > Self.maxCharacters { shown.removeLast() }
        return Result(text: text(shown), ok: true)
    }

    private func done(_ lines: [String], separator: String = "\n", ok: Bool = true) -> Result {
        Result(text: Self.unsecret(lines.joined(separator: separator)), ok: ok)
    }

    // MARK: Never show a secret (crm/llm/llm.mjs unsecret, copied; built from parts so this file does not match itself)

    static let secretPattern: NSRegularExpression = {
        let dash5 = String(repeating: "-", count: 5)
        let parts = [
            "\(dash5)BEGIN [A-Z0-9 ]*PRIVATE KEY\(dash5)[\\s\\S]*?\(dash5)END [A-Z0-9 ]*PRIVATE KEY\(dash5)",
            #"\b[km]1\.[A-Za-z0-9_.-]{60,}"#,
            #"\bs"# + #"k-(?:ant-|or-v1-)?[A-Za-z0-9_-]{20,}"#,
            #"\bsgit_(?:private_vault|private_read|vk1|rk1)_[A-Za-z0-9:]{8,}"#,
            #"\bgh[pousr]_[A-Za-z0-9]{36,}"#, #"\bgithub_pat_[A-Za-z0-9_]{22,}"#,
            #"\bya29\.[A-Za-z0-9_-]{20,}"#, #"\bAI"# + #"za[0-9A-Za-z_-]{35}\b"#,
            #"\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#,
            #"\b(?:AK"# + #"IA|ASIA)[0-9A-Z]{16}\b"#, #"\bxox[abprs]-[A-Za-z0-9-]{10,}"#,
        ]
        return try! NSRegularExpression(pattern: parts.joined(separator: "|"))
    }()

    static func unsecret(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return secretPattern.stringByReplacingMatches(in: text, range: range, withTemplate: "[hidden]")
    }

    /// Accent- and case-insensitive containment ("ines" finds Inês).
    static func folds(_ text: String, _ wanted: String) -> Bool {
        text.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    // MARK: The tools

    func summary() -> Result {
        let name = crm.manifest?["name"]?.string
        var lines = [crm.synthetic ? "\(name ?? "This CRM vault") holds made-up data only." : (name.map { "\($0)." } ?? "This is a CRM vault.")]
        if let about = crm.manifest?["about"]?.string?.trimmingCharacters(in: .whitespaces), !about.isEmpty {
            lines.append(".!?".contains(about.last!) ? about : about + ".")
        }
        lines.append("\(crm.orgs.count) compan\(crm.orgs.count == 1 ? "y" : "ies") and \(crm.people.count) \(crm.people.count == 1 ? "person" : "people").")
        let byStage = crm.stages.compactMap { s -> String? in
            let n = crm.leads.filter { $0["stage"]?.string == s.id }.count
            return n > 0 ? "\(n) \(s.name)" : nil
        }
        if !byStage.isEmpty { lines.append("Leads by stage: \(byStage.joined(separator: ", ")).") }
        let open = crm.decisions.filter(isOpen)
        lines.append(open.isEmpty ? "No decision waits for an answer." : "\(open.count) decision\(open.count == 1 ? "" : "s") wait\(open.count == 1 ? "s" : "") for an answer.")
        let overdue = crm.leads.filter(isOverdue)
        if !overdue.isEmpty { lines.append("\(overdue.count) next step\(overdue.count == 1 ? " is" : "s are") overdue.") }
        lines.append("Today is \(today).")
        return done(lines, separator: " ")
    }

    func board(stage: String) -> Result {
        let wanted = stage.trimmingCharacters(in: .whitespaces).lowercased()
        let order = Dictionary(uniqueKeysWithValues: crm.stages.enumerated().map { ($1.id, $0) })
        let rows = crm.leads.filter { l in
            wanted.isEmpty || l["stage"]?.string?.lowercased() == wanted || stageName(l["stage"]?.string).lowercased() == wanted
        }.sorted {
            let a = order[$0["stage"]?.string ?? ""] ?? 99, b = order[$1["stage"]?.string ?? ""] ?? 99
            return a != b ? a < b : orgName($0["org"]?.string) < orgName($1["org"]?.string)
        }
        if rows.isEmpty && !wanted.isEmpty && !crm.stages.contains(where: { $0.id == wanted || $0.name.lowercased() == wanted }) {
            return Result(text: "There is no stage called \(stage). The stages are: \(crm.stages.map(\.name).joined(separator: ", ")).", ok: false)
        }
        return capped(rows.map(leadLine), empty: crm.leads.isEmpty ? "No company is on the board." : "No company is at that stage.")
    }

    func company(_ text: String) -> Result {
        let wanted = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return Result(text: "Name a company.", ok: false) }
        guard let org = crm.orgs.first(where: { $0["id"]?.string?.lowercased() == wanted })
                ?? crm.orgs.first(where: { ($0["name"]?.string ?? "").lowercased().contains(wanted) }) else {
            return Result(text: "No company matches \(text).", ok: false)
        }
        let id = org["id"]?.string ?? ""
        var lines = ["\(org["name"]?.string ?? id) (id \(id))"]
        if let kind = org["kind"]?.string { lines.append("kind: \(kind)") }
        if let domain = org["domain"]?.string { lines.append("domain: \(domain)") }
        if let lead = crm.lead(id) { lines.append("lead: " + leadLine(lead)) }
        let people = crm.people.filter { $0["org"]?.string == id }
        for p in people.prefix(Self.most) {
            lines.append("person: \(p["name"]?.string ?? "?")" + (p["role"]?.string.map { ", \($0)" } ?? "") + (p["type"]?.string.map { " (\($0))" } ?? ""))
        }
        if let d = crm.decision(for: id) {
            lines.append("decision: \(d["question"]?.string ?? "") (\(isOpen(d) ? "waiting for an answer" : "answered: \(d.answerLabel ?? "")"))")
        }
        return done(lines)
    }

    func decisions(openOnly: Bool) -> Result {
        let list = crm.decisions.filter { !openOnly || isOpen($0) }
        return capped(list.map { d in
            let options = (d["options"]?.array ?? []).compactMap { $0["label"]?.string }.joined(separator: " / ")
            var line = "\(d.decisionKey): \(d["question"]?.string ?? "") [\(options)]"
            if let r = d["recommendation"]?.string, let label = (d["options"]?.array ?? []).first(where: { $0["id"]?.string == r })?["label"]?.string {
                line += " recommended: \(label)"
            }
            if let due = d["due"]?.string { line += "; due \(due)" }
            if !isOpen(d) { line += "; answered \(d.answerLabel ?? "") by \(d["answer"]?["by"]?.string ?? "?")" }
            return line
        }, empty: openOnly ? "No decision waits for an answer." : "There are no decisions.")
    }

    func decision(_ id: String) -> Result {
        let wanted = id.trimmingCharacters(in: .whitespaces)
        guard let d = crm.decision(for: wanted) ?? crm.decisions.first(where: {
            ($0["question"]?.string ?? "").lowercased().contains(wanted.lowercased()) && !wanted.isEmpty
        }) else { return Result(text: "No decision matches \(id).", ok: false) }
        var lines = ["\(d["question"]?.string ?? "") (about \(crm.decisionGraph(org: d.decisionKey)?.name ?? d.decisionKey))"]
        for o in d["options"]?.array ?? [] {
            lines.append("option: \(o["label"]?.string ?? "")" + (o["then"]?.string.map { ", then \($0)" } ?? ""))
        }
        if let why = d["why"]?.string { lines.append("why: \(why)") }
        for c in (d["context"]?.array ?? []).compactMap(\.string) { lines.append("context: \(c)") }
        if let blocks = crm.decisionGraph(org: d.decisionKey)?.blocks, !blocks.isEmpty {
            lines.append("waiting on it: \(blocks.map(\.name).joined(separator: ", "))")
        }
        if let by = d["asked_by"]?.string { lines.append("asked by \(by)") }
        if isOpen(d) {
            lines.append("Not answered yet.")
        } else {
            let a = d["answer"]
            let day = String((a?["at"]?.string ?? "").prefix(10))
            let note = a?["note"]?.string.flatMap { $0.isEmpty ? nil : $0 }
            lines.append("Answered \(d.answerLabel ?? "") by \(a?["by"]?.string ?? "?") on \(day)" + (note.map { ": \($0)." } ?? "."))
        }
        return done(lines)
    }

    func findPerson(_ text: String) -> Result {
        let wanted = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return Result(text: "Name a person.", ok: false) }
        let found = crm.people.filter { Self.folds($0["name"]?.string ?? "", wanted) }
        return capped(found.map { p in
            "\(p["name"]?.string ?? "?")" + (p["role"]?.string.map { ", \($0)" } ?? "") + (p["org"]?.string.map { " at \(orgName($0))" } ?? "")
                + (p["type"]?.string.map { " (\($0))" } ?? "") + (p["met"]?.string.map { "; met at \($0)" } ?? "")
        }, empty: "Nobody called \(text).")
    }

    func due(days: Int) -> Result {
        let horizon = String(WebCRM.isoNow(now.addingTimeInterval(Double(max(0, min(days, 60))) * 86_400)).prefix(10))
        let rows = crm.leads.filter { l in
            guard let due = l["next_step_due"]?.string, WebCRM.isDay(due) else { return false }
            return due <= horizon && !isDone(l)
        }.sorted {
            let a = $0["next_step_due"]?.string ?? "", b = $1["next_step_due"]?.string ?? ""
            return a != b ? a < b : orgName($0["org"]?.string) < orgName($1["org"]?.string)
        }
        return capped(rows.map(leadLine), empty: "Nothing is due in the next \(days) day\(days == 1 ? "" : "s").")
    }
}

extension CRMAskToolbox {
    /// Runs one tool by its name and its recorded argument text, as the model called it. Unknown names fail plainly.
    func run(_ name: String, _ arguments: String) -> Result {
        switch name {
        case "crm_summary": return summary()
        case "board": return board(stage: arguments)
        case "company": return company(arguments)
        case "decisions": return decisions(openOnly: arguments == "true")
        case "decision": return decision(arguments)
        case "find_person": return findPerson(arguments)
        case "due": return due(days: Int(arguments) ?? 0)
        default: return Result(text: "There is no tool called \(name).", ok: false)
        }
    }

    /// Replays a question's recorded tool calls against the CRM as it is now (Dinis Cruz, 1 December 2026: agents must
    /// be visible, understandable and replayable). For each call: whether the tool says the same thing today.
    func replay(_ record: CRMAskRecord) -> [CRMAskReplay] {
        record.calls.map { c in
            let now = run(c.name, c.arguments)
            return CRMAskReplay(call: c, result: now.text, same: now.text == c.result)
        }
    }
}

/// One recorded call, run again.
struct CRMAskReplay: Equatable, Sendable, Identifiable {
    let call: CRMAskCall
    let result: String
    let same: Bool
    var id: Int { call.id }
}

/// One call the model made, as the screen shows it.
struct CRMAskCall: Equatable, Sendable, Identifiable {
    let id: Int
    let name: String
    let arguments: String
    let result: String
    let ok: Bool
}

/// Everything that passed through one question.
struct CRMAskRecord: Equatable, Sendable {
    var question: String
    var answer = ""
    var problem: String?
    var calls: [CRMAskCall] = []
    var seconds = 0.0
}

/// Collects the tool calls of one question. Tools may be called concurrently, so it is locked.
final class CRMAskRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [CRMAskCall] = []

    var calls: [CRMAskCall] {
        lock.lock()
        defer { lock.unlock() }
        return kept
    }

    func record(_ name: String, _ arguments: String, _ work: () -> CRMAskToolbox.Result) -> String {
        let result = work()
        lock.lock()
        kept.append(CRMAskCall(id: kept.count + 1, name: name, arguments: arguments, result: result.text, ok: result.ok))
        lock.unlock()
        return result.text
    }
}

enum CRMAsk {
    static let instructions = """
    You answer one question about a CRM: companies, people, the lead board, next steps and decisions. \
    You can see the CRM only through the tools. Call a tool before you answer. Answer in two or three plain \
    sentences, in British English. Never decide or answer a decision yourself; the person does that. If the \
    tools do not tell you, say that you do not know.
    """

    /// The greeting's question: the model says hello and what waits, from crm_summary.
    static func greeting(name: String) -> String {
        let who = name.trimmingCharacters(in: .whitespaces).isEmpty ? "the person" : name
        return "Greet \(who) in one friendly sentence, then say in one sentence what waits for them in this CRM."
    }

    /// Whether Apple's model can run here, and if not, why, in words for the screen.
    static var unavailable: String? {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return "This device does not support Apple Intelligence."
            case .appleIntelligenceNotEnabled: return "Apple Intelligence is switched off in Settings."
            case .modelNotReady: return "Apple's model is still downloading. Try again later."
            @unknown default: return "Apple's model is not available right now."
            }
        }
        #else
        return "This build has no Foundation Models SDK."
        #endif
    }

    static func ask(_ question: String, crm: WebCRM, now: Date = Date()) async -> CRMAskRecord {
        var record = CRMAskRecord(question: question)
        let started = Date()
        if let why = unavailable {
            record.problem = why
            return record
        }
        #if canImport(FoundationModels)
        let recorder = CRMAskRecorder()
        let toolbox = CRMAskToolbox(crm: crm, now: now)
        let tools: [any Tool] = [CRMSummaryTool(toolbox: toolbox, recorder: recorder), CRMBoardTool(toolbox: toolbox, recorder: recorder),
                                 CRMCompanyTool(toolbox: toolbox, recorder: recorder), CRMDecisionsTool(toolbox: toolbox, recorder: recorder),
                                 CRMDecisionTool(toolbox: toolbox, recorder: recorder), CRMFindPersonTool(toolbox: toolbox, recorder: recorder),
                                 CRMDueTool(toolbox: toolbox, recorder: recorder)]
        let session = LanguageModelSession(tools: tools, instructions: instructions)
        do {
            record.answer = try await session.respond(to: question).content
        } catch {
            record.problem = "Apple's model did not answer: \(error.localizedDescription)"
        }
        record.calls = recorder.calls
        #endif
        record.seconds = Date().timeIntervalSince(started)
        return record
    }
}

#if canImport(FoundationModels)
struct CRMSummaryTool: Tool {
    let name = "crm_summary"
    let description = "The CRM at a glance: its name, whether it is made-up, how many companies and people, leads by stage, decisions waiting, next steps overdue, and today's date"
    let toolbox: CRMAskToolbox
    let recorder: CRMAskRecorder

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        recorder.record(name, "") { toolbox.summary() }
    }
}

struct CRMBoardTool: Tool {
    let name = "board"
    let description = "The lead board: one row per company with its stage, owner, next step and due date, in stage order"
    let toolbox: CRMAskToolbox
    let recorder: CRMAskRecorder

    @Generable
    struct Arguments {
        @Guide(description: "A stage id or name to show only that stage, such as talking or Proposal. Empty for every stage")
        let stage: String
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.record(name, arguments.stage) { toolbox.board(stage: arguments.stage) }
    }
}

struct CRMCompanyTool: Tool {
    let name = "company"
    let description = "One company: its kind, domain, lead row, people and decision"
    let toolbox: CRMAskToolbox
    let recorder: CRMAskRecorder

    @Generable
    struct Arguments {
        @Guide(description: "The company's name, or part of it, or its id")
        let name: String
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.record(name, arguments.name) { toolbox.company(arguments.name) }
    }
}

struct CRMDecisionsTool: Tool {
    let name = "decisions"
    let description = "The decisions in the CRM: question, options, recommendation, due date, and whether answered"
    let toolbox: CRMAskToolbox
    let recorder: CRMAskRecorder

    @Generable
    struct Arguments {
        @Guide(description: "True for only the decisions still waiting for an answer")
        let openOnly: Bool
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.record(name, "\(arguments.openOnly)") { toolbox.decisions(openOnly: arguments.openOnly) }
    }
}

struct CRMDecisionTool: Tool {
    let name = "decision"
    let description = "One decision in full: its options, why, context, and who waits on it"
    let toolbox: CRMAskToolbox
    let recorder: CRMAskRecorder

    @Generable
    struct Arguments {
        @Guide(description: "The decision's id (the company or task it is about), or words from its question")
        let id: String
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.record(name, arguments.id) { toolbox.decision(arguments.id) }
    }
}

struct CRMFindPersonTool: Tool {
    let name = "find_person"
    let description = "People whose name contains some text, with their company, role and where we met"
    let toolbox: CRMAskToolbox
    let recorder: CRMAskRecorder

    @Generable
    struct Arguments {
        @Guide(description: "Part of a person's name")
        let name: String
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.record(name, arguments.name) { toolbox.findPerson(arguments.name) }
    }
}

struct CRMDueTool: Tool {
    let name = "due"
    let description = "Next steps due within some days, and those already overdue, earliest first"
    let toolbox: CRMAskToolbox
    let recorder: CRMAskRecorder

    @Generable
    struct Arguments {
        @Guide(description: "How many days ahead to look", .range(0...60))
        let days: Int
    }

    func call(arguments: Arguments) async throws -> String {
        recorder.record(name, "\(arguments.days)") { toolbox.due(days: arguments.days) }
    }
}
#endif
