import UIKit
import UniformTypeIdentifiers

/// Copying something that lets its holder in, such as a new token, recovery codes, or an invite link: kept to this
/// phone, so Universal Clipboard doesn't hand it to every nearby device, and gone from the clipboard after a while.
enum Clipboard {
    static func copySecret(_ text: String, for minutes: Double = 5) {
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: options(minutes))
    }

    static func copySecret(_ url: URL, for minutes: Double = 10) {
        UIPasteboard.general.setItems([[UTType.url.identifier: url, UTType.utf8PlainText.identifier: url.absoluteString]], options: options(minutes))
    }

    private static func options(_ minutes: Double) -> [UIPasteboard.OptionsKey: Any] {
        [.localOnly: true, .expirationDate: Date().addingTimeInterval(minutes * 60)]
    }
}
