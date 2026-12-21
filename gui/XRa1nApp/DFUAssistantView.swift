import SwiftUI

struct DFUAssistantView: View {
    @ObservedObject var monitor: DeviceMonitor
    @Environment(\.dismiss) private var dismiss

    enum Phase: Int {
        case ready = 0
        case holdBoth = 1
        case holdVolDown = 2
        case detected = 3
    }

    @ViewState private var phase: Phase = .ready
    @ViewState private var remaining: Int = 5
    @ViewState private var timer: Timer?

    private let bothDuration = 5
    private let volDownDuration = 10

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var running: Bool { phase == .holdBoth || phase == .holdVolDown }
    private var tint: Color { phase == .holdVolDown ? XR.cyan : XR.mint }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "timer")
                    .font(XR.sans(19, .medium))
                    .foregroundStyle(XR.mint)
                    .frame(width: 38, height: 38)
                    .background(XR.mint.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Вход в DFU").font(XR.sans(20, .semibold))
                    Text("iPhone XR").font(XR.sans(12, .medium)).foregroundStyle(XR.secondary)
                }
                Spacer()
                DeviceBadge(mode: monitor.deviceMode)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 19)
            Hairline()

            HStack(spacing: 20) {
                phoneSchematic
                VStack(alignment: .leading, spacing: 7) {
                    stepRow(.ready, title: "Подготовка",
                            detail: "Коротко нажмите «Громкость +», затем «Громкость −» и запустите таймер.")
                    stepRow(.holdBoth, title: "Боковая и «Громкость −»",
                            detail: "Удерживайте обе кнопки до конца отсчёта. Экран погаснет.", duration: bothDuration)
                    stepRow(.holdVolDown, title: "Только «Громкость −»",
                            detail: "Отпустите боковую кнопку и удерживайте «Громкость −» до обнаружения DFU.",
                            duration: volDownDuration)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 21)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: phase)

            instruction
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            Hairline()
            footer
        }
        .frame(width: 692)
        .foregroundStyle(XR.text)
        .background(XR.canvas)
        .preferredColorScheme(.dark)
        .onAppear {
            monitor.setFastPolling(true)
            if monitor.deviceMode.isDFU { phase = .detected }
        }
        .onChange(of: monitor.deviceMode) { _, newMode in
            if newMode.isDFU {
                stopTimer()
                phase = .detected
            } else if phase == .detected {
                resetTimer()
            }
        }
        .onDisappear {
            stopTimer()
            monitor.setFastPolling(false)
        }
    }

    private var phoneSchematic: some View {
        ZStack {
            InstrumentField(tint: tint)
            XRPhone(height: 236, tint: tint, sidePressed: phase == .holdBoth, volumePressed: running) {
                if phase == .detected {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle").font(XR.sans(35, .medium))
                        Text("DFU").font(XR.mono(14, .semibold))
                    }
                    .foregroundStyle(tint)
                    .shadow(color: tint.opacity(0.40), radius: 8)
                } else {
                    CountdownDial(remaining: running ? remaining : bothDuration + volDownDuration,
                                  duration: phase == .holdBoth ? bothDuration : volDownDuration,
                                  running: running, tint: tint)
                        .id(phase)
                }
            }
        }
        .frame(width: 222, height: 278)
        .background(XR.terminal)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .panel(radius: 16)
    }

    private func stepRow(_ step: Phase, title: String, detail: String, duration: Int? = nil) -> some View {
        let active = phase == step
        let done = phase.rawValue > step.rawValue
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(alignment: .top, spacing: 11) {
            ZStack {
                Circle().fill(active ? tint : done ? XR.mint.opacity(0.13) : XR.raised)
                if done {
                    Image(systemName: "checkmark").font(XR.sans(11, .bold)).foregroundStyle(XR.mint)
                } else {
                    Text("\(step.rawValue + 1)").font(XR.mono(12, .semibold))
                        .foregroundStyle(active ? XR.ink : XR.secondary)
                }
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(XR.sans(14, .semibold))
                        .foregroundStyle(active ? XR.text : XR.secondary)
                    Spacer(minLength: 4)
                    if let duration {
                        Text("\(duration) с").font(XR.mono(12, .medium))
                            .foregroundStyle(active ? tint : XR.muted)
                    }
                }
                Text(detail)
                    .font(XR.sans(12.5))
                    .lineSpacing(2)
                    .foregroundStyle(active ? XR.text : XR.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 3)
        }
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .background(shape.fill(active ? tint.opacity(0.065) : .clear))
        .overlay(shape.strokeBorder(active ? tint.opacity(0.26) : .clear))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var instruction: some View {
        HStack(spacing: 12) {
            Image(systemName: running ? "hand.tap" : phase == .detected ? "checkmark.circle" : "cable.connector")
                .font(XR.sans(18, .medium))
                .foregroundStyle(phase == .ready ? XR.amber : tint)
                .frame(width: 24)
            if running {
                message(phase == .holdBoth ? "Удерживайте обе кнопки" : "Отпустите боковую. Держите «Громкость −»",
                        detail: "Экран iPhone должен оставаться чёрным.")
            } else if phase == .detected {
                if monitor.deviceMode.isPwnedDFU {
                    message("Pwned DFU готов", detail: "Закройте окно, чтобы перейти к загрузке или восстановлению.")
                } else {
                    message("DFU обнаружен · 05ac:1227", detail: "Если используется RP2350 USBLiter8, дождитесь Pwned DFU.")
                }
            } else {
                Text("На Mac с Apple Silicon используйте USB-A → Lightning через хаб, переходник или RP2350. При прямом подключении USB-C → Lightning вход в DFU может прерваться.")
                    .font(XR.sans(12))
                    .foregroundStyle(XR.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .panel(radius: 12)
    }

    private func message(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(XR.sans(14, .semibold)).foregroundStyle(tint)
            Text(detail).font(XR.sans(12)).foregroundStyle(XR.secondary)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Закрыть") {
                stopTimer()
                dismiss()
            }
            .buttonStyle(ControlStyle())
            .keyboardShortcut(.cancelAction)
            Spacer()
            if running {
                Button { resetTimer() } label: {
                    Label("Сбросить", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(ControlStyle())
            } else {
                Button { startSequence() } label: {
                    Label(phase == .detected ? "Повторить таймер" : "Старт таймера", systemImage: "play.fill")
                }
                .buttonStyle(ControlStyle(.primary))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 17)
    }

    private func startSequence() {
        stopTimer()
        phase = .holdBoth
        remaining = bothDuration
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                if monitor.deviceMode.isDFU {
                    stopTimer()
                    phase = .detected
                    return
                }
                if remaining > 1 {
                    remaining -= 1
                } else if phase == .holdBoth {
                    phase = .holdVolDown
                    remaining = volDownDuration
                } else {
                    stopTimer()
                    phase = monitor.deviceMode.isDFU ? .detected : .ready
                }
            }
        }
    }

    private func resetTimer() {
        stopTimer()
        phase = monitor.deviceMode.isDFU ? .detected : .ready
        remaining = bothDuration
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

private struct CountdownDial: View {
    let remaining: Int
    let duration: Int
    let running: Bool
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var arc: CGFloat = 1

    private var fraction: CGFloat {
        running && reduceMotion ? CGFloat(remaining) / CGFloat(duration) : arc
    }

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.11), lineWidth: 4)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.4), radius: 5)
            VStack(spacing: 1) {
                Text(String(format: "%02d", remaining))
                    .font(XR.mono(27, .semibold))
                    .foregroundStyle(XR.text)
                Text("сек").font(XR.sans(11, .medium)).foregroundStyle(XR.secondary)
            }
        }
        .frame(width: 75, height: 75)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Таймер")
        .accessibilityValue("\(remaining) с")
        .onAppear {
            guard running && !reduceMotion else { return }
            // The ring interpolates between ticks. Only the original timer changes phase.
            withAnimation(.linear(duration: Double(duration))) { arc = 0 }
        }
    }
}
