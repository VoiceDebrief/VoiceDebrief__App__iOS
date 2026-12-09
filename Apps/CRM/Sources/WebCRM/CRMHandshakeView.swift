import SGitPeople
import SwiftUI
import UIKit

/// Get a CRM vault by QR: show this device's key QR, then scan or paste the sealed QR the CRM's agent sends back.
/// By cl-2.crm.ios@dinis, 9 Dec 2026. Apache-2.0.
struct CRMHandshakeView: View {
    let team: TeamVault
    var handshake = CRMHandshake()
    @AppStorage("crm.myName") private var myName = ""
    @State private var me: PKIIdentity?
    @State private var pasted = ""
    @State private var scanning = false
    @State private var working = false
    @State private var result: String?
    @State private var problem: String?

    private var label: String {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let name = myName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "SGit CRM on an \(device)" : "\(name)'s \(device) (SGit CRM)"
    }

    var body: some View {
        List {
            Section {
                if let me, let text = try? CRMHandshake.keyQRText(me.bundle), let image = PeopleQR.image(text) {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
                        .frame(maxWidth: 300).frame(maxWidth: .infinity)
                    Text(me.bundle.signingFingerprint).font(.body.monospaced()).textSelection(.enabled)
                } else {
                    Button("Make this device's key") { make() }
                }
            } header: {
                Text("1. Your device's key")
            } footer: {
                Text("Send this QR picture to the CRM's agent. It holds only public keys: safe to show. The private halves are kept in this device's Keychain (this device only, in no backup); Face ID protection is still to come.")
            }
            Section {
                if QRScanner.canScan {
                    Button { scanning = true } label: { Label("Scan the agent's QR", systemImage: "qrcode.viewfinder") }
                }
                TextField("Or paste the sealed code", text: $pasted, axis: .vertical)
                    .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Open it") { open(pasted) }.disabled(pasted.isEmpty || me == nil || working)
            } header: {
                Text("2. The vault key, sealed to this device")
            } footer: {
                Text("It opens only if it was sealed to this device and signed by one of the CRM's agents. The vault key is kept in this device's Keychain.")
            }
            if let result { Section { Text(result) } }
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
        }
        .navigationTitle("Get a vault by QR")
        .task { if handshake.hasIdentity { make() } }
        .sheet(isPresented: $scanning) {
            QRScanner { text in scanning = false; open(text) }
        }
    }

    private func make() {
        do { me = try handshake.identity(label: label) } catch { problem = error.localizedDescription }
    }

    private func open(_ text: String) {
        guard let me else { return }
        working = true
        problem = nil
        Task {
            defer { working = false }
            do {
                let got = try await team.open(sealed: text, me: me)
                let agent = CRMTeamKeys.pinned.first { $0.signingFingerprint == got.from }?.agent ?? got.from
                result = "Vault \(team.vaultID ?? "") opened, handed over by \(agent)\(got.token == nil ? "" : ", with its access token")."
                pasted = ""
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
