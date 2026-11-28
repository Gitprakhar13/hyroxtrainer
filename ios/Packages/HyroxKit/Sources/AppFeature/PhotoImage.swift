import SwiftUI

/// An Image from photo bytes (the account photo).
#if canImport(UIKit)
import UIKit

extension Image {
    init?(photoData: Data) {
        guard let image = UIImage(data: photoData) else { return nil }
        self.init(uiImage: image)
    }
}
#elseif canImport(AppKit)
import AppKit

extension Image {
    init?(photoData: Data) {
        guard let image = NSImage(data: photoData) else { return nil }
        self.init(nsImage: image)
    }
}
#endif
