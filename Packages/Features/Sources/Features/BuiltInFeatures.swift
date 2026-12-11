// NotchKit provides the Feature protocol and discovery.
import NotchKit

/// Every feature compiled into the app.
///
/// The umbrella target depends on each feature target, so their classes are linked into the same
/// image as this file. Discovery then scans that image for `Feature` conformers: no feature is
/// listed by hand anywhere (docs/adr/0001-feature-self-registration.md).
public enum BuiltInFeatures {
    /// The feature types found in the image this code was linked into, sorted by ID.
    @MainActor
    public static func all() -> [any Feature.Type] {
        // #dsohandle points into our own image: the app binary, or the test bundle under `swift test`.
        FeatureDiscovery.featureTypes(inImageContaining: #dsohandle)
    }
}
