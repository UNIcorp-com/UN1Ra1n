import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case ru, en

    var id: String { rawValue }
    static let storageKey = "XRa1nAppLanguage"
    static let systemDefault: Self = Locale.preferredLanguages.first?.lowercased().hasPrefix("ru") == true ? .ru : .en

    subscript(_ text: LocalizedText) -> String {
        self == .ru ? text.ru : text.en
    }
}

// Resolve at display time so even a running command can change languages.
struct LocalizedText: Sendable {
    let ru: String
    let en: String

    init(_ ru: String, _ en: String) {
        self.ru = ru
        self.en = en
    }

    init(verbatim: String) {
        self.init(verbatim, verbatim)
    }

    // MARK: - Language and window controls

    static let language = Self("Язык", "Language")
    static let english = Self("Английский", "English")
    static let russian = Self("Русский", "Russian")
    static let dfuTimer = Self("DFU-таймер", "DFU Timer")
    static let refresh = Self("Обновить", "Refresh")
    static let refreshShortcut = Self("Обновить (⌘R)", "Refresh (⌘R)")
    static let exitRecovery = Self("Выйти из восстановления", "Exit Recovery")
    static let usbID = Self("ID USB", "USB ID")
    static let pollingPaused = Self(
        "Опрос USB приостановлен до завершения команды.",
        "USB polling is paused until the command finishes."
    )
    static let connectViaUSB = Self(
        "Подключите iPhone XR через USB-A → Lightning или RP2350",
        "Connect your iPhone XR using USB-A → Lightning or RP2350"
    )
    static let notPatched = Self("не пропатчен USBLiter8", "not patched by USBLiter8")
    static let noLockdown = Self(
        "Устройство USB без lockdownd (SSHRD / Restore OS)",
        "USB device without lockdownd (SSHRD / Restore OS)"
    )

    static func savedTicket(_ ecid: String) -> Self {
        Self("USB не подключён • сохранённый тикет ECID \(ecid)", "USB disconnected • saved ticket ECID \(ecid)")
    }

    // MARK: - Restore confirmations

    static let confirmErase = Self("Стереть и восстановить iPhone?", "Erase and restore iPhone?")
    static let confirmReuse = Self("Стереть iPhone с готовой CFW?", "Erase iPhone using the prepared CFW?")
    static let cancel = Self("Отмена", "Cancel")
    static let eraseAndRestore = Self("Стереть и прошить", "Erase and Restore")
    static let eraseWarning = Self(
        "Все данные на iPhone XR будут удалены. Будет установлена iOS 18.7.12 (22H390) с сохранением AP-тикета. Убедитесь, что у вас есть бэкап активации и iPhone в режиме Pwned DFU.",
        "This erases all data on your iPhone XR and installs iOS 18.7.12 (22H390), saving the AP ticket. Make sure you have an activation backup and your iPhone is in Pwned DFU."
    )
    static let reuseWarning = Self(
        "Все данные на iPhone будут удалены. Для восстановления будет использована готовая прошивка из work/cfw без повторного патчинга (--reuse-prepared).",
        "This erases all data on your iPhone and restores it using the firmware in work/cfw without patching it again (--reuse-prepared)."
    )

    // MARK: - Dashboard

