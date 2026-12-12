#if DEBUG
import Observation
import SGitVault
import SGitPeople
import SwiftUI
import UIKit

/// What a UI test asks the app to show (see `UITests/ScreensTests.swift`). Debug builds only: a build
/// for TestFlight does not contain this file's code.
enum LaunchOptions {
    static func value(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static var screen: String? { value("-SGScreen") }
    static var sampleSet: String { value("-SGSampleData") ?? "full" }
    /// "dark" or "large": how the screen is to look, beyond the default.
    static var look: String? { value("-SGLook") }
}

/// An invented vault for the pictures: real objects, made by the real engine, in temporary folders.
/// The Keychain is in memory and the "server" is a folder, so nothing leaves the simulator.
@MainActor
@Observable
final class SampleWorld {
    let shelf: VaultShelf
    let outbox: Outbox
    private(set) var vault: SavedVault?
    /// The vault that was never sent anywhere.
    private(set) var local: SavedVault?
    private(set) var ready = false

    init(accessKey: Bool = true) {
        let root = FileManager.default.temporaryDirectory.appending(path: "sample-\(UUID().uuidString)", directoryHint: .isDirectory)
        let store = MemoryStore()
        if accessKey { store.set("access-token", Data("sample".utf8)) }
        shelf = VaultShelf(store: store, transport: FolderVaultTransport(root: root.appending(path: "server")),
                           cacheRoot: root.appending(path: "cache"), localRoot: root.appending(path: "local"),
                           writesNeedAccessKey: true)
        outbox = Outbox(root: root.appending(path: "outbox"))
    }

    func prepare(set: String) async {
        defer { ready = true }
        guard set != "empty", set != "nokey" else { return }
        guard let made = await shelf.create(name: "Web Summit 2026") else { return }
        let folder = FileManager.default.temporaryDirectory.appending(path: "sample-files-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var first: [IncomingFile] = []
        let pictures: [(String, String, UIColor, UIColor)] = [
            ("IMG_0412.jpg", "stage", .systemIndigo, .systemPink),
            ("IMG_0413.jpg", "stage", .systemTeal, .systemBlue),
            ("IMG_0431.jpg", "stage", .systemOrange, .systemRed),
            ("IMG_0502.jpg", "booth", .systemGreen, .systemTeal),
            ("IMG_0503.jpg", "booth", .systemYellow, .systemOrange),
            ("IMG_0611.jpg", "team/dinner", .systemPurple, .systemIndigo),
            ("IMG_0612.jpg", "team/dinner", .systemBrown, .systemYellow),
            ("Group photo.jpg", "", .systemBlue, .systemMint),
        ]
        for (name, sub, a, b) in pictures {
            let url = folder.appending(path: UUID().uuidString)
            guard (try? Self.picture(name, a, b).write(to: url)) != nil else { continue }
            first.append(IncomingFile(url: url, name: name, subfolder: sub))
        }
        for (name, sub, bytes) in [("Keynote.mov", "stage", 380_000), ("Booth walkthrough.mp4", "booth", 910_000)] {
            let url = folder.appending(path: UUID().uuidString)
            guard (try? Data(count: bytes).write(to: url)) != nil else { continue }
            first.append(IncomingFile(url: url, name: name, subfolder: sub))
        }
        if let job = try? outbox.add(first, to: made, folder: "", existing: [], shelf: shelf) { await outbox.wait(for: job.id) }
        let notes = folder.appending(path: UUID().uuidString)
        try? Data("# Who took what\n\nStage: the keynote. Booth: both days.\n".utf8).write(to: notes)
        if let job = try? outbox.add([IncomingFile(url: notes, name: "README.md")], to: made, folder: "", existing: [], shelf: shelf) {
            await outbox.wait(for: job.id)
        }
        // A showcase kept in the vault itself, as a gallery would be. The links are plainly invented.
        let showcase = folder.appending(path: UUID().uuidString)
        try? Gallery.file([
            GalleryEntry(name: "What a vault costs to run", description: "A month of storage and requests, with the bill beside it.", topic: "Running it", link: "ro-sample-ledger-0001"),
            GalleryEntry(name: "Set one up in ten minutes", description: "The steps, with a screenshot of each.", topic: "Running it", link: "ro-sample-steps-0002"),
            GalleryEntry(name: "How the encryption works", description: "Keys, objects and commits, drawn.", topic: "How it works", link: "ro-sample-drawing-0003"),
            GalleryEntry(name: "Web Summit 2026: the team's photographs", description: "Three days in Lisbon.", topic: "Examples", link: "ro-sample-summit-0004"),
            GalleryEntry(name: "A newsroom in a vault", description: "Articles, sources and their history.", topic: "Examples", link: "ro-sample-newsroom-0005"),
        ]).write(to: showcase)
        if let job = try? outbox.add([IncomingFile(url: showcase, name: Gallery.fileName)], to: made, folder: "", existing: [], shelf: shelf) {
            await outbox.wait(for: job.id)
        }
        await shelf.sendToServer(made)
        local = await shelf.create(name: "Drafts, not shared")
        // Secrets for the pictures: plainly invented values, in a vault of their own and one in the team's vault.
        if let home = await shelf.makeSecretsHome() {
            for (kind, name, values) in Self.sampleSecrets {
                var entry = SecretEntry.new(kind)
                entry.name = name
                for (index, value) in values.enumerated() where index < entry.fields.count { entry.fields[index].value = value }
                try? await shelf.save(entry, in: shelf.current(home), isNew: true)
            }
        }
        if let team = shelf.vaults.first(where: { $0.id == made.id }) {
            var entry = SecretEntry.new(.wifi)
            entry.name = "Booth Wi-Fi"
            entry.fields[0].value = "Summit-Booth-12"
            entry.fields[1].value = "sample-not-a-real-password"
            try? await shelf.save(entry, in: team, isNew: true)
        }
        vault = shelf.current(made)
        if set == "adding", let vault {
            // Three files taken in and kept, not yet sent: what a person sees between choosing and arriving.
            var held: [IncomingFile] = []
            for (name, bytes) in [("IMG_0701.jpg", 2_400_000), ("IMG_0702.jpg", 3_100_000), ("Closing talk.mov", 48_000_000)] {
                let url = folder.appending(path: UUID().uuidString)
                guard (try? Data(count: bytes).write(to: url)) != nil else { continue }
                held.append(IncomingFile(url: url, name: name))
            }
            _ = try? outbox.add(held, to: vault, folder: "stage", existing: [], shelf: shelf, starting: false)
        }
        if set == "refused", let vault {
            // A teammate who was sent the vault key and has no access key: the app's own refusal (issue 110).
            shelf.setToken("")
            let url = folder.appending(path: UUID().uuidString)
            if (try? Data(count: 2_400_000).write(to: url)) != nil,
               let job = try? outbox.add([IncomingFile(url: url, name: "IMG_0701.jpg")], to: vault, folder: "stage",
                                         existing: [], shelf: shelf) {
                await outbox.wait(for: job.id)
            }
        }
        if let vault { _ = try? await shelf.load(vault) }
        await shelf.refreshGallery()
    }

    static let sampleSecrets: [(SecretKindOfEntry, String, [String])] = [
        (.wifi, "Office Wi-Fi", ["SGit-Office", "sample-wifi-password"]),
        (.device, "Meeting-room iPad", ["iPad Air, meeting room", "Everyone", "sample-000000"]),
        (.device, "Booth laptop", ["MacBook Air, booth", "Ana and Ben", "sample-passcode"]),
        (.login, "Conference portal", ["portal.example.com", "team@example.com", "sample-password"]),
        (.accessKey, "Vault server", ["dev.send.sgraph.ai", "sample-access-key"]),
    ]

    /// A picture that is plainly a sample: two colours and its own name.
    static func picture(_ name: String, _ a: UIColor, _ b: UIColor) -> Data {
        let size = CGSize(width: 1200, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colours = [a.cgColor, b.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: nil) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let text = "Sample · \(name)" as NSString
            text.draw(at: CGPoint(x: 40, y: 700), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 44),
                                                                  .foregroundColor: UIColor.white])
        }
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }
}

