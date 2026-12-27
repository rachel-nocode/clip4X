import Foundation

public struct ProcessResult: Sendable {
    public var stdout: String
    public var stderr: String
    public var status: Int32
}

public enum ToolLocator {
    public static var defaultSearchDirectories: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/.local/bin",
            "\(home)/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
    }

    public static var defaultSearchPath: String {
        defaultSearchDirectories.joined(separator: ":")
    }

    public static func find(_ name: String) async -> String? {
        for directory in defaultSearchDirectories {
            let path = "\(directory)/\(name)"
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }

        do {
            let result = try await ProcessRunner.run("/usr/bin/which", [name], environment: [
                "PATH": defaultSearchPath
            ])
            let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            return path.isEmpty ? nil : path
        } catch {
            return nil
        }
    }
}

public enum ProcessRunner {
    // A verbose encoder or a long transcript can fill either pipe before exit.
    // Drain both on blocking I/O queues, including while writing to stdin.
    private static func read(_ pipe: Pipe) async -> Data {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: pipe.fileHandleForReading.readDataToEndOfFile())
            }
        }
    }

    public static func run(
        _ executablePath: String,
        _ arguments: [String],
        currentDirectory: URL? = nil,
        standardInput: String? = nil,
        environment: [String: String]? = nil
    ) async throws -> ProcessResult {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            if let currentDirectory {
                process.currentDirectoryURL = currentDirectory
            }

            // GUI apps launched from Finder/Dock inherit a minimal PATH that omits
            // Homebrew (/opt/homebrew/bin) and /usr/local/bin. Tools like `whisper`
            // shell out to bare `ffmpeg` and silently skip (exit 0, no output) when
            // it is not on PATH. Always guarantee the common tool directories are on
            // PATH so child processes can locate their own dependencies.
            var resolvedEnvironment = ProcessInfo.processInfo.environment
            let toolDirectories = ToolLocator.defaultSearchDirectories
            let existingPath = resolvedEnvironment["PATH"] ?? ""
            let existingEntries = existingPath.split(separator: ":").map(String.init)
            let mergedEntries = toolDirectories + existingEntries.filter { !toolDirectories.contains($0) }
            resolvedEnvironment["PATH"] = mergedEntries.joined(separator: ":")
            if let environment {
                resolvedEnvironment.merge(environment) { _, new in new }
            }
            process.environment = resolvedEnvironment

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            let stdinPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            if standardInput != nil {
                process.standardInput = stdinPipe
            }

            try process.run()
            async let outputData = read(stdoutPipe)
            async let diagnostics = read(stderrPipe)
            if let standardInput, let data = standardInput.data(using: .utf8) {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .utility).async {
                        try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
                        try? stdinPipe.fileHandleForWriting.close()
                        continuation.resume()
                    }
                }
            }
            let stdout = String(data: await outputData, encoding: .utf8) ?? ""
            let stderr = String(data: await diagnostics, encoding: .utf8) ?? ""
            process.waitUntilExit()
            let result = ProcessResult(stdout: stdout, stderr: stderr, status: process.terminationStatus)

            if process.terminationStatus != 0 {
                let command = ([executablePath] + arguments).joined(separator: " ")
                throw Clip4XError.commandFailed(command, process.terminationStatus, stderr)
            }

            return result
        }.value
    }
}
