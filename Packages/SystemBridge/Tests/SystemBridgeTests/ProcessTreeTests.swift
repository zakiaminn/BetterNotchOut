// Darwin provides our own process number.
import Darwin
// Foundation provides folders.
import Foundation
// The code under test.
import SystemBridge
// Swift Testing.
import Testing

/// What macOS says about processes.
@Suite struct ProcessTreeTests {
    /// This very process has a parent, a folder and a place in the tree.
    @Test func knowsItself() {
        // Us.
        let me = getpid()
        // Started by someone.
        #expect(ProcessTreeBridge.parent(of: me) == getppid())
        // We come first, then whoever started us.
        #expect(Array(ProcessTreeBridge.lineage(of: me).prefix(2)) == [me, getppid()])
        // Our folder.
        let folder = ProcessTreeBridge.workingDirectory(of: me)
        // The same as ours, links followed.
        #expect(
            folder.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }
                == URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath())
        // Running.
        #expect(ProcessTreeBridge.isRunning(me))
        // The system's own processes are known as well, so the way up doesn't end at one of them.
        #expect(ProcessTreeBridge.isRunning(1))
    }

    /// Nothing is said about a process that isn't there.
    @Test func knowsNothingOfOthers() {
        // Far above the highest number macOS gives out.
        let nobody: pid_t = 9_999_999
        // Nothing.
        #expect(ProcessTreeBridge.parent(of: nobody) == nil && ProcessTreeBridge.terminal(of: nobody) == nil)
        // Nothing.
        #expect(ProcessTreeBridge.workingDirectory(of: nobody) == nil && !ProcessTreeBridge.isRunning(nobody))
        // Just itself.
        #expect(ProcessTreeBridge.lineage(of: nobody) == [nobody])
    }
}
