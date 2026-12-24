// Foundation provides bundles.
import Foundation

extension Bundle {
    /// This module's texts in the language the app runs in (docs/adr/0013).
    static let texts = Languages.texts(for: .module)
}
