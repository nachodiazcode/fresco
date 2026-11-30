import FrescoCore
import SwiftUI

/// Lo único que se redibuja 20 veces por segundo: el vúmetro, no el canal entero.
struct LiveMeter: View {
    @ObservedObject var levels: AudioLevelsMonitor
    var key: KeyPath<AudioLevels, Float>
    var silenced: Bool

    var body: some View {
        let hold = levels.hold(key)
        VUMeterView(
            level: silenced ? 0 : levels.levels[keyPath: key],
            hold: silenced ? 0 : hold.peak,
            clipping: !silenced && hold.clipping,
            height: 90,
            width: 10
        )
    }
}

struct AudioChannelStripView: View {
    var title: String
    var icon: String
    var levels: AudioLevelsMonitor
    var levelKey: KeyPath<AudioLevels, Float>
    @Binding var gain: Float
    var range: ClosedRange<Float> = 0.0...2.0
    var isMaster: Bool = false
    var fxLabel: String? = nil
    var fxValue: Binding<Float>? = nil
    var autoMaster: Binding<Bool>? = nil
    var isMuted: Bool = false
    var isOff: Bool = false
    var onToggleMute: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil

    private var gainDbText: String {
        if isOff { return "apagado" }
        return FaderLaw.dbText(gain: gain)
    }

    var body: some View {
        if isOff && !isMaster {
            compact
        } else {
            full
        }
    }

    /// Canal apagado: angosto, para que no ocupe lo mismo que uno que suena.
    private var compact: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(FrescoColor.muted)
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(FrescoColor.text)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(width: 40)
            Text("apagado")
                .font(.system(size: 8))
                .foregroundStyle(FrescoColor.muted)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .frame(width: 50)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(red: 10.0 / 255, green: 22.0 / 255, blue: 46.0 / 255))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(FrescoColor.line.opacity(0.35), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .opacity(0.6)
        .contextMenu {
            if let onRemove {
                Button("Esconder del mezclador", action: onRemove)
            }
        }
        .help("\(title) está apagado. Se enciende en Fuentes › Audio.")
    }

    private var full: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(isMaster ? FrescoColor.live : FrescoColor.accent)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(FrescoColor.text)
                    .lineLimit(1)
                    .fixedSize()
            }

            Text(gainDbText)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(FrescoColor.muted)

            HStack(alignment: .bottom, spacing: 4) {
                LiveMeter(levels: levels, key: levelKey, silenced: isMuted || isOff)

                if !isMaster {
                    VerticalFader(gain: $gain, maxGain: range.upperBound, title: title, height: 90, disabled: isOff)
                }
            }

            Spacer(minLength: 0)

            if let onToggleMute {
                Button(action: onToggleMute) {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(isMuted ? FrescoColor.live : FrescoColor.text)
                        .frame(width: 28, height: 20)
                        .background(isMuted ? FrescoColor.live.opacity(0.2) : FrescoColor.background)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help(isMuted ? "Activar sonido" : "Silenciar")
                .disabled(isOff)
            }

            if let fxLabel, let fxValue {
                VStack(spacing: 2) {
                    HStack {
                        Text(fxLabel)
                            .font(.system(size: 8))
                            .foregroundStyle(FrescoColor.muted)
                        Spacer()
                        Text("\(Int(fxValue.wrappedValue * 100))%")
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(FrescoColor.accent)
                    }
                    Slider(value: fxValue, in: 0.0...1.0)
                        .controlSize(.mini)
                }
                .frame(width: 78)
                .disabled(isOff)
            } else if let autoMaster {
                Toggle(isOn: autoMaster) {
                    Text("-14 LUFS")
                        .font(.system(size: 8, weight: .bold))
                }
                .toggleStyle(.checkbox)
                .font(.system(size: 8))
                .foregroundStyle(FrescoColor.accent)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(red: 10.0 / 255, green: 22.0 / 255, blue: 46.0 / 255))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isMaster ? FrescoColor.live.opacity(0.4) : FrescoColor.line.opacity(0.5), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .opacity(isOff ? 0.45 : 1)
        .contextMenu {
            if !isMaster {
                Button("Volver a 0 dB") { gain = min(1, range.upperBound) }
                    .disabled(isOff)
            }
            if let onToggleMute {
                Button(isMuted ? "Activar sonido" : "Silenciar", action: onToggleMute)
                    .disabled(isOff)
            }
            if let onRemove {
                Divider()
                Button("Esconder del mezclador", action: onRemove)
            }
        }
        .help(onRemove == nil ? "Salida del programa" : "Clic derecho: 0 dB, silenciar o esconder del mezclador. El audio sigue aunque la escondas.")
    }
}
