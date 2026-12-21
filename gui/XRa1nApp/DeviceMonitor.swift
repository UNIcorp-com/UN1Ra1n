import Foundation
import Combine

@MainActor
final class DeviceMonitor: ObservableObject {
    @Published var repoRoot: URL
    @Published var deviceMode: DeviceMode = .disconnected
    @Published var usbDevice: USBDeviceInfo? = nil
    @Published var workspace: WorkspaceStatus = WorkspaceStatus()
    @Published var isPaused: Bool = false

    private var timer: Timer?
    private var pollInterval: TimeInterval = 2.5
    private var isPolling: Bool = false
    private var cachedUDID: String?
    private var cachedNormalInfo: (name: String?, ios: String?, build: String?) = (nil, nil, nil)

    init(repoRoot: URL) {
        self.repoRoot = repoRoot
        refreshWorkspace()
        start()
    }

    func start() {
        scheduleTimer(interval: pollInterval)
        Task { await pollOnce() }
    }

    func setFastPolling(_ fast: Bool) {
        let desired: TimeInterval = fast ? 0.85 : 2.5
        guard desired != pollInterval else { return }
        pollInterval = desired
        if timer != nil {
            scheduleTimer(interval: desired)
        }
    }

    private func scheduleTimer(interval: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.pollOnce()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func setRepoRoot(_ url: URL) {
        repoRoot = url
        UserDefaults.standard.set(url.path, forKey: "XRa1nRepoRootPath")
        refreshWorkspace()
    }

    func refreshNow() {
        refreshWorkspace()
        Task { await pollOnce(force: true) }
    }

    func refreshWorkspace() {
        let fm = FileManager.default
        let root = repoRoot
        var status = WorkspaceStatus()
        status.repoExists = fm.fileExists(atPath: root.appendingPathComponent("run_normal_boot.py").path)

        let hostDir = root.appendingPathComponent("tools/host/darwin-arm64")
        let requiredHost = ["img4", "idevicerestore", "usbliter8ctl", "apple-tss-ca-bundle.pem"]
        status.hostToolsReady = requiredHost.allSatisfy {
            fm.fileExists(atPath: hostDir.appendingPathComponent($0).path)
        }

        status.cfwPrepared = fm.fileExists(atPath: root.appendingPathComponent("work/cfw/BuildManifest.plist").path)
            || fm.fileExists(atPath: root.appendingPathComponent("work/restore/cfw-artifacts.json").path)

        let ticketFile = root.appendingPathComponent("tickets/apticket.im4m")
        status.ticketExists = fm.fileExists(atPath: ticketFile.path)

        let ticketJSON = root.appendingPathComponent("tickets/apticket.json")
        if let data = try? Data(contentsOf: ticketJSON),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let ecidNum = obj["ecid"] as? NSNumber {
                status.ticketECID = String(format: "0x%llx", ecidNum.uint64Value)
            }
        }

        let restoreJSON = root.appendingPathComponent("tickets/restore-complete.json")
        if let data = try? Data(contentsOf: restoreJSON),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            status.restoreComplete = true
            status.restoreCompletedAt = obj["completedAtUTC"] as? String
            if let ecidStr = obj["ecid"] as? String {
                status.ticketECID = ecidStr
            }
            if let sha = obj["ticketSha384"] as? String {
                status.ticketSHA384Prefix = String(sha.prefix(16))
            }
        }

        status.normalBootsetReady = fm.fileExists(atPath: root.appendingPathComponent("work/normal-bootset/xra1n-boot.json").path)
        status.sshrdBootsetReady = fm.fileExists(atPath: root.appendingPathComponent("work/sshrd-bootset/xra1n-boot.json").path)

        let activationFiles = [
            "activation_record.plist",
            "mobileactivationd_data_ark.plist",
            "IC-Info.sisv",
            "com.apple.commcenter.device_specific_nobackup.plist",
        ]
        let actDir = root.appendingPathComponent("activation")
        status.activationFilesCount = activationFiles.filter {
            fm.fileExists(atPath: actDir.appendingPathComponent($0).path)
        }.count

        let sshKey = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/xra1n-xr")
        status.sshKeyPresent = fm.fileExists(atPath: sshKey.path)

