import FrescoCore
import SwiftUI

struct OBSStatusBarView: View {
    @ObservedObject var model: StudioModel

    private var streamingTimeText: String {
        formatSeconds(model.streamingDuration)
    }

    private var recordingTimeText: String {
        formatSeconds(model.recordingDuration)
    }

    var body: some View {
        HStack(spacing: 12) {
            // Estado LIVE
            HStack(spacing: 5) {
                Circle()
                    .fill(model.publishing ? FrescoColor.live : Color.gray)
                    .frame(width: 7, height: 7)
                Text(model.publishing ? "LIVE: \(streamingTimeText)" : "LIVE: 00:00:00")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(model.publishing ? FrescoColor.live : FrescoColor.muted)
            }

            // Estado REC
            HStack(spacing: 5) {
                Circle()
                    .fill(model.recording ? FrescoColor.live : Color.gray)
                    .frame(width: 7, height: 7)
                Text(model.recording ? "REC: \(recordingTimeText)" : "REC: 00:00:00")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(model.recording ? FrescoColor.live : FrescoColor.muted)
            }

            Divider().frame(height: 12).background(FrescoColor.line)

            MachineStatsView(model: model, idle: model.idleStats)

            Spacer()

            Picker("Estudio", selection: Binding(
                get: { model.activeProfileID },
                set: { model.switchProfile(to: $0) }
            )) {
                ForEach(model.profiles) { profile in
                    Text(profile.name).tag(profile.id)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.mini)
            .frame(width: 168)
            .disabled(model.running)

            // Conmutador de modo de interfaz
            Picker("Vista", selection: $model.layoutMode) {
                Text("Paneles").tag(StudioLayoutMode.obs)
                Text("Clásico").tag(StudioLayoutMode.classic)
            }
            .pickerStyle(.segmented)
            .controlSize(.mini)
            .frame(width: 140)
            .help("Cambiar de vista: ⌘0")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(FrescoColor.panel)
        .overlay(alignment: .top) {
            Rectangle().fill(FrescoColor.line).frame(height: 1)
        }
    }

    private func formatSeconds(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}

/// CPU, RAM, FPS, temperatura, pérdidas y bitrate. Siempre mide: al aire lo hace el motor, sin transmitir la vista previa.
/// Vive aparte para que solo esta parte se redibuje una vez por segundo.
private struct MachineStatsView: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var idle: IdleStatsMonitor

    private var stats: EngineStats { model.running ? model.stats : idle.stats }

    var body: some View {
        let stats = stats
        HStack(spacing: 12) {
            item("CPU:", stats.measured ? String(format: "%.0f%%", stats.cpuPercent) : "—", cpuColor(stats))
                .help("Uso de procesador de Conex Studio (100 % = un núcleo entero)")
            item("RAM:", stats.measured ? String(format: "%.0f MB", stats.memoryMB) : "—", FrescoColor.text)
            item("FPS:", fpsText(stats), fpsColor(stats))
                .help(model.running ? "Cuadros por segundo que se están enviando" : "Cuadros por segundo de la cámara en la vista previa")
            HStack(spacing: 4) {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 9))
                    .foregroundStyle(FrescoColor.muted)
                Text(stats.measured ? stats.thermal : "—")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(thermalColor(stats.thermal))
            }
            .help("Temperatura del Mac según macOS. Si llega a «caliente», baja a 720p30 o apaga efectos para que no se frene.")
            item("Pérdidas:", "\(stats.dropped)", stats.dropped == 0 ? Color.green : FrescoColor.live)
            if model.running, stats.bitrateKbps > 0 {
                item("Bitrate:", String(format: "%.0f kb/s", stats.bitrateKbps), FrescoColor.accent)
            }
        }
    }

    private func item(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(FrescoColor.muted)
            Text(value)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
        }
    }

    private func fpsText(_ stats: EngineStats) -> String {
        guard stats.measured else { return "—" }
        return String(format: "%.0f", model.running ? stats.encodeFPS : stats.captureFPS)
    }

    private func fpsColor(_ stats: EngineStats) -> Color {
        guard stats.measured, model.running else { return FrescoColor.text }
        let target = Double(model.preset.fps)
        return stats.encodeFPS >= target * 0.95 ? Color.green : Color.orange
    }

    private func cpuColor(_ stats: EngineStats) -> Color {
        guard stats.measured else { return FrescoColor.muted }
        if stats.cpuPercent < 60 { return Color.green }
        if stats.cpuPercent < 120 { return Color.orange }
        return FrescoColor.live
    }

    private func thermalColor(_ label: String) -> Color {
        switch label {
        case "normal": return Color.green
        case "templado": return Color.yellow
        case "caliente": return Color.orange
        case "crítico": return FrescoColor.live
        default: return FrescoColor.muted
        }
    }
}
