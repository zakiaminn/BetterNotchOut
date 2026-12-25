// AppKit provides NSEvent, which the values are compared with (on the main thread).
import AppKit
// CoreGraphics provides CGEvent.
import CoreGraphics
// Foundation provides Thread and regular expressions.
import Foundation
// ObjectiveC lets the test look over NSEvent's shoulder.
import ObjectiveC
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides a lock.
import os

// The module under test.
@testable import NotchKit

/// Notes on which threads `NSEvent`s are made from `CGEvent`s, in the whole test program.
///
/// The crash itself (issue 90) needs an app that's the active one, which a test can't be. What leads to it is
/// the same everywhere: `+[NSEvent eventWithCGEvent:]` called away from the main thread.
private enum EventMaker {
    /// The threads that did it, without the main one.
    private static let threads = OSAllocatedUnfairLock<Set<UInt64>>(initialState: [])

    /// Puts a note-taker in front of the real method, once. It stays there and changes nothing else.
    private static let watch: Bool = {
        // The method.
        let selector = NSSelectorFromString("eventWithCGEvent:")
        // It has to be there, or this watches nothing.
        guard let method = class_getClassMethod(NSEvent.self, selector) else { return false }
        // What it looks like in C.
        typealias Make = @convention(c) (AnyObject, Selector, CGEvent) -> Unmanaged<AnyObject>?
        // The real one.
        let original = unsafeBitCast(method_getImplementation(method), to: Make.self)
        // The note-taker.
        let noting: @convention(block) (AnyObject, CGEvent) -> Unmanaged<AnyObject>? = { target, event in
            // Only other threads matter.
            if !Thread.isMainThread { _ = threads.withLock { $0.insert(current()) } }
            // Then as always.
            return original(target, selector, event)
        }
        // In place.
        method_setImplementation(method, imp_implementationWithBlock(noting))
        // Watching.
        return true
    }()

    /// The number of the thread this runs on.
    static func current() -> UInt64 {
        // The answer goes here.
        var number: UInt64 = 0
        // Asked for.
        pthread_threadid_np(nil, &number)
        // That one.
        return number
    }

    /// Does something on a new thread, like the one the event tap has.
    /// - Parameter work: What to do.
    /// - Returns: Its answer, and whether an `NSEvent` was made there.
    static func offMain<Answer: Sendable>(
        _ work: @escaping @Sendable () -> Answer
    ) async -> (answer: Answer, madeEvent: Bool) {
        // From now on at the latest.
        #expect(watch)
        // When the thread is done.
        return await withCheckedContinuation { done in
            // Its own thread, not one of a pool that others use too.
            let thread = Thread {
                // Really another one.
                precondition(!Thread.isMainThread)
                // The work.
                let answer = work()
                // Whether this thread was noted.
                done.resume(returning: (answer, threads.withLock { $0.contains(current()) }))
            }
            // Like the tap's.
            thread.qualityOfService = .userInteractive
            // Go.
            thread.start()
        }
    }
}

/// How a special key can arrive.
struct KeyMoment: Sendable, CustomTestStringConvertible {
    /// Its name.
    let testDescription: String
    /// What the low half of the data word says.
    let state: Int
    /// Whether it's down.
    let isDown: Bool
    /// Whether it's held.
    let isRepeat: Bool

    /// Pressed, held and released.
    static let all = [
        KeyMoment(testDescription: "pressed", state: 0xA00, isDown: true, isRepeat: false),
        KeyMoment(testDescription: "held", state: 0xA01, isDown: true, isRepeat: true),
        KeyMoment(testDescription: "released", state: 0xB00, isDown: false, isRepeat: false),
    ]
}

/// Reading special keys without `NSEvent`: the same values, on any thread. No event is ever posted.
@Suite("System event words")
struct SystemEventWordsTests {
    /// Caps Lock's number (NX_KEYTYPE_CAPS_LOCK).
    static let capsLock = 4

