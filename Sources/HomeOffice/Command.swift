import Foundation

enum Command {
    /// The command's output, or nothing if it can't run.
    static func output(_ path: String, _ arguments: String...) async -> Data {
        await run(path, arguments).output
    }

    /// The status is nil if the command can't run. It is stopped if it takes too long.
    static func run(
        _ path: String, _ arguments: [String], timeout: TimeInterval = 10
    ) async -> (status: Int32?, output: Data) {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(filePath: path)
                process.arguments = arguments
                let output = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: (nil, Data())) }
                let stop = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                stop.cancel()
                done.resume(returning: (process.terminationStatus, data))
            }
        }
    }
}