/// One screen, opened directly on the sample vault.
struct ScreenshotRoot: View {
    let screen: String
    @State private var world = SampleWorld(accessKey: LaunchOptions.sampleSet != "nokey")

    var body: some View {
        Group {
            if world.ready {
                shown
                    .preferredColorScheme(LaunchOptions.look == "dark" ? .dark : nil)
                    .dynamicTypeSize(LaunchOptions.look == "large" ? .accessibility3 : .large)
                    .overlay(alignment: .topLeading) {
                        Text("·").font(.system(size: 1)).opacity(0.02)
                            .accessibilityIdentifier("sg.screen.\(screen)")
                    }
            } else {
                ProgressView("Making the sample vault")
            }
        }
        .task {
            // The list or the grid is a stored preference: set it before the screen is made.
            UserDefaults.standard.set(screen == "vault.list", forKey: "browse.asList")
            await world.prepare(set: LaunchOptions.sampleSet)
        }
    }

    @ViewBuilder private var shown: some View {
        let shelf = world.shelf
        let outbox = world.outbox
        let files = world.vault.flatMap { shelf.contents[$0.id]?.files } ?? []
        switch (screen, world.vault) {
        case ("vaults", _):
            RootView(shelf: shelf, outbox: outbox, people: .sample(.full))
        case ("create", _):
            CreateVaultSheet(shelf: shelf)
        case ("add", _):
            AddVaultSheet(shelf: shelf)
        case ("vault", let vault?):
            NavigationStack { VaultView(shelf: shelf, outbox: outbox, vault: vault, folder: "") }
        case ("vault.folder", let vault?):
            NavigationStack { VaultView(shelf: shelf, outbox: outbox, vault: vault, folder: "stage") }
        case ("vault.list", let vault?):
            NavigationStack { VaultView(shelf: shelf, outbox: outbox, vault: vault, folder: "booth") }
        case ("file", let vault?):
            if let file = files.first(where: { $0.path == "stage/IMG_0412.jpg" }) {
                NavigationStack { FileView(shelf: shelf, vault: vault, file: file) }
            }
        case ("vault.local", _):
            if let local = world.local {
                NavigationStack { VaultView(shelf: shelf, outbox: outbox, vault: local, folder: "") }
            }
        case ("vault.adding", let vault?):
            NavigationStack { VaultView(shelf: shelf, outbox: outbox, vault: vault, folder: "stage") }
        case ("share.key", let vault?):
            NavigationStack { ShareVaultView(shelf: shelf, vault: vault, showingKey: true) }
        case ("secrets", _):
            NavigationStack { SecretsView(shelf: shelf, people: .sample(.full)) }
        case ("secret", _):
            if let home = shelf.secretsHome {
                SampleSecret(shelf: shelf, vault: home)
            }
        case ("guide", _):
            NavigationStack {
                GuideHome(ideas: IdeaBook.bundled(), history: VersionHistory.bundled(), guides: GuideBook.bundled(),
                          current: AppInfo.shortVersion(), lastSeen: "")
            }
        case ("people-empty", _):
            NavigationStack { PeopleHome(model: .sample(.empty)) }
        case ("people-home", _):
            NavigationStack { PeopleHome(model: .sample(.full)) }
        case ("people-you", _):
            let model = PeopleModel.sample(.full)
            if let hub = model.hub { NavigationStack { YouView(model: model, hub: hub) } }
        case ("people-contacts", _):
            if let hub = PeopleModel.sample(.full).hub { NavigationStack { ContactsView(hub: hub) } }
        case ("people-inbox", _):
            if let hub = PeopleModel.sample(.full).hub { NavigationStack { InboxView(hub: hub) } }
        case ("trust-map", _):
            NavigationStack { TrustMapView(shelf: shelf, people: .sample(.full)) }
        case ("share-with-people", _):
            if let hub = PeopleModel.sample(.full).hub {
                NavigationStack { ShareWithPeopleView(shelf: shelf, hub: hub, vault: nil) }
            }
        case ("keys-and-access", _):
            if let hub = PeopleModel.sample(.full).hub { NavigationStack { KeysAndAccessView(hub: hub) } }
        case ("photo-gallery", let vault?):
            PhotoGalleryView(shelf: shelf, vault: vault)
        case ("move", let vault?):
            NavigationStack {
                MoveSheet(shelf: shelf, vault: vault, files: files.filter { $0.path.hasPrefix("stage/") }.prefix(2).map { $0 },
                          folders: []) {}
            }
        case ("questions", _):
            NavigationStack { QuestionsView() }
        case ("share", let vault?):
            NavigationStack { ShareVaultView(shelf: shelf, vault: vault) }
        case ("history", let vault?):
            NavigationStack { HistoryView(shelf: shelf, vault: vault) }
        case ("commit", let vault?):
            if let commit = shelf.contents[vault.id]?.history.dropFirst().first {
                NavigationStack { CommitView(shelf: shelf, vault: vault, commit: commit) }
            }
        case ("gallery", _):
            NavigationStack { GalleryView(shelf: shelf) }
        case ("settings", _):
            NavigationStack { SettingsView(shelf: shelf) }
        case ("signins", _):
            SampleSignIns(set: LaunchOptions.sampleSet)
        case ("lab.dashboard", _):
            LabFakeDashboardScreen()
        case ("lab.homerow", _):
            LabFakeHomeRowScreen()
        case ("lab.grid", _):
            LabFakeGridScreen()
        default:
            Text("No screen called \(screen)")
        }
    }
}

