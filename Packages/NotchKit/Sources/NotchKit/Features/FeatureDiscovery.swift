// Darwin provides dladdr and free.
import Darwin
// ObjectiveC provides the runtime's class-list functions.
import ObjectiveC

/// Finds every `Feature` class compiled into the app, so features register themselves.
///
/// Each feature lives in its own file (and usually its own target) in the Features package. No
/// shared list names them: at launch we ask the Objective-C runtime for the classes in our own
/// binary image (Swift classes are registered with it on Apple platforms) and keep the ones that
/// conform to `Feature`. Parallel branches adding features therefore never touch the same file.
///
/// Cost: one pass over the classes of our own image (a few hundred), well under a millisecond.
/// See docs/adr/0001-feature-self-registration.md.
public enum FeatureDiscovery {
    /// Returns every `Feature` type in the image that contains `address`, sorted by ID.
    ///
    /// Pass `#dsohandle` from the module that links the features, so the scan covers the binary
    /// they were linked into (the app, its debug dylib, or a test bundle).
    /// - Parameter address: Any address inside the image to scan.
    @MainActor
    public static func featureTypes(inImageContaining address: UnsafeRawPointer) -> [any Feature.Type] {
        // Find which loaded image contains the address.
        var info = Dl_info()
        // dladdr fills `info` and returns non-zero on success.
        guard dladdr(address, &info) != 0, let imagePath = info.dli_fname else {
            // Without an image path there's nothing to scan.
            Log.features.fault("feature discovery could not locate its image")
            // No features rather than a crash.
            return []
        }
        // How many class names the runtime returns.
        var count: UInt32 = 0
        // Ask the runtime for the names of every class defined in that image.
        guard let names = objc_copyClassNamesForImage(imagePath, &count) else {
            // An image with no classes has no features.
            return []
        }
        // The runtime allocated the array; we must free it.
        defer { free(names) }
        // Features found so far, keyed by ID to catch duplicates.
        var found: [FeatureID: any Feature.Type] = [:]
        // Look at each class.
        for index in 0..<Int(count) {
            // Resolve the name to the class object.
            guard let anyClass = objc_getClass(names[index]) as? AnyClass else { continue }
            // Keep only classes conforming to Feature.
            guard let featureType = anyClass as? any Feature.Type else { continue }
            // The feature's stable key.
            let id = featureType.id
            // Two features with one ID would share settings; keep the first and complain loudly.
            if let existing = found[id] {
                // Log both class names so the clash is easy to find.
                Log.features.fault(
                    "duplicate feature id \(id.rawValue, privacy: .public): \(String(describing: existing), privacy: .public) and \(String(describing: featureType), privacy: .public)"
                )
                // Skip the second one.
                continue
            }
            // Record the feature.
            found[id] = featureType
        }
        // Stable order: by ID.
        return found.keys.sorted().compactMap { found[$0] }
    }
}
