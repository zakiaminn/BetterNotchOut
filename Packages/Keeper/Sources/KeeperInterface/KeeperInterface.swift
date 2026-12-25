/// What the app and the keeper have agreed on. The keeper's file never changes, so neither may anything here.
public enum KeeperInterface {
    /// The keeper's own identifier, which the app finds it by.
    public static let service = "io.github.zakiaminn.betternotchout.keeper"

    /// Who gets an answer: the released app, signed with the release certificate, in a form that lets no other
    /// program in. One that may be debugged, may load anybody's libraries or listens to `DYLD_` variables could be
    /// made to hand the secrets on. In one piece, so `Scripts/check-keeper.sh` finds it in the finished file.
    public static let callers =
        "identifier \"io.github.zakiaminn.betternotchout\" and certificate leaf = H\"5abdb07b89f10ed07e0b1e868d09a8b14d048d3c\" and !(entitlement[\"com.apple.security.get-task-allow\"] exists) and !(entitlement[\"com.apple.security.cs.disable-library-validation\"] exists) and !(entitlement[\"com.apple.security.cs.allow-dyld-environment-variables\"] exists)"

    /// The names in a message.
    public enum Key {
        /// What to do.
        public static let task = "task"
        /// The service the secret is filed under.
        public static let service = "service"
        /// The secret's name.
        public static let account = "account"
        /// What Keychain Access shows, only when writing. Without one it shows the service.
        public static let label = "label"
        /// The keychain's file. Without one it's the login keychain. Only tests name another.
        public static let keychain = "keychain"
        /// How it went, as a number that macOS or `Status` gives a meaning.
        public static let status = "status"
        /// The secret.
        public static let secret = "secret"
    }

    /// What can be asked for.
    public enum Task {
        /// The app wants to know a secret.
        public static let read = "read"
        /// The app wants to store a secret. It isn't in this message.
        public static let write = "write"
        /// The keeper wants the secret that's to be stored. Only the answer to this has it, so the app gives it to
        /// nobody but the keeper.
        public static let give = "give"
    }

    /// What only the keeper can say. macOS uses negative numbers.
    public enum Status {
        /// It worked, as macOS says it.
        public static let fine: Int64 = 0
        /// A newer version of the app has used this secret already, so an older one doesn't get it.
        public static let newer: Int64 = 1
        /// What's stored isn't something the keeper wrote.
        public static let unreadable: Int64 = 2
        /// The keychain is locked. Nothing was changed.
        public static let locked: Int64 = 3
        /// The message makes no sense, or the secret didn't come.
        public static let misunderstood: Int64 = 4
    }
}
