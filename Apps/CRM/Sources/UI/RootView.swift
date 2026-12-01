import SGitPeople
import SwiftUI

/// A sidebar on an iPad, a list that pushes on an iPhone: NavigationSplitView collapses on its own.
struct RootView: View {
    let crm: CRMVault
    let apps: VaultApps
    let keys: KeysModel
    let google: GoogleAuth
    let team: TeamVault
    var problem: String?
    @Binding var sample: Bool
    @State private var selection: CRMSection? = .decisions

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    ForEach(CRMSection.sidebar) { section in
                        NavigationLink(value: section) {
                            Label(section.title, systemImage: section.systemImage)
                        }
                    }
                }
                Section {
                    NavigationLink(value: CRMSection.about) {
                        Label(CRMSection.about.title, systemImage: CRMSection.about.systemImage)
                    }
                }
            }
            .navigationTitle("SGit CRM")
            .safeAreaInset(edge: .top) {
                if sample {
                    Label("Sample data: invented people", systemImage: "theatermasks")
                        .font(.footnote).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.yellow.opacity(0.2))
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.footnote).padding().frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.15))
                }
            }
        } detail: {
            NavigationStack {
                SectionScreen(section: selection ?? .followUps, crm: crm, apps: apps, keys: keys, google: google, team: team, sample: $sample)
            }
        }
    }
}

/// One section's screen. A section not built yet says so, and which step of the brief builds it.
struct SectionScreen: View {
    let section: CRMSection
    let crm: CRMVault
    let apps: VaultApps
    let keys: KeysModel
    let google: GoogleAuth
    let team: TeamVault
    @Binding var sample: Bool

    var body: some View {
        Group {
            if let app = apps.app(for: section), let key = apps.keyText(for: app) {
                VaultAppSection(section: section, app: app, keyText: key)
            } else {
                native
            }
        }
        .navigationTitle(section.title)
    }

    @ViewBuilder
    private var native: some View {
            switch section {
            case .about:
                AboutView(crm: crm, sample: $sample)
            case .followUps:
                FollowUpsView(crm: crm, trySample: sample ? nil : { sample = true })
            case .introductions:
                IntroductionsView(crm: crm)
            case .drafts:
                DraftsView(crm: crm)
            case .inbox:
                InboxView(crm: crm, auth: google)
            case .decisions:
                DecisionsView(team: team)
            case .people:
                PeopleList(crm: crm)
            case .organisations:
                OrganisationsList(crm: crm)
            case .importing:
                ImportView(crm: crm)
            case .workflows:
                WorkflowsView()
            case .labs:
                LabsView(apps: apps)
            case .keys:
                KeysView(keys: keys, crm: crm)
            case .agents:
                AgentsView(crm: crm, apps: apps)
            default:
                ContentUnavailableView {
                    Label(section.title, systemImage: section.systemImage)
                } description: {
                    Text(section.purpose)
                    if let step = section.step {
                        Text("Not built yet: step \(step) of the plan.")
                            .font(.footnote)
                    }
                }
            }
    }
}

struct AboutView: View {
    let crm: CRMVault
    @Binding var sample: Bool

    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: AppInfo.versionLine)
                LabeledContent("Bundle", value: AppInfo.bundleID)
            }
            Section {
                Toggle("Try with sample data", isOn: $sample)
            } footer: {
                Text("Invented people, organisations, follow-ups and introductions from \(SampleData.event), in a vault of their own. Your own records are not touched; switch it off to go back to them.")
            }
            Section(sample ? "The sample vault" : "Your CRM vault") {
                LabeledContent("Kept", value: "On this device")
                if let id = crm.vaultID { LabeledContent("Vault", value: id).font(.footnote.monospaced()) }
                LabeledContent("People", value: "\(crm.people.count)")
                LabeledContent("Organisations", value: "\(crm.organisations.count)")
                LabeledContent("Commits", value: "\(crm.commits)")
                if let key = crm.signerFingerprint { LabeledContent("Signing key", value: key).font(.footnote.monospaced()) }
                if !crm.unreadable.isEmpty { LabeledContent("Files that are not valid records", value: "\(crm.unreadable.count)") }
            }
            Section("What it is") {
                Text("A CRM of our own, on sgit vaults the user owns. First used to follow up the contacts and actions from Web Summit 2026.")
                Text("Agents propose records and drafts; a person reviews them and sends every message themselves.")
            }
            Section("What this build does") {
                ForEach(CRMSection.sidebar) { section in
                    LabeledContent(section.title, value: section.isBuilt ? "Built" : "Not built yet")
                }
            }
        }
    }
}

#Preview {
    @Previewable @State var sample = false
    RootView(crm: CRMVault(store: MemoryStore(), root: FileManager.default.temporaryDirectory.appending(path: "crm-preview")),
             apps: VaultApps(store: MemoryStore(), defaults: UserDefaults(suiteName: "crm-preview") ?? .standard),
             keys: KeysModel(peopleKeychain: MemoryKeychain(), secretsKeychain: MemoryKeychain(), folder: nil),
             google: GoogleAuth(store: MemoryStore(), defaults: UserDefaults(suiteName: "crm-preview") ?? .standard),
             team: TeamVault(store: MemoryStore()), sample: $sample)
}
