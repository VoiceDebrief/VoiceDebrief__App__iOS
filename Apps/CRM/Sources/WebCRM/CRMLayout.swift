import Foundation

/// Which sections a person sees, the same on the web and on iOS (cl-1.crm.design, 1 December 2026, after
/// "The bigger the software, the simpler it becomes"):
/// 1. the vault's sections: crm.mjs `sectionsFor(manifest)` (SECTIONS and DEFAULT_SECTIONS copied from Site__Tool__CRM dev);
/// 2. narrowed by the person's own ux/<person-id>.json (crm.ux/1), found through this device's signing fingerprint
///    in people/<id>.json keys[].fp, or by the role preset when there is no file;
/// 3. everything else under More. On iOS only Decisions is native inside a CRM vault; the rest open the web CRM.
struct CRMLayout: Equatable, Sendable {
    struct Section: Equatable, Sendable, Identifiable {
        let id: String
        let title: String
        var native: Bool { CRMLayout.nativeOnIOS.contains(id) }
        var webURL: URL { URL(string: "https://crm.tool.sovereignweb.site/app/#/\(id)")! }
    }

    static let sections: [(id: String, title: String)] = [
        ("today", "Today"), ("board", "Lead board"), ("hot", "Hot list"),
        ("follow-ups", "Follow-ups"), ("contacts", "Contacts"), ("people", "People"),
        ("outbox", "Outbox"), ("import", "Import"), ("threads", "Unlinked threads"),
        ("inbox", "Inbox"), ("calendar", "Calendar"), ("drive", "Drive"), ("files", "Files"),
        ("decisions", "Decisions"),
    ]
    static let defaultSections = ["today", "hot", "board", "follow-ups", "contacts", "people", "outbox", "import", "threads"]
    static let nativeOnIOS: Set<String> = ["decisions"]

    var person: String?
    var profile: String
    var home: String
    var main: [Section]
    var more: [Section]
    var features: [String: Bool]
    /// Whether a crm.ux/1 file decided it (else the role preset).
    var fromFile: Bool

    func feature(_ name: String) -> Bool { features[name] ?? false }

    /// crm.mjs sectionsFor, ported line for line.
    static func sectionsFor(_ manifest: OrderedJSON?) -> [Section] {
        let titles = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0.title) })
        var seen = Set<String>(), out: [Section] = []
        for x in manifest?["sections"]?.array ?? [] {
            guard let id = x["id"]?.string, titles[id] != nil, !seen.contains(id) else { continue }
            seen.insert(id)
            let given = x["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            out.append(Section(id: id, title: given.isEmpty ? titles[id]! : WebCRM.slice(given, 40)))
        }
        return out.isEmpty ? defaultSections.map { Section(id: $0, title: titles[$0]!) } : out
    }

    static func title(_ id: String) -> String { sections.first { $0.id == id }?.title ?? id }

    /// The person this device belongs to: the one whose keys[] holds its fingerprint.
    static func person(in crm: WebCRM, fingerprint: String?) -> OrderedJSON? {
        guard let fingerprint else { return nil }
        return crm.people.first { p in (p["keys"]?.array ?? []).contains { $0["fp"]?.string == fingerprint } }
    }

    /// The role preset's profile: type team with role Instructs is owner; anyone else known is a member; a device no
    /// record holds is treated as a member too on iOS (design's "invitee" needs an invite context the app does not have).
    static func profile(of person: OrderedJSON?) -> String {
        guard let p = person else { return "member" }
        if p["type"]?.string == "team" && p["role"]?.string == "Instructs" { return "owner" }
        return "member"
    }

    static func make(crm: WebCRM, fingerprint: String?) -> CRMLayout {
        let vault = sectionsFor(crm.manifest)
        // Decisions is offered whenever the vault holds any, so a person can put it first.
        let available = vault + (vault.contains { $0.id == "decisions" } || crm.decisions.isEmpty ? [] : [Section(id: "decisions", title: title("decisions"))])
        let byId = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let person = person(in: crm, fingerprint: fingerprint)
        let personID = person?["id"]?.string
        let ux = crm.uxFiles.first { u in
            guard u["schema"]?.string == "crm.ux/1", let id = personID, u["person"]?.string == id else { return false }
            guard let keys = u["applies_to_keys"]?.array else { return true }
            return keys.contains { $0.string == fingerprint }
        }
        var profile = ux?["profile"]?.string ?? profile(of: person)
        if !["invitee", "member", "owner", "power"].contains(profile) { profile = "member" }

        var mainIDs: [String]
        var features: [String: Bool]
        var home: String
        switch profile {
        case "owner":
            mainIDs = ["decisions"] + available.map(\.id).filter { $0 != "decisions" }
            features = ["ask": true, "board_filters": false, "add_company": true, "import": true, "decision_notes": true]
            home = "decisions"
        case "power":
            mainIDs = ["decisions"] + available.map(\.id).filter { $0 != "decisions" }
            features = ["ask": true, "board_filters": true, "add_company": true, "import": true, "decision_notes": true]
            home = "today"
        case "invitee":
            mainIDs = ["today"]
            features = ["ask": false, "board_filters": false, "add_company": false, "import": false]
            home = "today"
        default:
            mainIDs = available.map(\.id).filter { !["import", "threads", "hot"].contains($0) }
            features = ["ask": true, "board_filters": false]
            home = "today"
        }
        if let ux {
            if let list = ux["sections"]?.array?.compactMap(\.string) { mainIDs = list }
            if let h = ux["home"]?.string { home = h }
            if case .object(let pairs)? = ux["features"] { for (k, v) in pairs { if case .bool(let b) = v { features[k] = b } } }
        }
        var seen = Set<String>()
        let main = mainIDs.compactMap { id -> Section? in
            guard let s = byId[id], seen.insert(id).inserted else { return nil }
            return s
        }
        let more = profile == "power" ? [] : available.filter { !seen.contains($0.id) }
        if !main.contains(where: { $0.id == home }) { home = main.first?.id ?? "decisions" }
        return CRMLayout(person: personID, profile: profile, home: home, main: main, more: more, features: features, fromFile: ux != nil)
    }
}