    /// The event macOS sends for a special key, made by AppKit.
    /// - Parameters:
    ///   - key: The key's number.
    ///   - state: What the low half of the data word says.
    ///   - flags: The modifiers held.
    ///   - subtype: The kind of system-defined event.
    @MainActor static func event(
        key: Int, state: Int, flags: NSEvent.ModifierFlags = [], subtype: Int = SystemKeyPress.auxiliaryKeySubtype
    ) throws -> CGEvent {
        // As AppKit builds it.
        let event = NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            subtype: Int16(subtype), data1: (key << 16) | state, data2: -1)
        // For the tap.
        return try #require(event?.cgEvent)
    }

    /// The same event after a trip as bytes, the way events go from one program to another.
    /// - Parameter event: The event.
    static func sent(_ event: CGEvent) throws -> CGEvent {
        // There and back.
        try #require(CGEvent(withDataAllocator: nil, data: event.data))
    }

    /// Caps Lock's event is taken apart on another thread without an `NSEvent`, which would end the app.
    @MainActor @Test(arguments: KeyMoment.all)
    func capsLockOffTheMainThread(_ moment: KeyMoment) async throws {
        // What the tap gets when Caps Lock is pressed.
        nonisolated(unsafe) let event = try Self.event(key: Self.capsLock, state: moment.state)
        // Like the tap's callback, on a thread of its own.
        let (copy, madeEvent) = await EventMaker.offMain { TapEvent(event, type: event.type) }
        // AppKit wasn't asked.
        #expect(!madeEvent)
        // The right values.
        #expect(copy.subtype == 8 && copy.data1 == (Self.capsLock << 16) | moment.state)
        // None of the keys features handle, so it goes on to macOS.
        #expect(SystemKeyPress(copy) == nil)
    }

    /// The whole way of a key through the tap's thread, down to a feature that takes the volume keys.
    @MainActor @Test func dispatchedOffTheMainThread() async throws {
        // Hands events to features.
        let dispatcher = TapDispatcher()
        // One that takes every key it knows, like the HUDs.
        dispatcher.add(
            UUID(), .init(mask: .systemDefined, mode: .filter) { SystemKeyPress($0) == nil ? .pass : .swallow })
        // Caps Lock.
        nonisolated(unsafe) let caps = try Self.event(key: Self.capsLock, state: 0xA00)
        // Volume up.
        nonisolated(unsafe) let volume = try Self.event(key: SystemKeyPress.Key.volumeUp.rawValue, state: 0xA00)
        // Both, one after the other.
        let (answers, madeEvent) = await EventMaker.offMain {
            // What happens to each.
            [caps, volume].map { dispatcher.dispatch(TapEvent($0, type: $0.type)) }
        }
        // Caps Lock goes on to macOS, and the volume key doesn't, so its popup stays away.
        #expect(answers == [.pass, .swallow] && !madeEvent)
    }

    /// Every key features handle arrives as before: which one, down or up, held, and with which modifiers.
    @MainActor @Test(arguments: SystemKeyPress.Key.allCases, KeyMoment.all)
    func everyKey(_ key: SystemKeyPress.Key, _ moment: KeyMoment) async throws {
        // Alone, and with Shift and Option for fine steps.
        for flags in [NSEvent.ModifierFlags(), [.shift, .option]] {
            // The event as it arrives.
            nonisolated(unsafe) let event = try Self.sent(
                Self.event(key: key.rawValue, state: moment.state, flags: flags))
            // Read on another thread.
            let (press, madeEvent) = await EventMaker.offMain { SystemKeyPress(TapEvent(event, type: event.type)) }
            // Without AppKit.
            #expect(!madeEvent)
            // A key at all.
            let found = try #require(press)
            // That one, at that moment.
            #expect(found.key == key && found.isDown == moment.isDown && found.isRepeat == moment.isRepeat)
            // Fine steps only with both modifiers.
            #expect(found.wantsFineSteps == !flags.isEmpty)
        }
    }

    /// For every special key there is (volume, brightness, media, Caps Lock, Eject…), the two values are the ones
    /// `NSEvent` has.
    @MainActor @Test(arguments: KeyMoment.all)
    func sameAsNSEvent(_ moment: KeyMoment) throws {
        // The numbers in IOKit's list go up to 24; some more don't hurt.
        for key in 0..<32 {
            // The event, and the event after a trip as bytes.
            let event = try Self.event(key: key, state: moment.state)
            // Both.
            for event in [event, try Self.sent(event)] {
                // What AppKit says, on the main thread.
                let expected = try #require(NSEvent(cgEvent: event))
                // What we say.
                let words = try #require(SystemEventWords(event))
                // The same kind.
                #expect(words.subtype == Int(expected.subtype.rawValue))
                // The same key and state.
                #expect(words.data1 == expected.data1)
                // And what was put in.
                #expect(words == SystemEventWords(subtype: 8, data1: (key << 16) | moment.state))
            }
        }
    }

    /// Other kinds of system-defined events are no keys, and only their kind is read. Every click sends one, and
    /// for two of them (6 and 9) macOS would end this program if it were asked for the data.
    @MainActor @Test func otherKinds() async throws {
        // Every kind near the special keys' 8.
        for subtype in 0..<32 where subtype != SystemKeyPress.auxiliaryKeySubtype {
            // With data that would be volume up.
            nonisolated(unsafe) let event = try Self.event(key: 0, state: 0xA00, subtype: subtype)
            // Taken apart like in the tap.
            let (copy, madeEvent) = await EventMaker.offMain { TapEvent(event, type: event.type) }
            // The kind that was put in, without its data and without AppKit.
            #expect(copy.subtype == subtype && copy.data1 == 0 && !madeEvent)
            // Not a key.
            #expect(SystemKeyPress(copy) == nil)
        }
    }

    /// Events that aren't system-defined have no such values.
    @Test func otherEvents() throws {
        // An empty event.
        let event = try #require(CGEvent(source: nil))
        // Keys, the pointer and the wheel.
        for type in [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .mouseMoved, .scrollWheel] {
            // As that.
            event.type = type
            // Nothing to read.
            #expect(SystemEventWords(event) == nil)
        }
    }

    /// If macOS ever moves the values, they read as 0 or as nonsense. Then no key may come out: an empty word
    /// would otherwise look like volume up, and the key would be gone.
    @Test func movedValuesAreNoKey() {
        // Nothing where the key was.
        #expect(SystemKeyPress(subtype: 8, data1: 0) == nil)
        // Nothing where the kind was.
        #expect(SystemKeyPress(subtype: 0, data1: 0xA00) == nil)
        // Neither pressed nor released.
        for state in 0..<0x100 where state != 0xA && state != 0xB {
            // For no key.
            #expect(
                SystemKeyPress.Key.allCases.allSatisfy {
                    // Its number with that state.
                    SystemKeyPress(subtype: 8, data1: ($0.rawValue << 16) | (state << 8)) == nil
                })
        }
    }

    /// The files that may make an `NSEvent` from a `CGEvent`, with the reason. **Think twice before adding one**:
    /// away from the main thread it ends the app when Caps Lock is pressed. `SystemEventWords` reads special keys.
    static let eventMakers: [String: String] = [:]

    /// The files that may use HIToolbox, whose keyboard functions insist on the main thread, with the reason.
    static let carbonUsers = [
        "Keystrokes/KeyNames.swift": "Looks up what a key types, on the main actor.",
        "TypingSounds/TypingSoundGate.swift": "Asks whether a password field has the keyboard, on the main actor.",
    ]

    /// The source files that contain a pattern.
    /// - Parameter pattern: A regular expression.
    static func files(with pattern: String) throws -> Set<String> {
        // Compiled once.
        let expression = try NSRegularExpression(pattern: pattern)
        // The sources of the app and its packages, without comments.
        return Set(
            AppTracesTests.sources.filter { _, text in
                // At least once.
                expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
            }.keys)
    }

    /// Nobody makes an `NSEvent` from a `CGEvent` or uses HIToolbox without being on the lists above.
    @Test func onlyKnownFilesAskAppKit() throws {
        // The sources were found at all.
        #expect(AppTracesTests.sources.count > 300)
        // `NSEvent(cgEvent: …)` in any spelling, also over several lines.
        #expect(try Self.files(with: #"\(\s*cgEvent\s*:|eventWithCGEvent"#) == Set(Self.eventMakers.keys))
        // The keyboard's layout, input sources and the like.
        let carbon = #"import Carbon|\bTIS[A-Z]\w+\(|\bUCKeyTranslate\(|\bLMGetKbd\w+\("#
        // Only where it's known to be on the main thread.
        #expect(try Self.files(with: carbon) == Set(Self.carbonUsers.keys))
    }

    /// The files with an event tap don't even have AppKit, so nothing from it can slip into a callback.
    @Test func tapsStayAwayFromAppKit() throws {
        // Those that make a tap.
        let taps = try Self.files(with: #"tapCreate\("#)
        // The shared one, the media keys' and the one for typed text.
        #expect(
            taps == ["Input/EventTapCenter.swift", "NowPlaying/MediaKeys.swift", "SystemBridge/KeyEventTap.swift"])
        // None of them has it.
        #expect(try taps.isDisjoint(with: Self.files(with: "import (AppKit|Cocoa|Carbon|SwiftUI)")))
    }
}
