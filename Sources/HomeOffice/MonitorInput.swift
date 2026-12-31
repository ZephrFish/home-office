import Foundation

/// A socket of a monitor, by its number in the MCCS standard.
struct MonitorInput: Identifiable, Equatable {
    let code: UInt8

    var id: UInt8 { code }

    var name: String {
        switch code {
        case 0x01: "VGA 1"
        case 0x02: "VGA 2"
        case 0x03: "DVI 1"
        case 0x04: "DVI 2"
        case 0x0F: "DisplayPort 1"
        case 0x10: "DisplayPort 2"
        case 0x11: "HDMI 1"
        case 0x12: "HDMI 2"
        // Not in the standard, but what Dell and others use.
        case 0x19: "Thunderbolt"
        case 0x1B: "USB-C"
        default: "Input \(code)"
        }
    }

    /// Reads the values of control 60 from a text such as `(prot(monitor)vcp(02 10 14(05 08) 60(0F 11)))`.
    static func list(in capabilities: String) -> [MonitorInput] {
        guard let start = capabilities.range(of: "vcp(", options: .caseInsensitive) else { return [] }
        var inputs: [MonitorInput] = []
        var depth = 1
        var number = ""
        var control = ""
        for character in capabilities[start.upperBound...] {
            if character.isHexDigit {
                number.append(character)
                continue
            }
            if !number.isEmpty {
                if depth == 1 {
                    // Some monitors leave out the spaces between controls.
                    control = String(number.suffix(2))
                } else if depth == 2, control == "60", let code = UInt8(number, radix: 16),
                          !inputs.contains(MonitorInput(code: code)) {
                    inputs.append(MonitorInput(code: code))
                }
                number = ""
            }
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1 }
            if depth == 0 { break }
        }
        return inputs
    }
}
