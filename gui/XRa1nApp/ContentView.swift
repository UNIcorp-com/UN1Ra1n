import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var monitor: DeviceMonitor
    @ObservedObject var runner: ProcessRunner

    @ViewState private var selectedTab: AppTab = .dashboard
    @ViewState private var showDFUAssistant: Bool = false
    @ViewState private var showConsole: Bool = true
    @ViewState private var confirmEraseRestore: Bool = false
    @ViewState private var confirmReuseRestore: Bool = false

    // Options
    @ViewState private var offlineFinalize: Bool = true
    @ViewState private var useSerialDCSD: Bool = false
    @ViewState private var ipaNoSandbox: Bool = false
    @ViewState private var ipaRespring: Bool = false
    @ViewState private var isDropTargeted: Bool = false

    @ViewState private var showDeviceInfo = false
    @ViewState private var showWorkspaceInfo = false
    @ViewState private var finalizeVerified = false
    @ViewState private var refreshTurns = 0
    @Namespace private var navigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            GeometryReader { viewport in
                ScrollView {
                    Group {
                        switch selectedTab {
                        case .dashboard: dashboard(in: viewport.size)
                        case .wizard: wizardView
                        case .utilities: utilitiesView
                        }
                    }
                    .frame(maxWidth: 1140)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity)
                }
                .id(selectedTab)
                .scrollBounceBehavior(.basedOnSize)
            }
            ConsoleDrawer(runner: runner, expanded: $showConsole)
        }
        .font(XR.sans(13))
        .foregroundStyle(XR.text)
        .background(XR.canvas.ignoresSafeArea())
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $showDFUAssistant) {
            DFUAssistantView(monitor: monitor)
        }
        .alert("Запустить Erase Restore?", isPresented: $confirmEraseRestore) {
            Button("Отмена", role: .cancel) {}
            Button("Стереть и прошить", role: .destructive) {
                runEraseRestore(reusePrepared: false)
            }
        } message: {
            Text("Полностью сотрёт данные на iPhone XR и установит iOS 18.7.12 (22H390) с сохранением AP-тикета. Убедись, что бэкап активации сделан и телефон в Pwned DFU.")
        }
        .alert("Erase Restore (--reuse-prepared)?", isPresented: $confirmReuseRestore) {
            Button("Отмена", role: .cancel) {}
            Button("Стереть и прошить", role: .destructive) {
                runEraseRestore(reusePrepared: true)
            }
        } message: {
            Text("Использует уже подготовленный work/cfw без повторного патчинга и выполнит полное стирание устройства.")
        }
        .onChange(of: runner.isRunning) { _, running in
            monitor.isPaused = running
            if !running {
                monitor.refreshNow()
            }
        }
    }

    // MARK: - Window header

    private var header: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 8) {
                    Ra1nMark().frame(width: 24, height: 24)
                    Text("XRa1n").font(XR.sans(19, .bold)).tracking(-0.65)
                    Spacer()
                    Button { showDeviceInfo.toggle() } label: {
                        HStack(spacing: 5) {
                            DeviceBadge(mode: monitor.deviceMode)
                            Image(systemName: "chevron.down").font(XR.sans(9, .semibold))
                        }
                    }
                    .buttonStyle(ControlStyle(.quiet, compact: true))
                    .help(deviceSubtitle)
                    .popover(isPresented: $showDeviceInfo, arrowEdge: .bottom) {
                        deviceInfo
                    }
                    VerticalRule()
                    HStack(spacing: 2) {
                        SymbolButton("DFU-таймер", icon: "timer") { showDFUAssistant = true }
                        Button {
                            refreshTurns += 1
                            monitor.refreshNow()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(XR.sans(14, .medium))
                                .frame(width: 16, height: 16)
                                .rotationEffect(.degrees(reduceMotion ? 0 : Double(refreshTurns) * 360))
                                .animation(.easeInOut(duration: 0.45), value: refreshTurns)
                        }
                        .buttonStyle(ControlStyle(.quiet, compact: true))
                        .keyboardShortcut("r")
                        .accessibilityLabel("Обновить")
                        .help("Обновить (⌘R)")
                        .disabled(runner.isRunning)
                    }
                }
                .padding(.leading, 94) // Native window controls
                .padding(.trailing, 18)
                navigationStrip
            }
            .frame(height: 64)

            if monitor.deviceMode.isRecovery {
                Hairline()
                HStack(spacing: 10) {
                    Image(systemName: "arrow.uturn.backward.circle").foregroundStyle(XR.amber)
                    Text(deviceSubtitle).font(XR.mono(11)).foregroundStyle(XR.secondary)
                    Spacer()
                    Button("Выйти из Recovery") { runExitRecovery() }
                        .buttonStyle(ControlStyle(.secondary, compact: true))
                        .disabled(runner.isRunning)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }
        }
        .background(LinearGradient(colors: [Color(rgb: 0x1B1D20), Color(rgb: 0x16181B)],
                                   startPoint: .top, endPoint: .bottom))
    }

    private var navigationStrip: some View {
        HStack(spacing: 3) {
            ForEach(AppTab.allCases) { tab in
                let selected = selectedTab == tab
                Button {
                    withAnimation(reduceMotion ? nil : XR.spring) { selectedTab = tab }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: tab.icon)
                            .font(XR.sans(12, .semibold))
                            .foregroundStyle(selected ? XR.mint : XR.muted)
                        Text(tab.rawValue)
                            .font(XR.sans(13, .semibold))
                            .foregroundStyle(selected ? XR.text : XR.secondary)
                    }
                    .frame(width: 102, height: 30)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.linearGradient(colors: [Color(rgb: 0x363A3F), XR.raised],
                                                      startPoint: .top, endPoint: .bottom))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(XR.line))
                                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                                .matchedGeometryEffect(id: "selection", in: navigation)
                        }
                    }
                }
                .buttonStyle(ControlStyle(.tab))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .keyboardShortcut(tab.shortcut)
            }
        }
        .padding(3)
        .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.075)))
    }

    private var deviceInfo: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeviceBadge(mode: monitor.deviceMode)
            Hairline()
            Text(deviceSubtitle)
                .font(XR.mono(12))
                .foregroundStyle(XR.secondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let device = monitor.usbDevice {
                infoRow("USB ID", String(format: "%04x:%04x", device.vendorID, device.productID))
            }
            if monitor.isPaused {
                Text("Опрос USB приостановлен до завершения команды.")
                    .font(XR.sans(12)).foregroundStyle(XR.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 320)
        .background(XR.panel)
    }

    private var deviceSubtitle: String {
        switch monitor.deviceMode {
        case .disconnected:
            if let ecid = monitor.workspace.ticketECID {
                return "USB не подключён • сохранённый тикет ECID \(ecid)"
            }
            return "Подключите iPhone XR через USB-A → Lightning или RP2350"
        case .normal(let udid, let name, let ios, let build):
            let parts = [
                name ?? "iPhone XR",
                ios.map { "iOS \($0)" },
                build.map { "(\($0))" },
                udid
            ].compactMap { $0 }
            return parts.joined(separator: " • ")
        case .recovery:
            let ecid = monitor.usbDevice?.ecid ?? ""
            return "Recovery 05ac:1281\(ecid.isEmpty ? "" : " • ECID \(ecid)")"
        case .dfu(_, let pwned, let tag):
            let cpid = monitor.usbDevice?.cpid ?? "8020"
            let ecid = monitor.usbDevice?.ecid ?? ""
            let pwnText = pwned ? "PWND:[\(tag ?? "USBLiter8")]" : "не пропатчен USBLiter8"
            return "DFU 05ac:1227 • CPID \(cpid)\(ecid.isEmpty ? "" : " • \(ecid)") • \(pwnText)"
        case .restoreOS:
            return "Устройство USB без lockdownd (SSHRD / Restore OS)"
        }
    }

    // MARK: - Launch

    private func dashboard(in size: CGSize) -> some View {
        let spare = max(0, size.height - 493)
        let stageHeight = min(342, 228 + spare * 0.62)
        let tileHeight = min(111, 77 + spare * 0.19)
        let width = min(max(0, size.width - 48), 1140)
        return VStack(spacing: 20) {
            heroCard(width: width, height: stageHeight)

            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Быстрые действия").font(XR.sans(16, .semibold)).frame(height: 29)
                    quickActions(height: tileHeight)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Рабочая среда").font(XR.sans(16, .semibold))
                        Spacer(minLength: 0)
                        Button { showWorkspaceInfo.toggle() } label: {
                            HStack(spacing: 4) {
                                Text("Подробнее").font(XR.sans(12, .medium))
                                Image(systemName: "chevron.right").font(XR.sans(9, .semibold))
                            }
                        }
                        .buttonStyle(ControlStyle(.quiet, compact: true))
                        .popover(isPresented: $showWorkspaceInfo, arrowEdge: .bottom) {
                            workspaceInfo
                        }
                    }
                    .frame(height: 29)
                    workspacePanel.frame(height: tileHeight * 2 + 12)
                }
                .frame(width: max(245, width * 0.29))
            }
        }
    }

    private func heroCard(width: CGFloat, height: CGFloat) -> some View {
        let state = heroState
        let mode = monitor.deviceMode
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            hardwareSummary.padding(.bottom, 15)

            Text(state.title)
                .font(XR.sans(width < 900 ? 28 : 32, .bold))
                .tracking(-0.9)
                .fixedSize(horizontal: false, vertical: true)
            Text(state.description)
                .font(XR.sans(14))
                .lineSpacing(3)
                .foregroundStyle(XR.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 7)

            HStack(spacing: 10) {
                Button(action: state.action) {
                    Label(state.buttonTitle, systemImage: state.icon)
                }
                .buttonStyle(ControlStyle(.primary))
                .disabled(runner.isRunning)
                if mode == .disconnected && monitor.workspace.hostToolsReady {
                    Button { selectedTab = .wizard } label: {
                        HStack(spacing: 8) {
                            Text("Первая установка")
                            Image(systemName: "arrow.right").font(XR.sans(11, .semibold))
                        }
                    }
                    .buttonStyle(ControlStyle())
                }
            }
            .padding(.top, 21)
        }
        .frame(width: width * 0.545, alignment: .leading)
        .padding(.leading, 32)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .background {
            ZStack(alignment: .trailing) {
                LinearGradient(colors: [Color(rgb: 0x222629), Color(rgb: 0x1B1F22), Color(rgb: 0x12191B)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                DeviceStage(mode: mode)
                    .frame(width: width * 0.42)
                    .accessibilityHidden(true)
            }
            .clipShape(shape)
            .allowsHitTesting(false)
        }
        .panel(radius: 19)
        .shadow(color: .black.opacity(0.13), radius: 8, y: 4)
    }

    private var hardwareSummary: some View {
        HStack(spacing: 10) {
            Image(systemName: "cpu")
                .font(XR.sans(14, .medium))
                .foregroundStyle(monitor.deviceMode == .disconnected ? XR.mint : monitor.deviceMode.badgeColor)
            switch monitor.deviceMode {
            case .normal(_, let name, let version, let build):
                Text(name ?? "iPhone XR").truncationMode(.middle)
                if let version {
                    VerticalRule()
                    Text("iOS \(version)").fixedSize()
                }
                if let build { Text(build).foregroundStyle(XR.muted).fixedSize() }
            case .dfu(_, let pwned, let tag):
                Text("CPID \(monitor.usbDevice?.cpid ?? "8020")")
                VerticalRule()
                Text("05ac:1227")
                if pwned, let tag { Text(tag).foregroundStyle(XR.muted) }
            case .recovery, .restoreOS, .disconnected:
                Text("A12 Bionic")
                VerticalRule()
                Text("iOS 18.7.12")
                Text("22H390").foregroundStyle(XR.muted)
            }
        }
        .lineLimit(1)
        .font(XR.mono(11.5, .medium))
        .foregroundStyle(XR.secondary)
    }

    private struct HeroState {
        let title: String
        let description: String
        let buttonTitle: String
        let icon: String
        let action: () -> Void
    }

    private var heroState: HeroState {
        if !monitor.workspace.hostToolsReady {
            return HeroState(
                title: "Подготовьте Mac",
                description: "В tools/host/darwin-arm64 не хватает компонентов. Соберите утилиты для работы с iPhone.",
                buttonTitle: "Собрать утилиты", icon: "hammer",
                action: { runSetupMacOS() }
            )
        }

        switch monitor.deviceMode {
        case .dfu(_, let pwned, _):
            if monitor.workspace.restoreComplete && monitor.workspace.ticketExists {
                return HeroState(
                    title: "Загрузка iOS 18.7.12",
                    description: pwned
                        ? "Устройство в Pwned DFU. AP-тикет сохранён. Можно загрузить iOS без стирания данных."
                        : "Устройство в DFU. Запускайте загрузку, если iPhone уже подготовлен через RP2350.",
                    buttonTitle: "Загрузить iOS", icon: "power",
                    action: { runNormalBoot() }
                )
            }
            return HeroState(
                title: "Первая установка",
                description: "В рабочей папке нет записи о завершённом восстановлении или AP-тикета. Откройте мастер установки.",
                buttonTitle: "К установке", icon: "arrow.right",
                action: { selectedTab = .wizard }
            )
        case .normal:
            return HeroState(
                title: "Включите твики",
                description: "После загрузки iOS модуль lhook отключён. Включение твиков и VPN-хуков перезапустит SpringBoard.",
                buttonTitle: "Включить твики", icon: "switch.2",
                action: { runTweaksEnable() }
            )
        case .recovery:
            return HeroState(
                title: "iPhone в режиме Recovery",
                description: "Откройте таймер для перехода в DFU или выйдите из Recovery с помощью кнопки вверху.",
                buttonTitle: "Открыть DFU-таймер", icon: "timer",
                action: { showDFUAssistant = true }
            )
        case .restoreOS:
            return HeroState(
                title: "Установка Userland",
                description: "Рамдиск активен. Можно установить Procursus, ElleKit, Sileo и Dropbear.",
                buttonTitle: "Установить Userland", icon: "shippingbox",
                action: { runInstallUserland() }
            )
        case .disconnected:
            return HeroState(
                title: "Подключите iPhone XR",
                description: "Используйте кабель USB-A → Lightning или RP2350. Для запуска iOS переведите iPhone в Pwned DFU.",
                buttonTitle: "Открыть DFU-таймер", icon: "timer",
                action: { showDFUAssistant = true }
            )
        }
    }

    private func quickActions(height: CGFloat) -> some View {
        let ticket = monitor.workspace.ticketExists
        let normal = monitor.deviceMode.isNormal
        let dfu = monitor.deviceMode.isDFU
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            actionTile("Загрузить iOS", icon: "power",
                       detail: !ticket ? "Нужен AP-тикет" : (dfu ? "Tethered Boot" : "Нужен Pwned DFU"),
                       hint: "Загрузка iOS 18.7.12 из Pwned DFU без стирания данных.",
                       height: height, available: ticket && dfu) {
                runNormalBoot()
            }
            actionTile("Включить твики", icon: "switch.2",
                       detail: normal ? "lhook и перезапуск" : "Нужен режим Normal iOS",
                       hint: "Включить lhook и перезапустить системные службы и SpringBoard.",
                       height: height, available: normal) {
                runTweaksEnable()
            }
            actionTile("Загрузить SSHRD", icon: "terminal",
                       detail: !ticket ? "Нужен AP-тикет" : (dfu ? "SSH-рамдиск" : "Нужен Pwned DFU"),
                       hint: "Загрузка SSH-рамдиска для установки Userland или бэкапа /mnt2.",
                       height: height, available: ticket && dfu) {
                runSSHRDBoot(preRestore: !monitor.workspace.restoreComplete)
            }
            actionTile("Финализация", icon: "checkmark.seal",
                       detail: normal ? (offlineFinalize ? "Офлайн, без VPN" : "Онлайн, APT") : "Нужен режим Normal iOS",
                       hint: "Проверка APT, установка ldid, tweaksign, PreferenceLoader и системного Sileo.",
                       height: height, available: normal) {
                runFinalize(apply: true)
            }
        }
    }

    private func actionTile(
        _ title: String, icon: String, detail: String, hint: String,
        height: CGFloat, available: Bool, action: @escaping () -> Void
    ) -> some View {
        let enabled = available && !runner.isRunning
        return Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(XR.sans(17, .medium))
                    .foregroundStyle(enabled ? XR.mint : XR.muted)
                    .frame(width: 36, height: 36)
                    .background((enabled ? XR.mint : .white).opacity(enabled ? 0.09 : 0.045),
                                in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(XR.sans(14, .semibold))
                        .foregroundStyle(enabled ? XR.text : XR.secondary)
                    Text(detail).font(XR.sans(12)).foregroundStyle(enabled ? XR.secondary : XR.muted)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: available ? "arrow.up.right" : "lock")
                    .font(XR.sans(11, .semibold))
                    .foregroundStyle(enabled ? XR.secondary : XR.muted.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        }
        .buttonStyle(ControlStyle(.tile))
        .disabled(!enabled)
        .help(hint)
    }

    private var workspacePanel: some View {
        let workspace = monitor.workspace
        return VStack(spacing: 0) {
            workspaceRow("Утилиты macOS", icon: "hammer", ready: workspace.hostToolsReady)
            Hairline()
            workspaceRow("AP-тикет", icon: "ticket", ready: workspace.ticketExists)
            Hairline()
            workspaceRow("Восстановление", icon: "arrow.counterclockwise", ready: workspace.restoreComplete)
            Hairline()
            workspaceRow("Бэкап активации", icon: "externaldrive", ready: workspace.hasFullActivationBackup,
                         count: "\(workspace.activationFilesCount)/4")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .panel()
    }

    private func workspaceRow(_ label: String, icon: String, ready: Bool, count: String? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(XR.muted).frame(width: 16)
            Text(label).font(XR.sans(12.5, .medium))
            Spacer()
            if let count {
                Text(count).font(XR.mono(11, .medium)).foregroundStyle(XR.secondary)
            }
            Image(systemName: ready ? "checkmark.circle.fill" : "minus.circle")
                .font(XR.sans(14))
                .foregroundStyle(ready ? XR.mint : XR.muted.opacity(0.7))
                .accessibilityLabel(ready ? "Готово" : "Нет")
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var workspaceInfo: some View {
        let workspace = monitor.workspace
        return VStack(alignment: .leading, spacing: 13) {
            Text("Рабочая среда").font(XR.sans(15, .semibold))
            Hairline()
            infoRow("Каталог", monitor.repoRoot.path)
            infoRow("ECID", workspace.ticketECID ?? "—")
            infoRow("SHA-384 тикета", workspace.ticketSHA384Prefix.map { "\($0)…" } ?? "—")
            infoRow("Ключ SSH", workspace.sshKeyPresent ? "~/.ssh/xra1n-xr" : "Нет")
            infoRow("Bootset", workspace.normalBootsetReady ? "Готов" : "Нет")
        }
        .padding(18)
        .frame(width: 380)
        .background(XR.panel)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(label).foregroundStyle(XR.secondary).frame(width: 100, alignment: .leading)
            Text(value)
                .font(XR.mono(12))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Installation

    private var wizardView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Пошаговая установка").font(XR.sans(21, .semibold))
                Spacer()
                Text("iPhone XR   /   iOS 18.7.12").font(XR.mono(11.5, .medium)).foregroundStyle(XR.muted)
            }
            .padding(.bottom, 6)

            wizardRow(
                number: "01",
                title: "Проверка окружения macOS",
                detail: "Проверка img4, idevicerestore, usbliter8ctl, libirecovery, libimobiledevice и usbmuxd.",
                done: monitor.workspace.hostToolsReady
            ) {
                Button("Проверить") { runHostCheck() }
                    .buttonStyle(ControlStyle(.secondary, compact: true))
                    .disabled(runner.isRunning)
                Button("Собрать") { runSetupMacOS() }
                    .buttonStyle(ControlStyle(.accent, compact: true))
                    .disabled(runner.isRunning)
            }

            wizardRow(
                number: "02",
                title: "Бэкап активации до сброса",
                detail: "Необязательно. Сохраните тикет без стирания, загрузите SSHRD и скопируйте четыре файла активации с /mnt2.",
                done: monitor.workspace.hasFullActivationBackup
            ) {
                Button("Тикет") { runCaptureTicketOnly() }
                    .buttonStyle(ControlStyle(.secondary, compact: true))
                    .disabled(runner.isRunning)
                Button("SSHRD") { runSSHRDBoot(preRestore: true) }
                    .buttonStyle(ControlStyle(.secondary, compact: true))
                    .disabled(runner.isRunning || !monitor.workspace.ticketExists)
                Button("Сохранить") { runBackupActivation() }
                    .buttonStyle(ControlStyle(.accent, compact: true))
                    .disabled(runner.isRunning)
            }

            wizardRow(
                number: "03",
                title: "Erase Restore iOS 18.7.12 (22H390)",
                detail: "Полное стирание данных. Подготовка IPSW, сохранение AP-тикета и прошивка из Pwned DFU.",
                done: monitor.workspace.restoreComplete, destructive: true
            ) {
                Button("Только CFW") { runRestorePrepareOnly() }
                    .buttonStyle(ControlStyle(.secondary, compact: true))
                    .disabled(runner.isRunning)
                if monitor.workspace.cfwPrepared {
                    Button("С готовой CFW") { confirmReuseRestore = true }
                        .help("Erase Restore с уже подготовленной CFW. Стирает все данные.")
                        .buttonStyle(ControlStyle(.destructive, compact: true))
                        .disabled(runner.isRunning)
                }
                Button("Erase Restore") { confirmEraseRestore = true }
                    .buttonStyle(ControlStyle(.destructive, compact: true))
                    .disabled(runner.isRunning)
            }

            wizardRow(
                number: "04",
                title: "SSHRD и установка Userland",
                detail: "Загрузите SSHRD из Pwned DFU и установите Procursus, ElleKit, Sileo и Dropbear.",
                done: monitor.workspace.sshKeyPresent && monitor.workspace.sshrdBootsetReady
            ) {
                Button("SSHRD") { runSSHRDBoot(preRestore: false) }
                    .buttonStyle(ControlStyle(.secondary, compact: true))
                    .disabled(runner.isRunning || !monitor.workspace.ticketExists)
                Button("Userland") { runInstallUserland() }
                    .buttonStyle(ControlStyle(.accent, compact: true))
                    .disabled(runner.isRunning)
                if monitor.workspace.hasFullActivationBackup {
                    Button("Активация") { runRestoreActivation() }
                        .buttonStyle(ControlStyle(.secondary, compact: true))
                        .disabled(runner.isRunning)
                }
            }

            wizardRow(
                number: "05",
                title: "Tethered Boot (Normal iOS)",
                detail: "Загрузка iOS 18.7.12 из Pwned DFU. Повторяйте после каждой перезагрузки.",
                done: monitor.workspace.normalBootsetReady && monitor.deviceMode.isNormal
            ) {
                Button("Bootset") { runNormalPrepareOnly() }
                    .buttonStyle(ControlStyle(.secondary, compact: true))
                    .disabled(runner.isRunning || !monitor.workspace.ticketExists)
                Button("Boot iOS") { runNormalBoot() }
                    .buttonStyle(ControlStyle(.accent, compact: true))
                    .disabled(runner.isRunning || !monitor.workspace.ticketExists)
            }

            wizardRow(
                number: "06",
                title: "Финализация и активация твиков",
                detail: "Настройка APT и Sileo, установка ldid, tweaksign и PreferenceLoader, включение lhook.",
                done: finalizeVerified
            ) {
                Button("Проверка") { runFinalize(apply: false) }
                    .buttonStyle(ControlStyle(.secondary, compact: true))
                    .disabled(runner.isRunning)
                Button(offlineFinalize ? "Офлайн" : "Онлайн") { runFinalize(apply: true) }
                    .buttonStyle(ControlStyle(.accent, compact: true))
                    .disabled(runner.isRunning)
                Button("lhook") { runTweaksEnable() }
                    .buttonStyle(ControlStyle(.secondary, compact: true))
                    .disabled(runner.isRunning)
            }
        }
    }

    private func wizardRow<Actions: View>(
        number: String, title: String, detail: String,
        done: Bool, destructive: Bool = false,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(spacing: 15) {
            ZStack {
                Circle().fill(done ? XR.mint.opacity(0.10) : .white.opacity(0.04))
                Circle().strokeBorder(done ? XR.mint.opacity(0.24) : XR.line)
                if done {
                    Image(systemName: "checkmark").font(XR.sans(13, .bold)).foregroundStyle(XR.mint)
                } else {
                    Text(number).font(XR.mono(12, .semibold)).foregroundStyle(XR.secondary)
                }
            }
            .frame(width: 32, height: 32)
            .accessibilityLabel(done ? "Шаг \(number) выполнен" : "Шаг \(number)")
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(XR.sans(14, .semibold))
                Text(detail)
                    .font(XR.sans(12))
                    .foregroundStyle(destructive ? XR.red : XR.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 7) { actions() }
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(minHeight: 76)
        .panel()
    }

    // MARK: - Utilities

    private var utilitiesView: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(spacing: 13) {
                HStack(spacing: 18) {
                    Text("Установка .ipa").font(XR.sans(21, .semibold))
                    Spacer()
                    OptionSwitch(label: "Без песочницы", isOn: $ipaNoSandbox)
                    OptionSwitch(label: "Respring", isOn: $ipaRespring)
                }
                ipaDropZone
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Инструменты устройства").font(XR.sans(16, .semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    utility("Root SSH в Terminal", icon: "terminal") { openSSHTerminal() }
                    utility("TrollStore Lite", icon: "shippingbox") { runInstallTrollStoreLite() }
                    utility("Статус lhook", icon: "waveform.path.ecg") { runTweaksStatus() }
                    utility("Respring", icon: "arrow.triangle.2.circlepath") { runRespring() }
                    utility("Выйти из Recovery", icon: "arrow.uturn.backward.circle") { runExitRecovery() }
                    utility("Открыть папку", icon: "folder", allowWhileRunning: true) {
                        NSWorkspace.shared.open(monitor.repoRoot)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Параметры").font(XR.sans(16, .semibold))
                VStack(spacing: 13) {
                    HStack(spacing: 22) {
                        OptionSwitch(label: "Офлайн-финализация (GitHub, без VPN)", isOn: $offlineFinalize)
                        VerticalRule()
                        OptionSwitch(label: "DCSD Serial (--serial)", isOn: $useSerialDCSD)
                        Spacer()
                    }
                    Hairline()
                    HStack(spacing: 12) {
                        Image(systemName: "folder").foregroundStyle(XR.muted)
                        Text(monitor.repoRoot.path)
                            .font(XR.mono(12))
                            .foregroundStyle(XR.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(monitor.repoRoot.path)
                        Spacer()
                        Button("Изменить…") { pickRepoFolder() }
                            .buttonStyle(ControlStyle(.secondary, compact: true))
                            .disabled(runner.isRunning)
                    }
                }
                .padding(16)
                .panel()
            }
        }
    }

    private var ipaDropZone: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 20) {
            Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "square.and.arrow.down")
                .font(XR.sans(27, .medium))
                .foregroundStyle(XR.mint)
                .frame(width: 62, height: 62)
                .background(XR.mint.opacity(0.085), in: RoundedRectangle(cornerRadius: 16))
                .scaleEffect(isDropTargeted && !reduceMotion ? 1.08 : 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(isDropTargeted ? "Отпустите файл для установки" : "Перетащите файл .ipa сюда")
                    .font(XR.sans(17, .semibold))
                Text("Локальная распаковка, подпись Mach-O через ldid и регистрация в uicache.")
                    .font(XR.sans(12)).foregroundStyle(XR.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 8) {
                Button { pickAndInstallIPA() } label: {
                    Text("Выбрать .ipa…").frame(width: 152)
                }
                .buttonStyle(ControlStyle(.primary))
                Button {
                    runIPACmd(["--list"], title: "Список /var/jb/Applications")
                } label: {
                    Text("Список приложений").frame(width: 152)
                }
                .buttonStyle(ControlStyle())
                .help("Список /var/jb/Applications")
            }
            .disabled(runner.isRunning)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background(shape.fill(XR.mint.opacity(isDropTargeted ? 0.105 : 0.015)))
        .overlay {
            shape.strokeBorder(XR.mint.opacity(isDropTargeted ? 0.9 : 0.32),
                               style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: [5, 5]))
                .allowsHitTesting(false)
        }
        .panel(radius: 16)
        .animation(XR.hover, value: isDropTargeted)
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleIPADrop(providers)
        }
    }

    private func utility(
        _ title: String, icon: String, allowWhileRunning: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon).foregroundStyle(XR.secondary).frame(width: 18)
                Text(title).font(XR.sans(13, .medium))
                Spacer()
                Image(systemName: "arrow.up.right").font(XR.sans(10, .semibold)).foregroundStyle(XR.muted)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48)
            .opacity(runner.isRunning && !allowWhileRunning ? 0.5 : 1)
        }
        .buttonStyle(ControlStyle(.tile))
        .disabled(runner.isRunning && !allowWhileRunning)
    }

    // MARK: - Command Dispatchers

    private func serialFlag() -> [String] {
        useSerialDCSD ? ["--serial"] : []
    }

    private func runPython(
        _ script: String,
        args: [String] = [],
        title: String,
        stages: Int? = nil,
        onComplete: (@MainActor (Int32) -> Void)? = nil
    ) {
        showConsole = true
        let spec = XRa1nCommandSpec(
            title: title,
            executable: "python3",
            arguments: ["-u", script] + args,
            workingDirectory: monitor.repoRoot,
            expectedStages: stages
        )
        runner.run(spec, onComplete: onComplete)
    }

    private func runShell(_ script: String, args: [String] = [], title: String, stages: Int? = nil) {
        showConsole = true
        let spec = XRa1nCommandSpec(
            title: title,
            executable: "/bin/bash",
            arguments: [script] + args,
            workingDirectory: monitor.repoRoot,
            expectedStages: stages
        )
        runner.run(spec)
    }

    private func runHostCheck() {
        runPython("host_tools.py", args: ["--check"], title: "Проверка macOS host-утилит", stages: 1)
    }

    private func runSetupMacOS() {
        runShell("tools/setup-macos.sh", title: "Сборка macOS host-утилит", stages: 6)
    }

    private func runCaptureTicketOnly() {
        runPython("run_sshrd_boot.py", args: ["--capture-ticket-only"], title: "Захват тикета (без стирания)", stages: 3)
    }

    private func runSSHRDBoot(preRestore: Bool) {
        var args = ["--boot"]
        if preRestore { args.append("--pre-restore") }
        args.append(contentsOf: serialFlag())
        runPython("run_sshrd_boot.py", args: args, title: preRestore ? "Загрузка SSHRD (pre-restore)" : "Загрузка SSHRD", stages: 14)
    }

    private func runBackupActivation() {
        runPython("activation/backup_activation_mnt2.py", title: "Бэкап записей активации (/mnt2)", stages: 6)
    }

    private func runRestoreActivation() {
        runPython("activation/restore_activation_mnt2.py", title: "Восстановление активации (/mnt2)", stages: 6)
    }

    private func runRestorePrepareOnly() {
        runPython("run_restore.py", args: ["--prepare-only"] + serialFlag(), title: "Подготовка CFW для Restore", stages: 6)
    }

    private func runEraseRestore(reusePrepared: Bool) {
        var args: [String] = []
        if reusePrepared { args.append("--reuse-prepared") }
        args.append(contentsOf: serialFlag())
        runPython("run_restore.py", args: args, title: "Erase Restore iOS 18.7.12", stages: 20)
    }

    private func runInstallUserland() {
        runPython("install_sshrd_userland.py", args: ["--install"], title: "Установка Procursus + Userland", stages: 18)
    }

    private func runNormalPrepareOnly() {
        runPython("run_normal_boot.py", args: serialFlag(), title: "Сборка normal bootset", stages: 5)
    }

    private func runNormalBoot() {
        runPython("run_normal_boot.py", args: ["--boot"] + serialFlag(), title: "Tethered Boot (Normal iOS)", stages: 15)
    }

    private func runFinalize(apply: Bool) {
        let onDone: @MainActor (Int32) -> Void = { code in
            if code == 0 { finalizeVerified = true }
        }
        if apply && offlineFinalize {
            runPython("tools/xra1n-finalize-offline.py", args: ["--apply"], title: "Финализация Offline (без VPN)", stages: 10, onComplete: onDone)
        } else {
            runPython("tools/xra1n-finalize.py", args: [apply ? "--apply" : "--check"], title: apply ? "Финализация Online" : "Проверка финализации", stages: 8, onComplete: onDone)
        }
    }

    private func runTweaksEnable() {
        runShell("tools/xra1n-tweaks.sh", args: ["--enable"], title: "Включение твиков (lhook + reload)", stages: 3)
    }

    private func runTweaksStatus() {
        runShell("tools/xra1n-tweaks.sh", args: ["--status"], title: "Статус lhook и приложений")
    }

    private func runRespring() {
        runShell("tools/xra1n-tweaks.sh", args: ["--respring"], title: "Перезапуск SpringBoard")
    }

    private func runInstallTrollStoreLite() {
        runShell("tools/xra1n-tweaks.sh", args: ["--install-trollstore"], title: "Установка TrollStore Lite", stages: 5)
    }

    private func runExitRecovery() {
        showConsole = true
        let spec = XRa1nCommandSpec(
            title: "Выход из Recovery (irecovery -n)",
            executable: "irecovery",
            arguments: ["-n"],
            workingDirectory: monitor.repoRoot,
            expectedStages: 1
        )
        runner.run(spec)
    }

    private func runIPACmd(_ args: [String], title: String) {
        runPython("tools/install-ipa.py", args: args, title: title, stages: 6)
    }

    private func pickAndInstallIPA() {
        let panel = NSOpenPanel()
        panel.title = "Выбери .ipa для установки на XR"
        panel.allowedContentTypes = [
            UTType(filenameExtension: "ipa", conformingTo: .zip),
            UTType(filenameExtension: "ipa", conformingTo: .data),
            .zip,
            .data,
        ].compactMap { $0 }
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            if url.pathExtension.lowercased() == "ipa" {
                installIPA(at: url)
            } else {
                showConsole = true
                runner.appendLog("[!] Нужен файл .ipa (выбран: \(url.lastPathComponent))", level: .warning)
            }
        }
    }

    private func handleIPADrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            let resolvedURL: URL?
            if let url = item as? URL {
                resolvedURL = url
            } else if let data = item as? Data {
                resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
            } else if let str = item as? String {
                resolvedURL = URL(string: str)
            } else {
                resolvedURL = nil
            }
            Task { @MainActor in
                guard let url = resolvedURL else {
                    showConsole = true
                    runner.appendLog("[!] Не удалось прочитать перетащенный файл: \(error?.localizedDescription ?? "неизвестный формат")", level: .error)
                    return
                }
                if url.pathExtension.lowercased() == "ipa" {
                    installIPA(at: url)
                } else {
                    showConsole = true
                    runner.appendLog("[!] Нужен файл .ipa (получен: \(url.lastPathComponent))", level: .warning)
                }
            }
        }
        return true
    }

    private func installIPA(at url: URL) {
        var args: [String] = []
        if ipaNoSandbox { args.append("--no-sandbox") }
        if ipaRespring { args.append("--respring") }
        args.append(url.path)
        runIPACmd(args, title: "Установка \(url.lastPathComponent)")
    }

    private func openSSHTerminal() {
        let repoEscaped = monitor.repoRoot.path.replacingOccurrences(of: "'", with: "'\\''")
        let workDir = monitor.repoRoot.appendingPathComponent("work")
        let cmdFile = workDir.appendingPathComponent("xra1n-open-ssh.command")
        let script = """
        #!/bin/bash
        export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
        cd '\(repoEscaped)' || exit 1
        exec ./tools/ssh-normal.sh
        """
        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            try script.write(to: cmdFile, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cmdFile.path)
            let ok = NSWorkspace.shared.open(cmdFile)
            showConsole = true
            if ok {
                runner.appendLog("[+] Открыт Terminal с ./tools/ssh-normal.sh", level: .success)
            } else {
                runner.appendLog("[!] Не удалось открыть Terminal для \(cmdFile.path)", level: .error)
            }
        } catch {
            showConsole = true
            runner.appendLog("[!] Не удалось создать скрипт SSH: \(error.localizedDescription)", level: .error)
        }
    }

    private func pickRepoFolder() {
        let panel = NSOpenPanel()
        panel.title = "Выбери папку XRa1n-macOS"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = monitor.repoRoot
        if panel.runModal() == .OK, let url = panel.url {
            monitor.setRepoRoot(url)
            runner.appendLog("[+] Рабочий каталог обновлён: \(url.path)", level: .success)
        }
    }
}

