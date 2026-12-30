import Foundation

/// System audio recording permission. macOS has no public way to query it, and a tap without it
/// silences the device, so it has to be known before one is created.
enum CapturePermission {
    case granted, denied, undecided

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let framework = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var current: CapturePermission {
        guard let framework, let symbol = dlsym(framework, "TCCAccessPreflight") else { return .denied }
        switch unsafeBitCast(symbol, to: Preflight.self)(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .undecided
        }
    }

    static func request(completion: @escaping @MainActor () -> Void) {
        guard let framework, let symbol = dlsym(framework, "TCCAccessRequest") else { return }
        unsafeBitCast(symbol, to: Request.self)(service, nil) { _ in
            DispatchQueue.main.async { completion() }
        }
    }
}
