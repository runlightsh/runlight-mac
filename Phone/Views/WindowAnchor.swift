import UIKit

extension UIApplication {
    /// The window the app is showing, for Safari's sign-in sheet to appear over.
    var keyWindowForSheet: UIWindow {
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? UIWindow()
    }
}
