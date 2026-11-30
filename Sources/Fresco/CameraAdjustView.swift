import FrescoCore
import SwiftUI

/// Lo que dice la luz automática después de medir.
final class AutoLightNote: ObservableObject {
    @Published var text = ""
    @Published var warning = false
}

/// Propiedades de la cámara, como las de OBS, al hacer clic en "Cámara" en Fuentes.
/// Se ve el cambio en el monitor mientras mueves cada barra.
struct CameraAdjustView: View {
    @ObservedObject var model: StudioModel
    @StateObject private var note = AutoLightNote()

    private var isRaw: Bool { model.cameraConfig.preset == .raw }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Imagen de la cámara", systemImage: "camera.aperture")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(model.selectedSource?.title ?? "")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Picker("Look", selection: Binding(
                get: { model.cameraConfig.preset },
                set: { model.selectCameraLook($0) }
            )) {
                ForEach(CameraLookPreset.allCases) { look in
                    Text(look.rawValue).tag(look)
                }
            }
            .font(.system(size: 11))

            VStack(alignment: .leading, spacing: 4) {
                Button(action: runAutoLight) {
                    Label("Luz automática", systemImage: "sun.max.fill")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.cameraConfig.cameraHidden || model.selectedSource == nil)
                .help("Mide tu cara en el monitor y ajusta la luz para que se vea bien")
                if !note.text.isEmpty {
                    Text(note.text)
                        .font(.system(size: 10))
                        .foregroundStyle(note.warning ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if isRaw {
                Text("El look «Natural» deja la imagen tal cual sale de la cámara. Elige otro look para ajustarla.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Group {
                adjust("Luz", "sun.max", value: $model.cameraConfig.exposure, range: AutoLight.exposureRange)
                adjust("Contraste", "circle.lefthalf.filled", value: $model.cameraConfig.contrast, range: 0.85...1.6)
                adjust("Calidez", "thermometer.sun", value: $model.cameraConfig.warmth, range: -0.4...0.5)
                adjust("Color", "paintpalette", value: $model.cameraConfig.saturation, range: 0...1.6)
                adjust("Negros", "circle.bottomhalf.filled", value: $model.cameraConfig.blackCrush, range: 0...1)
                adjust("Esquinas", "rectangle.dashed", value: $model.cameraConfig.vignette, range: 0...1)
            }
            .disabled(isRaw)
            .opacity(isRaw ? 0.45 : 1)

            Divider()
            HStack {
                Button("Volver al look") {
                    model.selectCameraLook(model.cameraConfig.preset)
                    note.text = ""
                }
                .disabled(isRaw)
                Spacer()
                Button("Más ajustes…") { model.openSettings(.video) }
            }
            .font(.system(size: 11))
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
    }

    private func adjust(_ title: String, _ icon: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(title)
                .font(.system(size: 11))
                .frame(width: 62, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
        }
    }

    private func runAutoLight() {
        guard let result = model.autoLight() else {
            note.warning = true
            note.text = "No hay imagen de la cámara para medir."
            return
        }
        if result.limited {
            note.warning = true
            note.text = "Subí la luz al máximo y todavía falta. Prende una lámpara frente a ti (no detrás) y vuelve a tocar."
        } else if result.darkRoom {
            note.warning = false
            note.text = "Listo. La pieza está oscura: también aclaré los negros y las esquinas."
        } else {
            note.warning = false
            note.text = "Listo: luz en \(Int((result.exposure * 100).rounded())) %."
        }
    }
}
