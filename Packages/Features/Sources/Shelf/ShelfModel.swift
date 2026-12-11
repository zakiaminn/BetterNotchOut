// AppKit provides NSImage.
import AppKit
// Observation provides @Observable.
import Observation

/// What the shelf views ask the feature to do.
@MainActor
protocol ShelfModelDelegate: AnyObject {
    /// Opens the file picker to add files (click-to-browse).
    func browse()
    /// Opens a file with its default app.
    /// - Parameter item: The item.
    func open(_ item: ShelfItem)
    /// Shows the copy in Finder.
    /// - Parameter item: The item.
    func reveal(_ item: ShelfItem)
    /// Removes items and their copies.
    /// - Parameter ids: The items.
    func remove(_ ids: Set<UUID>)
    /// Removes everything (copies only).
    func clear()
    /// Sends items with AirDrop.
    /// - Parameter ids: The items.
    func airDrop(_ ids: Set<UUID>)
    /// Converts images.
    /// - Parameters:
    ///   - ids: The items.
    ///   - format: The new format.
    func convert(_ ids: Set<UUID>, to format: ImageFormat)
    /// Compresses images to the target size.
    /// - Parameter ids: The items.
    func compress(_ ids: Set<UUID>)
    /// Zips items into one archive.
    /// - Parameter ids: The items.
    func zip(_ ids: Set<UUID>)
    /// Unzips an archive.
    /// - Parameter item: The archive.
    func unzip(_ item: ShelfItem)
    /// Merges PDFs in shelf order.
    /// - Parameter ids: The PDFs.
    func mergePDFs(_ ids: Set<UUID>)
    /// Turns a video into a GIF.
    /// - Parameter item: The video.
    func makeGIF(_ item: ShelfItem)
    /// A drag out of the shelf ended.
    /// - Parameters:
    ///   - ids: The dragged items.
    ///   - dropped: Whether something accepted the drop.
    func dragEnded(_ ids: Set<UUID>, dropped: Bool)
    /// Answers a LocalSend request.
    /// - Parameter accept: The answer.
    func answerOffer(_ accept: Bool)
    /// The tab appeared (loads the shelf the first time).
    func appeared()
    /// The file URL of an item's copy.
    /// - Parameter item: The item.
    func url(for item: ShelfItem) -> URL
}

/// What the shelf tab shows.
@MainActor
@Observable
final class ShelfModel {
    /// The items, oldest first.
    var items: [ShelfItem] = []
    /// The selected items.
    var selection: Set<UUID> = []
    /// What a running tool is doing, for a spinner.
    var busy: String?
    /// A short message, cleared after a moment.
    var message: String?
    /// A LocalSend request waiting for an answer.
    var offer: LocalSendOffer?
    /// Who runs the actions.
    weak var delegate: (any ShelfModelDelegate)?

    /// The selected items in shelf order, or the given one when it isn't selected.
    /// - Parameter item: The item the action started on.
    func targets(for item: ShelfItem) -> [ShelfItem] {
        // The item is part of the selection: act on all selected.
        if selection.contains(item.id) {
            // In shelf order.
            return items.filter { selection.contains($0.id) }
        }
        // Just this one.
        return [item]
    }

    /// Clicks select: plain click selects one, ⌘-click toggles, ⇧-click extends.
    /// - Parameters:
    ///   - item: The clicked item.
    ///   - command: ⌘ held.
    ///   - shift: ⇧ held.
    func click(_ item: ShelfItem, command: Bool, shift: Bool) {
        // Toggle.
        if command {
            // In or out.
            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
        } else if shift, let anchor = items.firstIndex(where: { selection.contains($0.id) }),
            let index = items.firstIndex(of: item)
        {
            // From the first selected to this one.
            let range = min(anchor, index)...max(anchor, index)
            // Select the run.
            selection = Set(items[range].map(\.id))
        } else {
            // Just this one.
            selection = [item.id]
        }
    }
}