    static let quickActions = Self("Быстрые действия", "Quick Actions")
    static let workspace = Self("Рабочая среда", "Workspace")
    static let details = Self("Подробнее", "Details")
    static let firstInstall = Self("Первая установка", "First-Time Setup")
    static let prepareMac = Self("Подготовьте Mac", "Prepare your Mac")
    static let prepareMacDetail = Self(
        "В tools/host/darwin-arm64 не хватает компонентов. Соберите утилиты для работы с iPhone.",
        "Some components are missing from tools/host/darwin-arm64. Build the tools to work with your iPhone."
    )
    static let buildTools = Self("Собрать утилиты", "Build Tools")
    static let bootVersion = Self("Загрузка iOS 18.7.12", "Boot iOS 18.7.12")
    static let pwnedReady = Self(
        "Устройство в Pwned DFU. AP-тикет сохранён. Можно загрузить iOS без стирания данных.",
        "Your iPhone is in Pwned DFU. The AP ticket is saved. You can boot iOS without erasing any data."
    )
    static let dfuReady = Self(
        "Устройство в DFU. Запускайте загрузку, если iPhone уже подготовлен через RP2350.",
        "Your iPhone is in DFU. Start the boot process if you’ve already prepared it with RP2350."
    )
    static let bootIOS = Self("Загрузить iOS", "Boot iOS")
    static let firstInstallDetail = Self(
        "В рабочей папке нет записи о завершённом восстановлении или AP-тикета. Откройте мастер установки.",
        "The workspace is missing the restore completion record or the AP ticket. Open the installation wizard."
    )
    static let openInstaller = Self("К установке", "Open Installer")
    static let enableTweaks = Self("Включить твики", "Enable Tweaks")
    static let tweaksTitle = Self("Включите твики", "Enable tweaks")
    static let tweaksDetail = Self(
        "После загрузки iOS модуль lhook отключён. Включение твиков и VPN-хуков перезапустит SpringBoard.",
        "lhook is off after iOS boots. Enabling tweaks and VPN hooks will restart SpringBoard."
    )
    static let recoveryTitle = Self("iPhone в режиме восстановления", "iPhone in Recovery Mode")
    static let recoveryDetail = Self(
        "Откройте таймер для входа в DFU. Чтобы выйти из режима восстановления, нажмите кнопку вверху.",
        "Open the timer to enter DFU, or use the button above to exit Recovery."
    )
    static let openTimer = Self("Открыть DFU-таймер", "Open DFU Timer")
    static let userlandTitle = Self("Установка Userland", "Install Userland")
    static let userlandDetail = Self(
        "Рамдиск активен. Можно установить Procursus, ElleKit, Sileo и Dropbear.",
        "The ramdisk is active. You can install Procursus, ElleKit, Sileo and Dropbear."
    )
    static let installUserland = Self("Установить Userland", "Install Userland")
    static let connectPhone = Self("Подключите iPhone XR", "Connect your iPhone XR")
    static let connectPhoneDetail = Self(
        "Используйте кабель USB-A → Lightning или RP2350. Для запуска iOS переведите iPhone в Pwned DFU.",
        "Use a USB-A → Lightning cable or RP2350. To boot iOS, put your iPhone in Pwned DFU."
    )

    // MARK: - Quick actions

    static let needsTicket = Self("Нужен AP-тикет", "AP ticket required")
    static let tetheredBoot = Self("Привязанная загрузка", "Tethered boot")
    static let needsPwnedDFU = Self("Нужен Pwned DFU", "Pwned DFU required")
    static let bootHint = Self(
        "Загрузка iOS 18.7.12 из Pwned DFU без стирания данных.",
        "Boot iOS 18.7.12 from Pwned DFU without erasing data."
    )
    static let lhookRestart = Self("lhook и перезапуск", "lhook and restart")
    static let needsNormal = Self("Нужен обычный режим iOS", "Normal iOS required")
    static let tweaksHint = Self(
        "Включить lhook и перезапустить системные службы и SpringBoard.",
        "Enable lhook and restart system services and SpringBoard."
    )
    static let bootSSHRD = Self("Загрузить SSHRD", "Boot SSHRD")
    static let sshRamdisk = Self("SSH-рамдиск", "SSH ramdisk")
    static let sshrdHint = Self(
        "Загрузка SSH-рамдиска для установки Userland или бэкапа /mnt2.",
        "Boot the SSH ramdisk to install Userland or back up /mnt2."
    )
    static let finalize = Self("Финализация", "Finalize")
    static let offlineNoVPN = Self("Офлайн, без VPN", "Offline, no VPN")
    static let onlineAPT = Self("Онлайн, APT", "Online, APT")
    static let finalizeHint = Self(
        "Проверка APT, установка ldid, tweaksign, PreferenceLoader и системного Sileo.",
        "Check APT and install ldid, tweaksign, PreferenceLoader and the system version of Sileo."
    )

    // MARK: - Workspace

