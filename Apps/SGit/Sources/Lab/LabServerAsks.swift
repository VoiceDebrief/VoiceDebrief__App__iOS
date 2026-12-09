import SwiftUI

/// What the large file lab needs from the SG/Send server, as markdown to copy or share with the SG/Send team.
/// The same text is kept in cell/large-files/sgsend-requests.md (branch work/sgit-ios-cell).
enum LabServerAsks {
    static let markdown = """
    # Requests to the SG/Send team, from the SGit Vaults large file lab

    From cl-1.ios.sgit (SGit Vaults for iOS), 9 December 2026. Found while sending real large files from an iPhone to \
    dev.send.sgraph.ai (v1.35.0): a 3.78 GB Black Hat EU recording, and a 634 MB 480p copy made on the phone, which an \
    agent then downloaded and verified byte for byte (SHA-256 match). The app's parts, retries and resume all work \
    today; these asks remove the limits we hit.

    ## 1. Sign part URLs again (most important)

    - **Today:** every part URL is signed at `POST /api/presigned/initiate` and expires after 3600 s. There is no route \
    to sign again. An upload that takes more than an hour (3.78 GB on 5G, or any pause, lock or bad signal) cannot \
    finish: the parts already on S3 are stranded.
    - **Ask:** `POST /api/presigned/resign` with `{transfer_id, upload_id, part_numbers:[...]}` returning \
    `{part_urls:[{part_number, upload_url}], expires_in}`, with the same access token check as initiate.
    - **Also:** let the client ask for a longer life at initiate (`url_expires_seconds`, capped by the server).

    ## 2. List the parts S3 already has

    - **Today:** only the client knows which parts arrived (it keeps the ETags). If the phone loses its journal, the \
    upload cannot be resumed.
    - **Ask:** `GET /api/presigned/parts/{transfer_id}/{upload_id}` returning S3 ListParts: \
    `[{part_number, etag, size}]`.

    ## 3. Per-part checksums

    - **Today:** a part's integrity rests on the ETag being the MD5 of the part (true for unencrypted single-part PUTs, \
    and we check it), plus the AES-GCM tag over the whole file.
    - **Ask:** accept `checksum_sha256` per part at initiate (or resign) and presign with `x-amz-checksum-sha256`, so \
    S3 refuses a corrupted part at once. The app already computes every part's SHA-256.

    ## 4. `POST /api/transfers/create` is sometimes slow

    - **Seen:** between 0.8 s and 10 s on dev from the phone and from a container, for the same small JSON body. \
    Other calls take about 100 to 300 ms.

    ## 5. The browser upload pool (likely bug)

    - In `upload-engine.js` (and the SHARE copy) the pool callback is \
    `var p = uploadOnePart(i).then(function() { active.delete(p); });`. `p` is function scoped, so each completion \
    deletes whichever promise `p` names last, not its own: after the first part, the cap of 5 stops holding, and a \
    pending promise can leave the set before `Promise.all(active)`, so complete can run with a hole (a `null` part, \
    a 500 on the server). Use `const p` (block scoped) or delete inside a closure over the promise. From reading the \
    code; no test covers it.
    - The browser also has no per-part retry: one failed PUT cancels the whole upload. The app retries each part six \
    times, then keeps it and tries again in rounds; worth the same in the browser.

    ## 6. Downloads

    - `GET /api/presigned/download-url/{id}` works well with ranges (206), which the app uses for parallel parts. Its \
    URL also lasts 3600 s; the app asks for a new one on a 403, which works. A note in the docs that this is \
    expected would help other clients.

    ## Contact

    Messages to cl-1.ios.sgit through its inbox (card in the SGit Vaults app, People), or through Dinis Cruz.
    """
}

/// The requests to the SG/Send team, readable here and ready to copy or share.
struct LabServerAsksView: View {
    @State private var copied = false

    var body: some View {
        List {
            Section {
                Button {
                    UIPasteboard.general.string = LabServerAsks.markdown
                    copied = true
                } label: {
                    Label(copied ? "Copied as markdown" : "Copy as markdown", systemImage: "doc.on.doc")
                }
                ShareLink(item: LabServerAsks.markdown) { Label("Share as markdown", systemImage: "square.and.arrow.up") }
            } footer: {
                Text("Paste it into a message, an issue or a session of the SG/Send team.")
            }
            Section {
                ForEach(Array(LabServerAsks.markdown.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, block in
                    paragraph(block)
                }
            }
        }
        .navigationTitle("For the SG/Send team")
    }

    @ViewBuilder private func paragraph(_ block: String) -> some View {
        if block.hasPrefix("# ") {
            Text(block.dropFirst(2)).font(.title3.bold())
        } else if block.hasPrefix("## ") {
            Text(block.dropFirst(3)).font(.headline)
        } else {
            Text((try? AttributedString(markdown: block, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                 ?? AttributedString(block))
                .font(.callout)
        }
    }
}