/// Sign-ins in three states: the stand-in waiting for a code with three roles held ("full"), the stand-in signed in
/// with nothing held ("signedin"), and what a release build shows ("notsetup"). The stand-in runs the real device
/// flow over typed events; nothing here talks to GitHub or AWS.
private struct SampleSignIns: View {
    let set: String
    @State private var setup: SignInsSetup?

    var body: some View {
        NavigationStack {
            if let setup { SignInsView(setup: setup) } else { ProgressView() }
        }
        .task {
            switch set {
            case "notsetup":
                setup = .notSetUp
            case "signedin":
                let github = SignInsStandIn.github(.approvesAtOnce, sleep: { _ in })
                try? await github.signIn()
                setup = .standIn(github: github, wallet: AWSWallet())
            default:
                let github = SignInsStandIn.github(.neverAnswered)
                let start = Date()
                setup = .standIn(github: github, wallet: SignInsStandIn.wallet(start: start, clock: { start }))
                Task { try? await github.signIn() }
            }
        }
    }
}

/// One secret of the sample, opened as a person would see it before Face ID.
private struct SampleSecret: View {
    let shelf: VaultShelf
    let vault: SavedVault
    @State private var entry: SecretEntry?

    var body: some View {
        NavigationStack {
            if let entry {
                SecretView(shelf: shelf, vault: vault, entry: entry) {}
            } else {
                ProgressView()
            }
        }
        .task { entry = try? await shelf.secrets(in: vault).first { $0.name == "Office Wi-Fi" } }
    }
}
#endif