private extension AppTab {
    var icon: String {
        switch self {
        case .dashboard: "play.fill"
        case .wizard: "arrow.down.to.line"
        case .utilities: "wrench.and.screwdriver"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .dashboard: "1"
        case .wizard: "2"
        case .utilities: "3"
        }
    }
}

private struct DeviceStage: View {
    let mode: DeviceMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var connected: Bool { mode != .disconnected }
    private var tint: Color { connected ? mode.badgeColor : XR.mint }

    var body: some View {
        GeometryReader { geo in
            let height = min(260, geo.size.height - 59)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2 - 9)
            ZStack {
                InstrumentField(tint: tint)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                 .init(color: .white, location: 0.18),
                                                 .init(color: .white, location: 0.82),
                                                 .init(color: .clear, location: 1)],
                                         startPoint: .leading, endPoint: .trailing))
                LightningPlug()
                    .frame(width: 16, height: 74)
                    .position(x: center.x, y: center.y + height / 2 + (connected ? 26 : 46))
                XRPhone(height: height, tint: tint) {
                    screen
                        .foregroundStyle(tint)
                        .shadow(color: tint.opacity(0.35), radius: 11)
                }
                .position(center)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: mode)
        }
    }

    @ViewBuilder private var screen: some View {
        switch mode {
        case .disconnected:
            Ra1nMark().frame(width: 35, height: 35)
        case .normal(_, _, let version, _):
            readout("checkmark.circle", text: version.map { "iOS \($0)" } ?? "iOS")
        case .recovery:
            readout("laptopcomputer", text: "Recovery")
        case .dfu(_, let pwned, _):
            readout(pwned ? "lock.open" : "cpu", text: pwned ? "Pwned DFU" : "DFU")
        case .restoreOS:
            readout("terminal", text: "SSHRD")
        }
    }

    private func readout(_ symbol: String, text: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(XR.sans(25, .medium))
            Text(text).font(XR.mono(10, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

private struct LightningPlug: View {
    var body: some View {
        Canvas { context, size in
            let metal = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(rgb: 0x7C888D), Color(rgb: 0xF5FAFC), Color(rgb: 0x89979C)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
            )
            context.fill(Path(roundedRect: CGRect(x: 3, y: 0, width: 10, height: 12), cornerRadius: 2), with: metal)
            context.fill(Path(roundedRect: CGRect(x: 4, y: 2, width: 8, height: 6), cornerRadius: 1),
                         with: .color(Color(rgb: 0x4C5357)))
            for i in 0..<8 {
                context.fill(Path(CGRect(x: CGFloat(i) + 4.2, y: 3, width: 0.6, height: 4)),
                             with: .color(Color(rgb: 0xF3CC8F)))
            }
            context.fill(Path(CGRect(x: 5, y: 29, width: 6, height: size.height - 29)), with: metal)
            context.fill(Path(roundedRect: CGRect(x: 0, y: 10, width: 16, height: 23), cornerRadius: 3), with: metal)
        }
    }
}

// MARK: - Live console

private struct ConsoleDrawer: View {
    @ObservedObject var runner: ProcessRunner
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            toolbar
            if runner.isRunning || runner.progress != nil {
                ConsoleProgress(value: runner.progress)
            } else if expanded {
                Hairline()
            }
            if expanded {
                if runner.logs.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right").font(XR.mono(12, .bold)).foregroundStyle(XR.mint)
                        Text("Здесь появится вывод команд").font(XR.mono(12)).foregroundStyle(XR.muted)
                        Spacer()
                    }
                    .padding(.horizontal, 25)
                    .padding(.top, 18)
                    .frame(height: 76, alignment: .top)
                } else {
                    logStream
                }
            }
        }
        .background(XR.terminal)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : XR.spring) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(XR.sans(10, .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Image(systemName: "terminal").font(XR.sans(14, .medium))
                    Text("Консоль").font(XR.sans(13, .semibold)).foregroundStyle(XR.text)
                    Text("\(runner.logs.count)")
                        .font(XR.mono(10.5, .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .buttonStyle(ControlStyle(.quiet, compact: true))
            .accessibilityValue(expanded ? "Развёрнута" : "Свёрнута")
            .fixedSize()

            VerticalRule()
            if runner.isRunning {
                StatusLight(color: XR.cyan)
            }
            Text(runner.statusMessage)
                .font(XR.sans(12, .medium))
                .foregroundStyle(statusColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(runner.statusMessage)
            Spacer(minLength: 0)
            if runner.isRunning {
                if let progress = runner.progress {
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(XR.mono(11, .medium)).foregroundStyle(XR.cyan)
                }
                Button { runner.cancel() } label: {
                    Label("Остановить", systemImage: "stop.fill")
                }
                .buttonStyle(ControlStyle(.destructive, compact: true))
                .fixedSize()
            }
            HStack(spacing: 3) {
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(runner.fullLogText(), forType: .string)
                } label: {
                    Label(copied ? "Скопировано" : "Копировать", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Button { runner.clearLogs() } label: {
                    Label("Очистить", systemImage: "trash")
                }
            }
            .buttonStyle(ControlStyle(.quiet, compact: true))
            .disabled(runner.logs.isEmpty)
            .fixedSize()
        }
        .padding(.horizontal, 17)
        .frame(height: 47)
        .background(Color(rgb: 0x171A1D))
    }

    private var logStream: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(runner.logs) { line in
                        ConsoleLine(line: line).id(line.id)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .frame(height: 158)
            // The runner caps the log at 2,000 entries. IDs still change at the cap.
            .onChange(of: runner.logs.last?.id, initial: true) { _, lastID in
                if let lastID { proxy.scrollTo(lastID, anchor: .bottom) }
            }
        }
    }

    private var statusColor: Color {
        if runner.isRunning { return XR.cyan }
        if runner.lastExitCode == 0 { return XR.mint }
        if runner.lastExitCode != nil { return XR.red }
        return XR.secondary
    }
}

private struct ConsoleLine: View {
    let line: LogLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(line.timestamp).font(XR.mono(11)).foregroundStyle(XR.muted)
            Text(line.level.badge)
                .font(XR.mono(10, .semibold))
                .foregroundStyle(line.level.tint)
                .frame(width: 40, height: 17)
                .background(line.level.tint.opacity(0.105), in: RoundedRectangle(cornerRadius: 4))
            Text(verbatim: line.text)
                .font(XR.mono(12))
                .foregroundStyle(line.level == .plain ? XR.secondary : XR.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ConsoleProgress: View {
    let value: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(XR.line)
                if let value {
                    Rectangle()
                        .fill(LinearGradient(colors: [XR.cyan, XR.mint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: width * min(1, max(0, value)))
                        .animation(reduceMotion ? nil : XR.spring, value: value)
                } else {
                    IndeterminateBar(width: width, reduceMotion: reduceMotion)
                }
            }
        }
        .frame(height: 3)
        .clipped()
        .accessibilityHidden(true)
    }

    // Each indeterminate interval gets a fresh animation, even if the previous
    // command left a completed progress bar in place.
    private struct IndeterminateBar: View {
        let width: CGFloat
        let reduceMotion: Bool
        @ViewState private var sweeping = false

        var body: some View {
            Rectangle()
                .fill(LinearGradient(colors: [.clear, XR.cyan, .clear],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: width * 0.4)
                .offset(x: width * (reduceMotion ? 0.3 : sweeping ? 1 : -0.4))
                .onAppear {
                    if !reduceMotion {
                        withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) {
                            sweeping = true
                        }
                    }
                }
        }
    }
}
