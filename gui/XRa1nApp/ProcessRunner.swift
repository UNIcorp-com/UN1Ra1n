import Foundation
import Darwin

@MainActor
final class ProcessRunner: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var currentTitle = LocalizedText(verbatim: "")
    @Published var statusMessage = LocalizedText("Готово к работе", "Ready")
    @Published var progress: Double? = nil
    @Published var lastExitCode: Int32? = nil
    @Published var logs: [LogLine] = []

    private var activeProcess: Process?
    private var activePGID: pid_t = 0
    private var cancelledByUser: Bool = false
    private var completedStages: Int = 0
    private var expectedStages: Int? = nil
    private var rawBuffer = Data()

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    func appendLog(_ message: LocalizedText, level: LogLevel) {
        appendLog(message.ru, level: level, english: message.en)
    }

    func appendLog(_ text: String, level: LogLevel? = nil, english: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else { return }
        let resolvedLevel = level ?? classifyLine(trimmed)
        let stamp = Self.timeFormatter.string(from: Date())
        let message = LocalizedText(trimmed, english ?? trimmed)
        logs.append(LogLine(timestamp: stamp, text: message, level: resolvedLevel))
        if logs.count > 2000 {
            logs.removeFirst(logs.count - 2000)
        }
        updateProgressFromLine(trimmed)
    }

    func clearLogs() {
        logs.removeAll()
    }

    func fullLogText(in language: AppLanguage) -> String {
        logs.map { "[\($0.timestamp)] \(language[$0.text])" }.joined(separator: "\n")
    }

    func run(_ spec: XRa1nCommandSpec, onComplete: (@MainActor (Int32) -> Void)? = nil) {
        guard !isRunning else {
            appendLog(.init("[!] Другая задача уже выполняется: \(currentTitle.ru)",
                            "[!] Another task is already running: \(currentTitle.en)"), level: .warning)
            return
        }

        isRunning = true
        cancelledByUser = false
        currentTitle = spec.title
        statusMessage = .init("Выполняется: \(spec.title.ru)…", "Running: \(spec.title.en)…")
        lastExitCode = nil
        completedStages = 0
        expectedStages = spec.expectedStages
        progress = spec.expectedStages != nil ? 0.04 : nil
        rawBuffer.removeAll(keepingCapacity: true)

        let cmdSummary = ([spec.executable] + spec.arguments).joined(separator: " ")
        appendLog("[cmd] \(cmdSummary)", level: .command)

        let process = Process()
        process.currentDirectoryURL = spec.workingDirectory
        // Run inside a fresh session/process group so Cancel cleanly terminates
        // the entire subtree (python3 + iproxy + idevicerestore + irecovery).
        process.executableURL = URL(fileURLWithPath: Self.preferredPythonPath())
        let launcher = """
        import os, sys
        try:
            os.setpgid(0, 0)
        except OSError:
            pass
        os.execvp(sys.argv[1], sys.argv[1:])
        """
        process.arguments = ["-c", launcher, spec.executable] + spec.arguments

        var env = ProcessInfo.processInfo.environment
        let basePath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(basePath):\(existing)"
        } else {
            env["PATH"] = basePath
        }
        env["PYTHONUNBUFFERED"] = "1"
        env["COPYFILE_DISABLE"] = "1"
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let readHandle = pipe.fileHandleForReading
        let writeHandle = pipe.fileHandleForWriting

        readHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                // Stop listening immediately on EOF to prevent macOS spin loop.
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor [weak self] in
                self?.consumeOutputData(data)
            }
        }

        process.terminationHandler = { [weak self] proc in
            readHandle.readabilityHandler = nil
            // Drain any remaining buffered bytes without blocking indefinitely if a
            // detached grandchild somehow inherited the descriptor.
            var tail = Data()
            let fd = readHandle.fileDescriptor
            if fd >= 0 {
                let flags = fcntl(fd, F_GETFL)
                if flags >= 0 {
                    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
                }
                var tmp = [UInt8](repeating: 0, count: 16384)
                while true {
                    let n = Darwin.read(fd, &tmp, tmp.count)
                    if n > 0 {
                        tail.append(tmp, count: n)
                    } else {
                        break
                    }
                }
            }
            try? readHandle.close()
            let code = proc.terminationStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !tail.isEmpty {
                    self.consumeOutputData(tail)
                }
                self.flushOutputBuffer()
                let wasCancelled = self.cancelledByUser
                self.activeProcess = nil
                self.activePGID = 0
                self.isRunning = false
                self.cancelledByUser = false
                self.lastExitCode = code
                if wasCancelled {
                    self.progress = nil
                    self.statusMessage = .init("Остановлено: \(spec.title.ru)", "Stopped: \(spec.title.en)")
                    self.appendLog(.init("[!] Задача остановлена пользователем",
                                         "[!] Task stopped by the user"), level: .warning)
                } else if code == 0 {
                    self.progress = 1.0
                    self.statusMessage = .init("Готово: \(spec.title.ru)", "Done: \(spec.title.en)")
                    self.appendLog(.init("[+] Завершено успешно (\(spec.title.ru))",
                                         "[+] Completed successfully (\(spec.title.en))"), level: .success)
                } else {
                    self.progress = nil
                    self.statusMessage = .init("Ошибка (код \(code)): \(spec.title.ru)",
                                               "Failed (exit \(code)): \(spec.title.en)")
                    self.appendLog(.init("[!] Процесс завершился с кодом \(code)",
                                         "[!] Process exited with code \(code)"), level: .error)
                }
                onComplete?(code)
            }
        }

        do {
            try process.run()
            // Close parent copy of write end so EOF arrives as soon as the child exits.
            try? writeHandle.close()
            activeProcess = process
            activePGID = process.processIdentifier
        } catch {
            readHandle.readabilityHandler = nil
            try? readHandle.close()
            try? writeHandle.close()
            isRunning = false
            progress = nil
            statusMessage = .init("Не удалось запустить процесс", "Could not start the process")
            appendLog(.init("[!] Ошибка запуска: \(error.localizedDescription)",
                            "[!] Launch failed: \(error.localizedDescription)"), level: .error)
            onComplete?(-1)
        }
    }

    func cancel() {
        guard isRunning, let proc = activeProcess else { return }
        cancelledByUser = true
        let pid = proc.processIdentifier
        appendLog(.init("[!] Остановка процесса (PID \(pid))…",
                        "[!] Stopping process (PID \(pid))…"), level: .warning)
        if pid > 0 {
            _ = kill(-pid, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) {
                if proc.isRunning {
                    _ = kill(-pid, SIGKILL)
                }
            }
        }
        proc.terminate()
    }

    private static func preferredPythonPath() -> String {
        let candidates = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
    }

    private func consumeOutputData(_ data: Data) {
        rawBuffer.append(data)
        while let delimIndex = rawBuffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let lineData = rawBuffer[..<delimIndex]
            rawBuffer.removeSubrange(...delimIndex)
            if !lineData.isEmpty {
                let line = String(decoding: lineData, as: UTF8.self)
                appendLog(line)
            }
        }
    }

    private func flushOutputBuffer() {
        if !rawBuffer.isEmpty {
            let line = String(decoding: rawBuffer, as: UTF8.self)
            rawBuffer.removeAll(keepingCapacity: true)
            appendLog(line)
        }
    }

    private func classifyLine(_ line: String) -> LogLevel {
        if line.hasPrefix("[+]") || line.contains("Status: Restore Finished") {
            return .success
        }
        if line.hasPrefix("[!]") || line.hasPrefix("ERROR:") || line.contains("Traceback") || line.hasPrefix("E:") {
            return .error
        }
        if line.hasPrefix("[?]") || line.hasPrefix("W:") || line.contains("WARNING") {
            return .warning
        }
        if line.hasPrefix("[cmd]") {
            return .command
        }
        if line.hasPrefix("[*]") || line.hasPrefix("[=]") {
            return .info
        }
        return .plain
    }

    private func updateProgressFromLine(_ line: String) {
        if let range = line.range(of: #"\b([0-9]{1,3})%\b"#, options: .regularExpression) {
            let numStr = line[range].replacingOccurrences(of: "%", with: "")
            if let pct = Double(numStr), pct >= 0, pct <= 100 {
                progress = max(progress ?? 0, pct / 100.0)
                return
            }
        }
        if let total = expectedStages, total > 0 {
            if line.hasPrefix("[+] ") || line.hasPrefix("[*] ") {
                completedStages += 1
                let ratio = min(0.95, Double(completedStages) / Double(total))
                progress = max(progress ?? 0.05, ratio)
            }
        }
    }
}