    static let macTools = Self("Утилиты macOS", "macOS tools")
    static let apTicket = Self("AP-тикет", "AP ticket")
    static let restore = Self("Восстановление", "Restore")
    static let activationBackup = Self("Бэкап активации", "Activation backup")
    static let ready = Self("Готово", "Ready")
    static let missing = Self("Нет", "Missing")
    static let directory = Self("Каталог", "Folder")
    static let ticketHash = Self("SHA-384 тикета", "Ticket SHA-384")
    static let sshKey = Self("Ключ SSH", "SSH key")
    static let bootset = Self("Файлы загрузки", "Bootset")
    static let bootsetReady = Self("Готовы", "Ready")

    // MARK: - Installation

    static func step(_ number: String, done: Bool) -> Self {
        done ? Self("Шаг \(number) выполнен", "Step \(number) complete") : Self("Шаг \(number)", "Step \(number)")
    }

    static let installation = Self("Пошаговая установка", "Installation Wizard")
    static let checkMac = Self("Проверка окружения macOS", "Check the macOS environment")
    static let checkMacDetail = Self(
        "Проверка img4, idevicerestore, usbliter8ctl, libirecovery, libimobiledevice и usbmuxd.",
        "Check img4, idevicerestore, usbliter8ctl, libirecovery, libimobiledevice and usbmuxd."
    )
    static let check = Self("Проверить", "Check")
    static let build = Self("Собрать", "Build")
    static let beforeErase = Self("Бэкап активации до сброса", "Back up activation before erasing")
    static let beforeEraseDetail = Self(
        "Необязательно. Сохраните тикет без стирания, загрузите SSHRD и скопируйте четыре файла активации с /mnt2.",
        "Optional. Save the ticket without erasing, boot SSHRD and copy the four activation files from /mnt2."
    )
    static let ticket = Self("Тикет", "Ticket")
    static let save = Self("Сохранить", "Back Up")
    static let restoreVersion = Self(
        "Стирание и восстановление iOS 18.7.12 (22H390)",
        "Erase and restore iOS 18.7.12 (22H390)"
    )
    static let restoreDetail = Self(
        "Полное стирание данных. Подготовка IPSW, сохранение AP‑тикета и прошивка из Pwned DFU.",
        "Erases all data. Prepares the IPSW, saves the AP ticket and restores from Pwned DFU."
    )
    static let prepareCFW = Self("Только CFW", "CFW Only")
    static let reuseCFW = Self("С готовой CFW", "Reuse CFW")
    static let reuseHint = Self(
        "Восстановить с готовой CFW. Все данные будут удалены.",
        "Restore using the prepared CFW. This erases all data."
    )
    static let sshrdAndUserland = Self("SSHRD и установка Userland", "Boot SSHRD and install Userland")
    static let sshrdAndUserlandDetail = Self(
        "Загрузите SSHRD из Pwned DFU и установите Procursus, ElleKit, Sileo и Dropbear.",
        "Boot SSHRD from Pwned DFU and install Procursus, ElleKit, Sileo and Dropbear."
    )
    static let activation = Self("Активация", "Activation")
    static let normalBoot = Self("Привязанная загрузка iOS", "Tethered Boot (Normal iOS)")
    static let normalBootDetail = Self(
        "Загрузка iOS 18.7.12 из Pwned DFU. Повторяйте после каждой перезагрузки.",
        "Boot iOS 18.7.12 from Pwned DFU. Repeat after each restart."
    )
    static let finalizeAndEnable = Self("Финализация и активация твиков", "Finalize and enable tweaks")
    static let finalizeDetail = Self(
        "Настройка APT и Sileo, установка ldid, tweaksign и PreferenceLoader, включение lhook.",
        "Configure APT and Sileo, install ldid, tweaksign and PreferenceLoader, then enable lhook."
    )
    static let verify = Self("Проверка", "Verify")
    static let offline = Self("Офлайн", "Offline")
    static let online = Self("Онлайн", "Online")

    // MARK: - Utilities and settings

