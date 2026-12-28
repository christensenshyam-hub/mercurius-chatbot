import DesignSystem
import SwiftUI

extension Font.Design {
    /// Rounded at night and on the Mac, the system's own on white: what
    /// `BrandFont.rounded*` does, for type set at a scaled size.
    static let playful: Font.Design = BrandAppearance.look == .white ? .default : .rounded
}