        if workspace != status {
            workspace = status
        }
    }

    private func updateState(usb: USBDeviceInfo?, mode: DeviceMode) {
        if usbDevice != usb {
            usbDevice = usb
        }
        if deviceMode != mode {
            deviceMode = mode
        }
    }

    private func pollOnce(force: Bool = false) async {
        guard !isPolling else { return }
        if isPaused && !force { return }
        isPolling = true
        defer { isPolling = false }

        let snapshot = await Task.detached(priority: .utility) {
            Self.scanAppleUSB()
        }.value

        // Pick highest-priority mobile device: DFU (0x1227) > Recovery (0x1281) > Normal/Restore (0x12a8)
        let dfu = snapshot.first(where: { $0.productID == 0x1227 })
        let recovery = snapshot.first(where: { $0.productID == 0x1281 })
        let normal = snapshot.first(where: { $0.productID == 0x12A8 || $0.productID == 0x12AB })

        if let dev = dfu {
            cachedUDID = nil
            cachedNormalInfo = (nil, nil, nil)
            updateState(usb: dev, mode: .dfu(serial: dev.serialNumber, pwned: dev.isPwned, pwnTag: dev.pwndTag))
            return
        }

        if let dev = recovery {
            cachedUDID = nil
            cachedNormalInfo = (nil, nil, nil)
            updateState(usb: dev, mode: .recovery(serial: dev.serialNumber))
            return
        }

        if let dev = normal {
            let udid = await Task.detached(priority: .utility) {
                Self.queryUDID()
            }.value

            if let udid, !udid.isEmpty {
                if cachedUDID != udid || cachedNormalInfo.ios == nil {
                    cachedUDID = udid
                    let info = await Task.detached(priority: .utility) {
                        Self.queryDeviceInfo(udid: udid)
                    }.value
                    cachedNormalInfo = info
                }
                updateState(
                    usb: dev,
                    mode: .normal(
                        udid: udid,
                        productName: cachedNormalInfo.name ?? dev.name,
                        iosVersion: cachedNormalInfo.ios,
                        buildVersion: cachedNormalInfo.build
                    )
                )
            } else {
                cachedUDID = nil
                cachedNormalInfo = (nil, nil, nil)
                updateState(usb: dev, mode: .restoreOS(serial: dev.serialNumber))
            }
            return
        }

        // Fallback to usbmuxd (idevice_id -l) if a normal-mode iOS device uses a non-standard PID.
        let fallbackUDID = await Task.detached(priority: .utility) {
            Self.queryUDID()
        }.value
        if let udid = fallbackUDID, !udid.isEmpty {
            if cachedUDID != udid || cachedNormalInfo.ios == nil {
                cachedUDID = udid
                cachedNormalInfo = await Task.detached(priority: .utility) {
                    Self.queryDeviceInfo(udid: udid)
                }.value
            }
            updateState(
                usb: nil,
                mode: .normal(
                    udid: udid,
                    productName: cachedNormalInfo.name ?? "iPhone XR",
                    iosVersion: cachedNormalInfo.ios,
                    buildVersion: cachedNormalInfo.build
                )
            )
            return
        }

        cachedUDID = nil
        cachedNormalInfo = (nil, nil, nil)
        updateState(usb: nil, mode: .disconnected)
    }

    private nonisolated static func scanAppleUSB() -> [USBDeviceInfo] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        proc.arguments = ["-p", "IOUSB", "-l", "-w", "0", "-a"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard !data.isEmpty else { return [] }
            let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            var found: [USBDeviceInfo] = []
            var seen = Set<Int>()

            func walk(_ node: Any) {
                if let list = node as? [Any] {
                    for item in list { walk(item) }
                    return
                }
                guard let dict = node as? [String: Any] else { return }
                if let vid = (dict["idVendor"] as? NSNumber)?.intValue,
                   let pid = (dict["idProduct"] as? NSNumber)?.intValue,
                   vid == 0x05AC {
                    let regID = (dict["IORegistryEntryID"] as? NSNumber)?.intValue ?? 0
                    if regID == 0 || !seen.contains(regID) {
                        if regID != 0 { seen.insert(regID) }
                        let serial = (dict["USB Serial Number"] as? String)
                            ?? (dict["kUSBSerialNumberString"] as? String) ?? ""
                        let name = (dict["USB Product Name"] as? String)
                            ?? (dict["IORegistryEntryName"] as? String) ?? "Apple Mobile Device"
                        let loc = (dict["locationID"] as? NSNumber)?.intValue ?? 0
                        found.append(USBDeviceInfo(
                            vendorID: vid,
                            productID: pid,
                            name: name,
                            serialNumber: serial,
                            locationID: loc
                        ))
                    }
                }
                if let children = dict["IORegistryEntryChildren"] as? [Any] {
                    for child in children { walk(child) }
                }
            }

            walk(plist)
            return found
        } catch {
            return []
        }
    }

    private nonisolated static func findTool(_ name: String) -> String? {
        let candidates = ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", "/usr/bin/\(name)"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private nonisolated static func runQuick(_ path: String, args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private nonisolated static func queryUDID() -> String? {
        guard let tool = findTool("idevice_id") else { return nil }
        guard let out = runQuick(tool, args: ["-l"]), !out.isEmpty else { return nil }
        return out.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func queryDeviceInfo(udid: String) -> (name: String?, ios: String?, build: String?) {
        guard let tool = findTool("ideviceinfo") else { return (nil, nil, nil) }
        guard let out = runQuick(tool, args: ["-u", udid]) else { return (nil, nil, nil) }
        var map: [String: String] = [:]
        for line in out.components(separatedBy: .newlines) {
            if let idx = line.firstIndex(of: ":") {
                let key = line[..<idx].trimmingCharacters(in: .whitespaces)
                let val = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                map[key] = val
            }
        }
        let product = map["ProductType"] == "iPhone11,8" ? "iPhone XR" : (map["DeviceName"] ?? map["ProductType"])
        return (product, map["ProductVersion"], map["BuildVersion"])
    }
}
