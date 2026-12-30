import Foundation

enum Command {
    /// The command's output, or nothing if it can't run. Stopped if it takes too long.
    static func output(_ path: String, _ arguments: String...) async -> Data {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(filePath: path)
                process.arguments = arguments
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: Data()) }
                let timeout = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                timeout.cancel()
                done.resume(returning: data)
            }
        }
    }
}
