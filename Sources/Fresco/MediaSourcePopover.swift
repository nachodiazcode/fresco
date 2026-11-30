import FrescoCore
import SwiftUI

/// Propiedades rápidas de una fuente de imagen o video (al lado de tu cara, primer plano, fondo, orden y controles de video).
struct MediaSourcePopover: View {
    @ObservedObject var model: StudioModel
    let mediaID: UUID
    var onClose: () -> Void

    var body: some View {
        if let media = model.mediaSource(id: mediaID) {
            content(media)
        } else {
            VStack(spacing: 8) {
                Text("Esta fuente ya no existe.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button("Cerrar", action: onClose)
                    .controlSize(.small)
            }
            .padding(14)
            .frame(width: 240)
        }
    }

    private func content(_ media: SceneMediaSource) -> some View {
        let missing = media.path.isEmpty || !FileManager.default.fileExists(atPath: media.path)
        let layerID = SceneLayerID.media(media.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: media.kind == .image ? "photo.fill" : "film.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(media.kind == .image ? FrescoColor.accent : Color.orange)
                TextField("Nombre", text: Binding(
                    get: { model.mediaSource(id: mediaID)?.name ?? media.name },
                    set: { value in model.updateMediaSource(mediaID) { $0.name = value } }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, weight: .semibold))
            }

            HStack(spacing: 6) {
                Image(systemName: missing ? "exclamationmark.triangle.fill" : "doc.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(missing ? Color.orange : Color.secondary)
                Text(missing ? "Archivo no encontrado" : URL(fileURLWithPath: media.path).lastPathComponent)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(missing ? Color.orange : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Cambiar…") { model.replaceMediaFile(mediaID) }
                    .font(.system(size: 10, weight: .semibold))
                    .controlSize(.mini)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("UBICACIÓN EN PANTALLA")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    placementButton(media, preset: .besideLeft, title: "Lado izquierdo", icon: "rectangle.lefthalf.inset.filled")
                    placementButton(media, preset: .besideRight, title: "Lado derecho", icon: "rectangle.righthalf.inset.filled")
                    placementButton(media, preset: .fullScreen, title: "Primer plano", icon: "arrow.up.left.and.arrow.down.right")
                    placementButton(media, preset: .background, title: "Fondo (detrás)", icon: "person.crop.rectangle.stack")
                }

                Button(action: {
                    model.selectedSourceLayer = layerID
                    model.editingGraphics = true
                    onClose()
                }) {
                    Label("Mover y agrandar en el monitor", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(FrescoColor.accent)
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("ORDEN (CAPAS OBS)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    Button("Al frente") { model.moveSourceLayerToFront(layerID) }
                        .disabled(!model.canMoveSourceLayer(layerID, by: -1))
                    Button(action: { model.moveSourceLayer(layerID, by: -1) }) {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(!model.canMoveSourceLayer(layerID, by: -1))
                    .help("Subir una capa")
                    Button(action: { model.moveSourceLayer(layerID, by: 1) }) {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(!model.canMoveSourceLayer(layerID, by: 1))
                    .help("Bajar una capa")
                    Spacer()
                    Button("Detrás de cámara") { model.moveSourceLayerBelowCamera(layerID) }
                }
                .font(.system(size: 10, weight: .semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Ajuste")
                        .font(.system(size: 11))
                    Spacer()
                    Picker("Ajuste", selection: Binding(
                        get: { model.mediaSource(id: mediaID)?.fitMode ?? media.fitMode },
                        set: { mode in model.updateMediaSource(mediaID) { $0.fitMode = mode } }
                    )) {
                        ForEach(MediaFitMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .frame(width: 146)
                }

                if !media.isFullFrame {
                    Toggle("Marco y bordes redondeados", isOn: Binding(
                        get: { model.mediaSource(id: mediaID)?.rounded ?? media.rounded },
                        set: { value in model.updateMediaSource(mediaID) { $0.rounded = value } }
                    ))
                    .font(.system(size: 11))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Text("Opacidad")
                        .font(.system(size: 11))
                        .frame(width: 58, alignment: .leading)
                    Slider(value: Binding(
                        get: { model.mediaSource(id: mediaID)?.opacity ?? media.opacity },
                        set: { value in model.updateMediaSource(mediaID) { $0.opacity = value } }
                    ), in: 0.15...1.0)
                    .controlSize(.small)
                    Text("\(Int((media.opacity * 100).rounded()))%")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            if media.kind == .video {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("REPRODUCCIÓN DE VIDEO")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Button(action: { model.toggleMediaPause(mediaID) }) {
                            Label(media.paused ? "Reproducir" : "Pausar", systemImage: media.paused ? "play.fill" : "pause.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(action: { model.restartMediaVideo(mediaID) }) {
                            Label("Reiniciar", systemImage: "backward.end.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Toggle("Repetir en bucle", isOn: Binding(
                        get: { model.mediaSource(id: mediaID)?.loop ?? media.loop },
                        set: { value in model.updateMediaSource(mediaID) { $0.loop = value } }
                    ))
                    .font(.system(size: 11))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            Divider()

            HStack {
                Button("Copiar a todas") {
                    model.copyMediaSourceToAllScenes(mediaID)
                }
                .font(.system(size: 10))
                .buttonStyle(.link)
                .help("Agrega una copia de esta fuente en todas las escenas")

                Spacer()

                Button(role: .destructive, action: {
                    onClose()
                    model.removeMediaSource(mediaID)
                }) {
                    Label("Eliminar", systemImage: "trash")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 312)
    }

    private func placementButton(_ media: SceneMediaSource, preset: MediaPlacementPreset, title: String, icon: String) -> some View {
        let selected = media.placement == preset
        return Button(action: { model.setMediaPlacement(mediaID, preset) }) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 26)
            .padding(.horizontal, 6)
            .background(selected ? FrescoColor.accent.opacity(0.24) : Color.white.opacity(0.07))
            .foregroundStyle(selected ? FrescoColor.accent : Color.primary)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(selected ? FrescoColor.accent : Color.white.opacity(0.10), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
