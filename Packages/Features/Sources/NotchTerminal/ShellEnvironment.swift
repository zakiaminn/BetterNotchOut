// Foundation provides the environment.
import Foundation

/// How the user's own shell is started, the way Terminal does it.
struct ShellLaunch: Equatable, Sendable {
    /// The shell.
    var executable: String
    /// The name it's started with. A dash in front makes it a login shell, which reads the user's profile.
    var name: String
    /// Its environment, as "NAME=value".
    var environment: [String]
    /// The folder it starts in.
    var folder: String

    /// The user's shell.
    /// - Parameters:
    ///   - shell: The shell from the user's account.
    ///   - environment: The app's own environment.
    ///   - home: The home folder.
    ///   - version: The app's version, which some programs ask for.
    ///   - language: A language with a region, like "en_US".
    init(
        shell: String? = Self.accountShell, environment: [String: String] = ProcessInfo.processInfo.environment,
        home: String,
        version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        language: String = Self.language
    ) {
        // The user's, if it can run.
        executable = shell.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil } ?? "/bin/zsh"
        // As a login shell.
        name = "-" + (executable as NSString).lastPathComponent
        // Everything the app has.
        var values = environment
        // What the terminal can do.
        values["TERM"] = "xterm-256color"
        // In millions of colors.
        values["COLORTERM"] = "truecolor"
        // Who we are, not who started us.
        values["TERM_PROGRAM"] = "BetterNotchOut"
        // And which version.
        values["TERM_PROGRAM_VERSION"] = version
        // Belongs to another terminal.
        values["TERM_SESSION_ID"] = nil
        // The shell itself.
        values["SHELL"] = executable
        // Apps have no language of their own; without one, letters like "ü" come out wrong.
        if values["LANG"] == nil, values["LC_ALL"] == nil { values["LANG"] = language + ".UTF-8" }
        // The shell sets these on its own.
        for key in ["PWD", "OLDPWD", "SHLVL", "_"] { values[key] = nil }
        // As lines.
        self.environment = values.map { "\($0.key)=\($0.value)" }.sorted()
        // At home.
        folder = home
    }

    /// The shell from the user's account.
    static var accountShell: String? {
        // Asked from the system: the environment variable may be missing or old.
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return nil }
        // As text.
        return String(cString: shell)
    }

    /// The user's language and region, if the system has it for command-line programs.
    static var language: String {
        // From the settings.
        let locale = Locale.current
        // Both parts.
        let name = [locale.language.languageCode?.identifier, locale.region?.identifier].compactMap { $0 }.joined(
            separator: "_")
        // The system has a folder for each it knows.
        return FileManager.default.fileExists(atPath: "/usr/share/locale/\(name).UTF-8") ? name : "en_US"
    }
}
