# 0001. Features register themselves by being compiled in

- Status: accepted
- Date: 2026-12-10
- Milestone: M0

## Context

BetterNotchOut will ship dozens of features, each in its own target under `Packages/Features/Sources/`. Features are added in parallel by different sessions and branches. Any central list of features (in the app delegate, the umbrella target or the package manifest) becomes a merge-conflict hotspot and something to forget.

Adding a feature should mean adding its folder and nothing else.

## Decision

1. **The manifest finds the targets.** `Packages/Features/Package.swift` lists the directories under `Sources/` and makes each one (except the `Features` umbrella) a target. A `Resources` folder inside a feature is picked up automatically. The umbrella depends on every feature target, so all of them link into the app.
2. **The app finds the types at runtime.** `FeatureDiscovery.featureTypes(inImageContaining:)` asks the Objective-C runtime for every class in our own binary image (`dladdr` on `#dsohandle`, then `objc_copyClassNamesForImage`), looks each one up, and keeps those that conform to `Feature`. Swift classes are registered with the Objective-C runtime on Apple platforms even without `@objc`, so plain `final class X: Feature` is enough.
3. **Only our own image is scanned.** Scanning one image instead of every loaded framework keeps discovery cheap (a few milliseconds at launch) and keeps system classes out.
4. **A feature names its own group in Settings** (added on 2026-12-31, [#67](https://github.com/zakiaminn/BetterNotchOut-dev/issues/67)). `static let group: FeatureGroup = .music` is part of the protocol and has no default, so a feature without a group doesn't compile, and there's no list of who belongs where. The groups are an enum in NotchKit (`Features/FeatureGroup.swift`) and rarely change; the sidebar has room for about as many as there are.
5. **A settings row says itself whether it waits under "More options"** (added on 2026-12-31, same issue): `SettingsRow(…, isMore: true)`. A test fails when a page shows more than six settings at first.
5. **IDs must be unique.** A duplicate ID is logged as a fault and the second type is skipped. A test asserts uniqueness.

## Consequences

- Adding a feature is creating `Packages/Features/Sources/<Name>/` with a `Feature` class that names its group. Xcode needs `xcodegen generate` (or reopening the project) to see a new folder; `swift test` sees it immediately.
- `Packages/Features/Tests/FeaturesTests` runs lifecycle checks (start, stop, nothing left in the resource ledger) against **every** discovered feature, so a new feature is tested from its first commit. `SettingsPagesTests` checks that each one is listed in exactly one group, and that the sidebar still fits.
- If the linker ever dead-strips an unreferenced feature, discovery would silently miss it. The `discoversSample` test guards the test build; the app logs how many features it found at launch. Verified in M0 with Xcode Debug and Release builds and with `swift test`.
- Runtime discovery is invisible to the compiler: a typo in a protocol requirement shows up as "feature not found", not a build error. The per-feature tests catch that.

## Alternatives considered

- **A generated registry file** (a build plugin writing `allFeatures = [A.self, B.self]`): explicit and compiler-checked, but adds a plugin to every build and still regenerates a shared file.
- **A hand-written list in the umbrella:** simplest, but it's exactly the shared file we want to avoid.
- **`@_section` / linker-section registration:** fast and static, but relies on underscored compiler features.
