import PhotosUI
import SwiftUI
import UIKit

/// A picture on its way: the picture, a line to go with it, who it is for, and Send. Opened by "Paste
/// screenshot" or "Choose picture" in the record screen's Import menu.
struct PictureSheet: View {
    let image: UIImage
    /// Nil until somebody is chosen: see `RecipientStore.pictureRecipient`.
    @State var recipient: Recipient?
    @State private var caption = ""
    @State private var sender = PictureSender()
    @State private var addingPerson = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.features) private var features

    /// Who it would go to now. Nobody, too, if Claude (developer) was chosen and then hidden from another window.
    private var chosen: Recipient? {
        recipient.flatMap { RecipientStore.shared.isBuiltIn($0) && !features.shows(.claude) ? nil : $0 }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let to = chosen {
                    Section {
                        SendRoute(from: MyLook.shared.subject(id: "me"), to: [AvatarSubject(recipient: to)], size: 44)
                            .padding(.vertical, DS.Space.xxs)
                    }
                }
                Section {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 360)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.Palette.hairline, lineWidth: 0.5))
                }
                Section("With it") {
                    TextField("A line about it (optional)", text: $caption, axis: .vertical)
                        .lineLimit(1...5)
                        .voiceInput($caption)
                }
                Section("Send to") {
                    // A chip for each person, the chosen one filled. A picture
                    // always goes to someone, so there is no "Just me" here and the chosen chip stays chosen.
                    ChipFlow(spacing: 8) {
                        ForEach(RecipientStore.shared.offered(features)) { person in
                            let selected = person.link == chosen?.link
                            Button { recipient = person } label: {
                                chipWords(person.name, systemImage: selected ? "checkmark" : "paperplane")
                                    .font(.body.weight(selected ? .semibold : .regular))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .frame(minHeight: 44)
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                                    .background(selected ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                        Button { addingPerson = true } label: {
                            chipWords(String(localized: "Add"), systemImage: "plus")
                                .font(.body)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .frame(minHeight: 44)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                                .accessibilityLabel("Add another person to send to")
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    // Who it goes to cannot change while it is on its way.
                    .disabled(busy)
                }
                Section { status }
            }
            .navigationTitle("Send a picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { send() }
                        .keyboardShortcut(.return, modifiers: .command)   // Cmd+Return sends (the owner)
                        .disabled(busy || chosen == nil)
                }
            }
            .sheet(isPresented: $addingPerson) { AddPersonSheet() }
            .onAppear { UsageLog.shared.action("picture.opened") }
            .onChange(of: sender.state) { _, state in
                if case .sent = state { Task { try? await Task.sleep(for: .seconds(2.5)); dismiss() } }
            }
        }
    }

    /// Not a `Label`: in a form's row a Label measured by `ChipFlow` comes out as a tall strip without its words.
    private func chipWords(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).accessibilityHidden(true)
            Text(title)
        }
    }

    private var busy: Bool {
        switch sender.state {
        case .sending, .retrying, .sent: return true
        default: return false
        }
    }

    private func send() {
        guard let to = chosen else { return }
        Task { await sender.send(image, caption: caption, to: to) }
    }

    @ViewBuilder private var status: some View {
        switch sender.state {
        case .idle:
            Text(chosen.map { "Encrypted to \($0.name)'s key and sent over their lane, like a voice note." }
                 ?? "Who is it for? Choose a person above, or press Add.")
                .font(.footnote).foregroundStyle(.secondary)
        case .sending(let done, let total):
            HStack { ProgressView(); Text("Sending, part \(done) of \(total)").font(.footnote) }
        case .retrying(let attempt, let of, let next):
            HStack {
                Image(systemName: "wifi.exclamationmark").foregroundStyle(DS.Palette.amber)
                Text("No connection. Trying again \(Text(next, style: .relative)) (try \(attempt) of \(of))").font(.footnote)
                Spacer()
                Button("Try now") { sender.tryNow() }.font(.footnote)
            }
        case .sent(let at):
            Label("Sent to \(recipient?.name ?? "them") at \(at.formatted(date: .omitted, time: .shortened))", systemImage: Icon.done)
                .font(.headline).foregroundStyle(DS.Palette.green)
        case .failed(let why):
            VStack(alignment: .leading, spacing: 8) {
                Label("Not sent: \(why)", systemImage: Icon.failed).font(.footnote).foregroundStyle(DS.Palette.red)
                Button("Send again") { send() }
                    .disabled(chosen == nil)
            }
        }
    }
}

/// One "Import" menu on the record screen: an audio file to transcribe, a screenshot from the clipboard, or a
/// picture from Photos (the design review, 9 December 2026: three buttons around the microphone became one).
/// A picture opens `PictureSheet`, as the two picture buttons did.
struct ImportMenu: View {
    let recipient: Recipient?
    /// False when there is no language to transcribe with: the audio file item is then off.
    var canImportAudio = true
    let chooseAudio: () -> Void
    @State private var picked: PickedImage?
    @State private var nothingToPaste = false
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @Environment(\.features) private var features

    struct PickedImage: Identifiable { let id = UUID(); let image: UIImage }

    var body: some View {
        Menu {
            Button("Choose an audio file", systemImage: "waveform") { chooseAudio() }
                .disabled(!canImportAudio)
            Button("Paste screenshot", systemImage: "doc.on.clipboard") {
                if let image = UIPasteboard.general.image {
                    picked = PickedImage(image: image)
                } else {
                    nothingToPaste = true
                }
            }
            Button("Choose picture", systemImage: "photo") { choosingPhoto = true }
        } label: {
            Label("Import", systemImage: "square.and.arrow.down")
                .labelStyle(.titleAndIcon)
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, chosen in
            guard let chosen else { return }
            Task {
                if let data = try? await chosen.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    picked = PickedImage(image: image)
                }
                photo = nil
            }
        }
        .alert("There is no picture on the clipboard", isPresented: $nothingToPaste) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Take a screenshot, tap its preview, then Copy (or Share, Copy), and paste here.")
        }
        .sheet(item: $picked) { item in
            PictureSheet(image: item.image, recipient: RecipientStore.shared.pictureRecipient(chosen: recipient, features))
        }
    }
}

/// Choose a picture from Photos (a screenshot, usually).
struct PhotoChooser: View {
    let onPicked: (UIImage) -> Void
    @State private var item: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            Label("Choose picture", systemImage: "photo")
        }
        .onChange(of: item) { _, chosen in
            guard let chosen else { return }
            Task {
                if let data = try? await chosen.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    onPicked(image)
                }
                item = nil
            }
        }
    }
}

/// A picture full screen: pinch or double tap to zoom, drag when zoomed, Done to close.
struct PicturePreview: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var settled: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .gesture(MagnifyGesture()
                    .onChanged { scale = max(1, settled * $0.magnification) }
                    .onEnded { _ in settled = scale; if scale == 1 { offset = .zero; dragStart = .zero } })
                .simultaneousGesture(DragGesture()
                    .onChanged { value in
                        guard scale > 1 else { return }
                        offset = CGSize(width: dragStart.width + value.translation.width,
                                        height: dragStart.height + value.translation.height)
                    }
                    .onEnded { _ in dragStart = offset })
                .onTapGesture(count: 2) {
                    withAnimation(.snappy) {
                        if scale > 1 { scale = 1; settled = 1; offset = .zero; dragStart = .zero }
                        else { scale = 2.5; settled = 2.5 }
                    }
                }
                .accessibilityLabel("The attached picture")
            Button("Done") { dismiss() }
                .font(.headline)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding()
        }
    }
}
