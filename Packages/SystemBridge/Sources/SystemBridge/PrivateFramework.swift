// Darwin provides dlopen, dlsym and dlclose.
import Darwin

/// A private framework opened with `dlopen`, plus typed symbol lookup.
///
/// Private frameworks are never linked at build time: linking would make the whole app fail to
/// launch if Apple removed a symbol. Opening them at runtime lets each bridge detect a missing
/// symbol and report `.symbolMissing` instead.
///
/// The handle is only ever used from inside the owning bridge actor, so the type is deliberately
/// not `Sendable`.
public final class PrivateFramework {
    /// The absolute path the framework binary was opened from.
    public let path: String
    /// The handle returned by `dlopen`; never nil once initialized.
    private let handle: UnsafeMutableRawPointer

    /// Opens a framework binary, or returns nil when it isn't present.
    /// - Parameter path: Absolute path to the framework binary inside its `.framework` bundle.
    public init?(path: String) {
        // RTLD_LAZY resolves symbols on first use; RTLD_LOCAL keeps them out of the global namespace.
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else {
            // The framework doesn't exist on this macOS, so the bridge is unavailable.
            return nil
        }
        // Keep the path for diagnostics.
        self.path = path
        // Keep the handle for symbol lookups.
        self.handle = handle
    }

    /// Closes the framework handle when the bridge is released.
    deinit {
        // Balance the dlopen from init; the system keeps shared-cache frameworks loaded anyway.
        dlclose(handle)
    }

    /// Looks up a C function and casts it to the given `@convention(c)` function type.
    /// - Parameters:
    ///   - name: The exported symbol name, without a leading underscore.
    ///   - type: The C function type to cast to, e.g. `(@convention(c) () -> Int32).self`.
    /// - Returns: The function, or nil when the symbol isn't exported.
    public func function<Function>(named name: String, as type: Function.Type) -> Function? {
        // Ask the dynamic linker for the symbol's address.
        guard let pointer = dlsym(handle, name) else {
            // The symbol is missing on this macOS.
            return nil
        }
        // Reinterpret the raw address as the requested C function type.
        return unsafeBitCast(pointer, to: type)
    }
}