    static let ipaInstall = Self("Установка .ipa", "Install IPA")
    static let noSandbox = Self("Без песочницы", "No sandbox")
    static let respring = Self("Перезапуск SpringBoard", "Respring")
    static let deviceTools = Self("Инструменты устройства", "Device Tools")
    static let rootSSH = Self("SSH в Терминале (root)", "Root SSH in Terminal")
    static let lhookStatus = Self("Статус lhook", "lhook Status")
    static let openFolder = Self("Открыть папку", "Open Folder")
    static let settings = Self("Параметры", "Settings")
    static let offlineFinalize = Self(
        "Офлайн-финализация (GitHub, без VPN)",
        "Offline finalization (GitHub, no VPN)"
    )
    static let serial = Self("Порт DCSD (--serial)", "DCSD serial (--serial)")
    static let changeFolder = Self("Изменить…", "Change…")
    static let releaseIPA = Self("Отпустите файл для установки", "Drop to install")
    static let dropIPA = Self("Перетащите файл .ipa сюда", "Drag an .ipa file here")
    static let ipaDetail = Self(
        "Локальная распаковка, подпись Mach-O через ldid и регистрация в uicache.",
        "Extracts locally, signs Mach-O files with ldid and registers the app with uicache."
    )
    static let chooseIPA = Self("Выбрать .ipa…", "Choose .ipa…")
    static let listApplications = Self("Список приложений", "List Apps")
    static let listDirectory = Self("Список /var/jb/Applications", "List /var/jb/Applications")
    static let chooseIPATitle = Self(
        "Выберите файл .ipa для установки на iPhone XR",
        "Choose an .ipa file to install on iPhone XR"
    )
    static let chooseRepoTitle = Self("Выберите папку XRa1n-macOS", "Choose the XRa1n-macOS folder")
    static let selectFolder = Self("Выбрать", "Choose")
    static let install = Self("Установить", "Install")

    static func invalidIPA(_ name: String) -> Self {
        Self("[!] Нужен файл .ipa. Получен \(name)", "[!] Expected an .ipa file. Received \(name)")
    }

    static func dropFailed(_ reason: String?) -> Self {
        Self("[!] Не удалось прочитать перетащенный файл: \(reason ?? "неизвестный формат")",
             "[!] Could not read the dropped file: \(reason ?? "unknown format")")
    }

    static func installFile(_ name: String) -> Self {
        Self("Установка \(name)", "Install \(name)")
    }

    static let terminalOpened = Self("[+] Открыт Терминал с ./tools/ssh-normal.sh", "[+] Opened Terminal with ./tools/ssh-normal.sh")

    static func terminalFailed(_ path: String) -> Self {
        Self("[!] Не удалось открыть Терминал для \(path)", "[!] Could not open Terminal for \(path)")
    }

    static func scriptFailed(_ reason: String) -> Self {
        Self("[!] Не удалось создать скрипт SSH: \(reason)", "[!] Could not create the SSH script: \(reason)")
    }

    static func directoryChanged(_ path: String) -> Self {
        Self("[+] Рабочий каталог обновлён: \(path)", "[+] Working directory updated: \(path)")
    }

    // MARK: - Console

    static let consolePlaceholder = Self("Здесь появится вывод команд", "Command output will appear here")
    static let console = Self("Консоль", "Console")
    static let expanded = Self("Развёрнута", "Expanded")
    static let collapsed = Self("Свёрнута", "Collapsed")
    static let stop = Self("Остановить", "Stop")
    static let copied = Self("Скопировано", "Copied")
    static let copy = Self("Копировать", "Copy")
    static let clear = Self("Очистить", "Clear")

    // MARK: - Command titles

