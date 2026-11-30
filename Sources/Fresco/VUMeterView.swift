import FrescoCore
import SwiftUI

/// Vúmetro estilo OBS: verde hasta −20 dB, amarillo hasta −9 dB y rojo arriba.
/// Las marcas están en su lugar real (antes estaban repartidas parejas y todo parecía unos 10 dB más fuerte).
/// Encima, una luz que se pone roja cuando el sonido se satura; dentro, una raya que guarda el pico un momento.
struct VUMeterView: View {
    var level: Float
    var hold: Float = 0
    var clipping: Bool = false
    var height: CGFloat = 110
    var width: CGFloat = 12

    private static let lampHeight: CGFloat = 4
    private static let lampGap: CGFloat = 2
    private static let green = Color(red: 0.22, green: 0.80, blue: 0.32)
    private static let yellow = Color(red: 0.96, green: 0.80, blue: 0.20)
    private static let red = Color(red: 0.95, green: 0.24, blue: 0.20)

    var body: some View {
        HStack(alignment: .top, spacing: 3) {
            scale
                .padding(.top, Self.lampHeight + Self.lampGap)
            VStack(spacing: Self.lampGap) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(clipping ? Self.red : Color.white.opacity(0.08))
                    .frame(width: width, height: Self.lampHeight)
                    .help("Se pone roja cuando el sonido se satura")
                bar
            }
        }
    }

    private var scale: some View {
        ZStack(alignment: .topTrailing) {
            ForEach(MeterScale.ticks, id: \.self) { db in
                Text(db == 0 ? "0" : "\(Int(db))")
                    .font(.system(size: db == 0 ? 8 : 7, weight: db == 0 ? .bold : .regular, design: .monospaced))
                    .frame(height: 8)
                    .offset(y: labelY(db))
            }
        }
        .foregroundStyle(FrescoColor.muted.opacity(0.75))
        .frame(width: 15, height: height, alignment: .topTrailing)
    }

    private func labelY(_ db: Float) -> CGFloat {
        let center = height * (1 - CGFloat(MeterScale.fraction(db: db)))
        return min(max(0, center - 4), height - 8)
    }

    private var bar: some View {
        let lit = height * CGFloat(MeterScale.fraction(level: level))
        let peak = height * CGFloat(MeterScale.fraction(level: max(hold, level)))
        return ZStack(alignment: .bottom) {
            Color(white: 0.10)
            zones.opacity(0.16)
            zones.mask(alignment: .bottom) {
                Rectangle().frame(height: lit)
            }
            if peak > 2 {
                Rectangle()
                    .fill(Color.white.opacity(0.9))
                    .frame(height: 1.5)
                    .offset(y: -(peak - 1.5))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay(
            RoundedRectangle(cornerRadius: 2)
                .stroke(Color.white.opacity(0.15), lineWidth: 0.5)
        )
    }

    /// Las tres zonas de color a altura completa; el nivel solo decide cuánto se ilumina.
    private var zones: some View {
        let redTop = 1 - CGFloat(MeterScale.fraction(db: MeterScale.redDB))
        let yellowBand = CGFloat(MeterScale.fraction(db: MeterScale.redDB) - MeterScale.fraction(db: MeterScale.yellowDB))
        return VStack(spacing: 0) {
            Self.red.frame(height: height * redTop)
            Self.yellow.frame(height: height * yellowBand)
            Self.green
        }
        .frame(width: width, height: height)
    }
}

/// Fader vertical propio. El slider de macOS girado no se dibujaba: el mezclador no tenía perillas.
/// Se arrastra desde donde está (un clic suelto no lo mueve), doble clic lo deja en 0 dB y cerca de 0 dB se pega.
struct VerticalFader: View {
    @Binding var gain: Float
    var maxGain: Float
    var title: String
    var height: CGFloat = 95
    var disabled = false

    @StateObject private var drag = FaderDragState()

    private static let width: CGFloat = 26
    private static let knobHeight: CGFloat = 12

    private var travel: CGFloat { height - Self.knobHeight }

    var body: some View {
        let position = CGFloat(FaderLaw.position(gain: gain, max: maxGain))
        let unity = CGFloat(FaderLaw.position(gain: 1, max: maxGain))
        let midX = Self.width / 2
        ZStack {
            Capsule()
                .fill(Color.white.opacity(0.10))
                .frame(width: 4, height: travel)
                .position(x: midX, y: height / 2)
            Capsule()
                .fill(FrescoColor.accent.opacity(0.85))
                .frame(width: 4, height: max(0, travel * position))
                .position(x: midX, y: height - Self.knobHeight / 2 - travel * position / 2)
            Rectangle()
                .fill(Color.white.opacity(0.4))
                .frame(width: 16, height: 1)
                .position(x: midX, y: y(for: unity))
            knob
                .position(x: midX, y: y(for: position))
        }
        .frame(width: Self.width, height: height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let start = drag.start ?? FaderLaw.position(gain: gain, max: maxGain)
                    drag.start = start
                    let moved = Float(-value.translation.height / max(1, travel))
                    set(FaderLaw.gain(position: start + moved, max: maxGain, snapToUnity: true))
                }
                .onEnded { _ in drag.start = nil }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded { set(min(1, maxGain)) })
        .allowsHitTesting(!disabled)
        .opacity(disabled ? 0.35 : 1)
        .help("Arrastra para subir o bajar · doble clic: 0 dB")
        .accessibilityElement()
        .accessibilityLabel("Volumen de \(title)")
        .accessibilityValue(FaderLaw.dbText(gain: gain))
        .accessibilityAdjustableAction { direction in
            let step: Float = direction == .increment ? 0.04 : -0.04
            set(FaderLaw.gain(position: FaderLaw.position(gain: gain, max: maxGain) + step, max: maxGain))
        }
    }

    private var knob: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(
                LinearGradient(
                    colors: [Color(white: 0.92), Color(white: 0.70)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 22, height: Self.knobHeight)
            .overlay(
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: 14, height: 1.5)
            )
            .shadow(color: .black.opacity(0.5), radius: 1.5, y: 1)
    }

    private func y(for position: CGFloat) -> CGFloat {
        height - Self.knobHeight / 2 - travel * min(1, max(0, position))
    }

    private func set(_ value: Float) {
        if abs(value - gain) > 0.0001 { gain = value }
    }
}

/// Dónde empezó el arrastre. No se publica: no hace falta redibujar por esto.
final class FaderDragState: ObservableObject {
    var start: Float?
}
