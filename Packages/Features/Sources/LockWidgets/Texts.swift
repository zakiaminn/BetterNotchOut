// Foundation provides bundles.
import Foundation
// NotchKit knows the language the app runs in.
import NotchKit

extension Bundle {
    /// This module's texts in the language the app runs in (docs/adr/0013).
    static let texts = Languages.texts(for: .module)
}
