// CoreFoundation provides the dictionaries that describe a program.
import CoreFoundation
// KeeperInterface says who may ask.
import KeeperInterface
// Security checks signatures.
import Security
// XPC provides messages.
import XPC

/// Finds out who sent a message.
enum Caller {
    /// Looks at the program that sent a message, and only lets the released app through.
    ///
    /// macOS notes with every message which running program sent it, so a program can't claim to be another, not
    /// even by turning into it after sending. Neither its number nor its place on the disk counts. The connection has
    /// turned away everybody else already (`KeeperService.accept`); this looks once more, and at what a requirement
    /// can't say: the hardened runtime and the version.
    /// - Parameter message: The message.
    /// - Returns: The app's version, or nil for everybody else.
    static func version(of message: xpc_object_t) -> AppVersion? {
        // The program that sent it.
        var program: SecCode?
        // It may have ended meanwhile.
        guard SecCodeCreateWithXPCMessage(message, [], &program) == errSecSuccess, let program else { return nil }
        // What it has to be.
        guard let requirement = requirement(KeeperInterface.callers) else { return nil }
        // It's that, nobody has changed it, and the file on the disk is still the one that runs.
        guard SecCodeCheckValidity(program, [], requirement) == errSecSuccess else { return nil }
        // Its file.
        var file: SecStaticCode?
        // The one that was just checked.
        guard SecCodeCopyStaticCode(program, [], &file) == errSecSuccess, let file else { return nil }
        // What its signature says.
        var facts: CFDictionary?
        // Read.
        guard SecCodeCopySigningInformation(file, [], &facts) == errSecSuccess, let facts else { return nil }
        // The version.
        return version(in: facts)
    }

    /// Reads a requirement.
    /// - Parameter text: The requirement in Apple's language.
    /// - Returns: Nil when macOS doesn't understand it.
    static func requirement(_ text: String) -> SecRequirement? {
        // The result.
        var requirement: SecRequirement?
        // Compiled.
        return SecRequirementCreateWithString(KeychainShelf.words(text), [], &requirement) == errSecSuccess
            ? requirement : nil
    }

    /// The app's version, if it runs with the hardened runtime.
    /// - Parameter facts: What the signature says about the program.
    static func version(in facts: CFDictionary) -> AppVersion? {
        // How it was signed.
        guard let flags = value(kSecCodeInfoFlags, in: facts, CFNumberGetTypeID()) else { return nil }
        // As a number.
        var number: UInt32 = 0
        // Read.
        CFNumberGetValue(unsafeDowncast(flags, to: CFNumber.self), .sInt32Type, &number)
        // Without the hardened runtime other programs could get in.
        guard SecCodeSignatureFlags(rawValue: number).contains(.runtime) else { return nil }
        // Its Info.plist, which the signature covers.
        guard let info = value(kSecCodeInfoPList, in: facts, CFDictionaryGetTypeID()) else { return nil }
        // The version people see.
        let key = KeychainShelf.words("CFBundleShortVersionString")
        // Text.
        guard let version = value(key, in: unsafeDowncast(info, to: CFDictionary.self), CFStringGetTypeID()) else {
            return nil
        }
        // In a form we know.
        return AppVersion(text(unsafeDowncast(version, to: CFString.self)))
    }

    /// Looks something up.
    /// - Parameters:
    ///   - key: Its name.
    ///   - dictionary: Where.
    ///   - type: What it has to be.
    private static func value(_ key: CFString, in dictionary: CFDictionary, _ type: CFTypeID) -> CFTypeRef? {
        // There.
        guard let pointer = CFDictionaryGetValue(dictionary, Unmanaged.passUnretained(key).toOpaque()) else {
            return nil
        }
        // As an object.
        let value = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
        // Of the right kind.
        return CFGetTypeID(value) == type ? value : nil
    }

    /// Turns the Keychain's kind of text into ours.
    /// - Parameter words: The text.
    private static func text(_ words: CFString) -> String {
        // More than any version needs.
        var buffer = [CChar](repeating: 0, count: 64)
        // Longer texts don't fit, and nothing is no version.
        guard CFStringGetCString(words, &buffer, buffer.count, CFStringBuiltInEncodings.UTF8.rawValue) else {
            return ""
        }
        // Up to the zero at the end.
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
