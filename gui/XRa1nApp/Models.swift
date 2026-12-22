import Foundation
import SwiftUI

enum DeviceMode: Equatable {
    case disconnected
    case normal(udid: String?, productName: String?, iosVersion: String?, buildVersion: String?)
    case recovery(serial: String)
    case dfu(serial: String, pwned: Bool, pwnTag: String?)
    case restoreOS(serial: String)

    var title: LocalizedText {
        switch self {
        case .disconnected:
            return .init("Устройство не подключено", "No device connected")
        case .normal(_, let name, let ios, _):
            let model = name ?? "iPhone XR"
            if let ios { return .init(verbatim: "\(model) • iOS \(ios)") }
            return .init("\(model) • Обычный режим", "\(model) • Normal Mode")
        case .recovery:
            return .init("Режим восстановления (05ac:1281)", "Recovery Mode (05ac:1281)")
        case .dfu(_, let pwned, let tag):
            if pwned {
                let name = "Pwned DFU (\(tag ?? "USBLiter8"))"
                return .init("Режим \(name)", name)
            }
            return .init("Режим DFU (05ac:1227)", "DFU Mode (05ac:1227)")
        case .restoreOS:
            return .init("Восстановление / SSHRD USB (05ac:12a8)", "Restore / SSHRD USB (05ac:12a8)")
        }
    }

    var badgeText: LocalizedText {
        switch self {
        case .disconnected: .init("USB не подключён", "USB disconnected")
        case .normal: .init("Обычный режим iOS", "Normal iOS")
        case .recovery: .init("Восстановление", "Recovery")
        case .dfu(_, true, _): .init(verbatim: "Pwned DFU")
        case .dfu(_, false, _): .init(verbatim: "DFU")
        case .restoreOS: .init("SSHRD / Восстановление", "SSHRD / Restore")
        }
    }

    var badgeColor: Color {
        switch self {
        case .disconnected: return XR.muted
        case .normal, .dfu(_, true, _): return XR.mint
        case .recovery: return XR.amber
        case .dfu(_, false, _), .restoreOS: return XR.cyan
        }
    }

    var isDFU: Bool {
        if case .dfu = self { return true }
        return false
    }

    var isPwnedDFU: Bool {
        if case .dfu(_, true, _) = self { return true }
        return false
    }

    var isRecovery: Bool {
        if case .recovery = self { return true }
        return false
    }

    var isNormal: Bool {
        if case .normal = self { return true }
        return false
    }
}

struct USBDeviceInfo: Equatable {
    let vendorID: Int
    let productID: Int
    let name: String
    let serialNumber: String
    let locationID: Int

    var cpid: String? { extractField("CPID:") }
    var ecid: String? { extractField("ECID:") }
    var srmd: String? { extractField("SRNM:") }
    var pwndTag: String? {
        guard let range = serialNumber.range(of: "PWND:[") else { return nil }
        let rest = serialNumber[range.upperBound...]
        if let end = rest.firstIndex(of: "]") {
            return String(rest[..<end])
        }
        return "PWND"
    }

    var isPwned: Bool {
        serialNumber.uppercased().contains("PWND:")
    }

    private func extractField(_ prefix: String) -> String? {
        guard let range = serialNumber.range(of: prefix) else { return nil }
        let tail = serialNumber[range.upperBound...]
        let value = tail.prefix { !$0.isWhitespace }
        return value.isEmpty ? nil : String(value)
    }
}

struct WorkspaceStatus: Equatable {
    var repoExists: Bool = false
    var hostToolsReady: Bool = false
    var cfwPrepared: Bool = false
    var ticketExists: Bool = false
    var ticketECID: String? = nil
    var ticketSHA384Prefix: String? = nil
    var restoreComplete: Bool = false
    var restoreCompletedAt: String? = nil
    var normalBootsetReady: Bool = false
    var sshrdBootsetReady: Bool = false
    var activationFilesCount: Int = 0
    var sshKeyPresent: Bool = false

    var hasFullActivationBackup: Bool { activationFilesCount >= 4 }
}

enum AppTab: String, CaseIterable, Identifiable {
    case dashboard, wizard, utilities

    var id: String { rawValue }

    var title: LocalizedText {
        switch self {
        case .dashboard: .init("Запуск", "Launch")
        case .wizard: .init("Установка", "Install")
        case .utilities: .init("Утилиты", "Utilities")
        }
    }
}

enum LogLevel {
    case command
    case success
    case warning
    case error
    case info
    case plain

    var badge: LocalizedText {
        switch self {
        case .command: .init("КОМ", "CMD")
        case .success: .init("ОК", "OK")
        case .warning: .init("ВНИМ", "WARN")
        case .error: .init("ОШИБ", "ERR")
        case .info: .init("ИНФО", "INFO")
        case .plain: .init("ЛОГ", "LOG")
        }
    }

    var tint: Color {
        switch self {
        case .command: XR.cyan
        case .success: XR.mint
        case .warning: XR.amber
        case .error: XR.red
        case .info: XR.secondary
        case .plain: XR.muted
        }
    }
}

struct LogLine: Identifiable {
    let id = UUID()
    let timestamp: String
    let text: LocalizedText
    let level: LogLevel
}

struct XRa1nCommandSpec {
    let title: LocalizedText
    let executable: String
    let arguments: [String]
    let workingDirectory: URL
    let expectedStages: Int?
}