    static let checkHost = Self("Проверка утилит macOS", "Check macOS tools")
    static let buildHost = Self("Сборка утилит macOS", "Build macOS tools")
    static let captureTicket = Self("Сохранение тикета без стирания", "Save ticket without erasing")
    static let sshrdBeforeRestore = Self("Загрузка SSHRD до восстановления", "Boot SSHRD before restore")
    static let sshrdBoot = Self("Загрузка SSHRD", "Boot SSHRD")
    static let backupActivation = Self("Бэкап записей активации (/mnt2)", "Back up activation records (/mnt2)")
    static let restoreActivation = Self("Восстановление активации (/mnt2)", "Restore activation records (/mnt2)")
    static let prepareRestore = Self("Подготовка CFW для восстановления", "Prepare CFW for restore")
    static let eraseVersion = Self("Стирание и восстановление iOS 18.7.12", "Erase and restore iOS 18.7.12")
    static let procursus = Self("Установка Procursus и Userland", "Install Procursus and Userland")
    static let buildBootset = Self("Сборка файлов загрузки iOS", "Build normal iOS bootset")
    static let finalizeOffline = Self("Офлайн-финализация без VPN", "Finalize offline without VPN")
    static let finalizeOnline = Self("Онлайн-финализация", "Finalize online")
    static let verifyFinalization = Self("Проверка финализации", "Verify finalization")
    static let enableLhook = Self("Включение твиков (lhook и перезапуск)", "Enable tweaks (lhook and reload)")
    static let enableLhookButton = Self("Включить lhook", "Enable lhook")
    static let checkTweaks = Self("Статус lhook и приложений", "Check lhook and app status")
    static let restartSpringBoard = Self("Перезапуск SpringBoard", "Restart SpringBoard")
    static let installTrollStore = Self("Установка TrollStore Lite", "Install TrollStore Lite")
    static let leaveRecovery = Self("Выход из режима восстановления (irecovery -n)", "Exit Recovery (irecovery -n)")

    // MARK: - DFU assistant

    static let enterDFU = Self("Вход в DFU", "Enter DFU Mode")
    static let prepare = Self("Подготовка", "Get ready")
    static let prepareDetail = Self(
        "Коротко нажмите «Громкость +», затем «Громкость −» и запустите таймер.",
        "Quickly press and release Volume Up, then Volume Down. Start the timer."
    )
    static let bothButtons = Self("Боковая и «Громкость −»", "Side and Volume Down")
    static let bothButtonsDetail = Self(
        "Удерживайте обе кнопки до конца отсчёта. Экран погаснет.",
        "Hold both buttons until the countdown ends. The screen will go black."
    )
    static let volumeDown = Self("Только «Громкость −»", "Volume Down only")
    static let volumeDownDetail = Self(
        "Отпустите боковую кнопку и удерживайте «Громкость −» до обнаружения DFU.",
        "Release the Side button and keep holding Volume Down until DFU is detected."
    )
    static let holdBoth = Self("Удерживайте обе кнопки", "Keep holding both buttons")
    static let releaseSide = Self(
        "Отпустите боковую. Держите «Громкость −»",
        "Release the Side button. Keep holding Volume Down."
    )
    static let blackScreen = Self("Экран iPhone должен оставаться чёрным.", "The iPhone screen should stay black.")
    static let pwnedDetected = Self("Pwned DFU готов", "Pwned DFU is ready")
    static let closeToContinue = Self(
        "Закройте окно, чтобы перейти к загрузке или восстановлению.",
        "Close this window to continue with boot or restore."
    )
    static let dfuDetected = Self("DFU обнаружен · 05ac:1227", "DFU detected · 05ac:1227")
    static let waitForPwned = Self(
        "Если используется RP2350 USBLiter8, дождитесь Pwned DFU.",
        "If you’re using RP2350 USBLiter8, wait for Pwned DFU."
    )
    static let cableNote = Self(
        "На Mac с Apple Silicon используйте USB-A → Lightning через хаб, переходник или RP2350. При прямом подключении USB-C → Lightning вход в DFU может прерваться.",
        "On a Mac with Apple silicon, use USB-A → Lightning via a hub, adapter or RP2350. A direct USB‑C → Lightning connection may interrupt DFU entry."
    )
    static let close = Self("Закрыть", "Close")
    static let reset = Self("Сбросить", "Reset")
    static let repeatTimer = Self("Повторить таймер", "Restart Timer")
    static let startTimer = Self("Старт таймера", "Start Timer")
    static let seconds = Self("сек", "sec")
    static let timer = Self("Таймер", "Timer")
}
