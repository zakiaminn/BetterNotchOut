// Foundation provides URL.
import Foundation
// SwiftUI provides DropDelegate.
import SwiftUI

/// Where files dragged onto the island go (FILE-01): the island opens on `tabID` while files are
/// dragged over it, and dropped files are handed to `accept`.
public struct IslandFileDropTarget: Sendable {
    /// The tab to open while files hover over the island.
    public let tabID: String
    /// Receives dropped file URLs on the main actor.
    public let accept: @MainActor ([URL]) -> Void

    /// Creates a target.
    /// - Parameters:
    ///   - tabID: The tab to open while dragging.
    ///   - accept: Receives the dropped files.
    public init(tabID: String, accept: @escaping @MainActor ([URL]) -> Void) {
        // Store the tab.
        self.tabID = tabID
        // Store the handler.
        self.accept = accept
    }
}

extension ActivityCenter {
    /// Asks the displays to open the island on a tab; ignored when no display is listening (tests).
    /// - Parameter tabID: The tab.
    public func requestOpenTab(_ tabID: String) {
        // Forward.
        openTabHandler?(tabID)
    }

    /// Asks the displays to give the open island the keyboard (the palette opens ready to type).
    public func requestTyping() {
        // Forward to the app's handler, when there is one.
        typingHandler?()
    }

    /// Asks the displays to close the island under the pointer (after pasting from it).
    public func requestCloseIsland() {
        // Forward.
        closeIslandHandler?()
    }

    /// Installs the file drop target, replacing any other.
    /// - Parameter target: The target.
    public func setFileDropTarget(_ target: IslandFileDropTarget) {
        // Replace.
        fileDropTarget = target
    }

    /// Removes the file drop target if it still belongs to `tabID`.
    /// - Parameter tabID: The owner's tab.
    public func removeFileDropTarget(tabID: String) {
        // Only the owner's.
        if fileDropTarget?.tabID == tabID { fileDropTarget = nil }
    }
}

/// Takes files dragged onto the island (FILE-01): opens the drop target's tab while they hover and
/// hands them over on drop. Drop zones inside a tab (converters, the shelf grid) take precedence,
/// since SwiftUI asks the innermost drop target first.
@MainActor
struct IslandFileDropDelegate: DropDelegate {
    /// The island being dragged over.
    let island: IslandController
    /// Where the drop target lives.
    let activities: ActivityCenter

    /// Accepts file drags only while some feature takes files.
    /// - Parameter info: The drag.
    func validateDrop(info: DropInfo) -> Bool {
        // A target and at least one file.
        activities.fileDropTarget != nil && info.hasItemsConforming(to: [.fileURL])
    }

    /// Opens the target's tab as soon as files arrive over the island.
    /// - Parameter info: The drag.
    func dropEntered(info: DropInfo) {
        // Only for valid drags.
        guard let target = activities.fileDropTarget, info.hasItemsConforming(to: [.fileURL]) else { return }
        // Open there.
        island.showTab(target.tabID)
    }

    /// Shows a copy cursor.
    /// - Parameter info: The drag.
    func dropUpdated(info: DropInfo) -> DropProposal? {
        // Files are copied, never moved.
        DropProposal(operation: .copy)
    }

    /// Hands the dropped files to the target as each one loads.
    /// - Parameter info: The drop.
    func performDrop(info: DropInfo) -> Bool {
        // Nobody takes files.
        guard let target = activities.fileDropTarget else { return false }
        // The file providers.
        let providers = info.itemProviders(for: [.fileURL])
        // Load each.
        for provider in providers {
            // Files arrive as URLs.
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                // Skip failures.
                guard let url, url.isFileURL else { return }
                // Back to the main actor.
                Task { @MainActor in
                    // Hand it over.
                    target.accept([url])
                }
            }
        }
        // Accepted.
        return !providers.isEmpty
    }
}
