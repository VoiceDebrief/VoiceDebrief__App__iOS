import UIKit

/// Whether anything is over a page: a sheet, a question, a file picker or a full screen cover.
@MainActor
enum Presented {
    static var anything: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .contains { $0.rootViewController?.presentedViewController != nil }
    }
}
