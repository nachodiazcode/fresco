import FrescoCore
import SwiftUI

struct OBSStudioCanvasView: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        ZStack {
            // Fondo oscuro de control room
            FrescoColor.background
                .ignoresSafeArea()

            // El monitor queda limpio. Los controles van debajo, no encima de la imagen.
            VStack(spacing: 8) {
                ZStack {
                    PreviewView(sink: model.preview)
                    LogoDragOverlay(model: model)
                    MutedMicBanner(model: model)
                    if model.selectedSource == nil {
                        VStack(spacing: 8) {
                            Image(systemName: "video.slash.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(FrescoColor.muted)
                            Text("Elige la cámara en la barra de abajo.")
                                .font(.system(size: 12))
                                .foregroundStyle(FrescoColor.muted)
                        }
                        .padding(20)
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                )

                HStack(spacing: 6) {
                    statusPill
                    cameraSourceMenu
                    Spacer(minLength: 8)
                    EditGraphicsButton(model: model)
                    turnoQuickButton
                    bannerStyleMenu
                    cameraLookMenu
                    resolutionBadge
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.running ? FrescoColor.live : Color.green)
                .frame(width: 8, height: 8)
            Text(model.publishing ? (model.recording ? "PROGRAMA · LIVE + REC" : (model.paused ? "PROGRAMA · EN PAUSA" : "PROGRAMA · EN VIVO")) : (model.recording ? "PROGRAMA · GRABANDO" : "MONITOR · PREVIA"))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(FrescoColor.panel)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    private var cameraSourceMenu: some View {
        Menu {
            ForEach(model.sources) { source in
                Button(action: { model.userChoseSource(source.id) }) {
                    HStack {
                        Text("\(source.continuity ? "📱 " : "")\(source.title) · \(source.detail)")
                        if model.sourceID == source.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            Divider()
            Button("Buscar cámaras conectadas") {
                Task { await model.reloadSources(preferContinuity: true) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: model.selectedSource?.continuity == true ? "iphone" : "video.fill")
                    .font(.system(size: 9))
                Text(model.selectedSource?.title ?? "Elegir cámara")
                    .font(.system(size: 10, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(model.selectedSource?.continuity == true ? Color.green : FrescoColor.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(FrescoColor.panel)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(model.running)
    }

    private var turnoQuickButton: some View {
        Button(action: { model.cameraConfig.showTurnoOverlay.toggle() }) {
            HStack(spacing: 4) {
                Image(systemName: "tv.inset.filled")
                    .font(.system(size: 9))
                Text(model.cameraConfig.showTurnoOverlay ? "Cintillo TV: ON" : "Cintillo TV")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(model.cameraConfig.showTurnoOverlay ? Color.white : FrescoColor.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(model.cameraConfig.showTurnoOverlay ? Color(red: 0.84, green: 0.08, blue: 0.10) : FrescoColor.panel)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(TVBannerStyle.allCases) { st in
                Button(action: { model.cameraConfig.bannerStyle = st }) {
                    HStack {
                        Text(st.rawValue)
                        if model.cameraConfig.bannerStyle == st {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            Divider()
            Button("Personalizar Cintillo...") {
                model.openSettings(.tvGraphics)
            }
        }
        .help("Activar/desactivar cintillo de TV (Clic derecho para estilos y personalización)")
    }

    /// Estilo del cintillo a la vista (antes solo salía con clic derecho en "Cintillo TV").
    private var bannerStyleMenu: some View {
        Menu {
            Section("Rectos, letra de noticiero") {
                ForEach(TVBannerStyle.allCases.filter { $0 != .sendero }) { styleButton($0) }
            }
            Section("Inclinado") {
                styleButton(.sendero)
            }
            Divider()
            Button("Usar este cintillo en todas las escenas") { model.useBannerStyleEverywhere() }
            Button("Títulos que rotan…") { model.showChatPanel = false }
            Button("Personalizar cintillo…") { model.openSettings(.tvGraphics) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.cameraConfig.bannerStyle.icon)
                    .font(.system(size: 9))
                Text(model.cameraConfig.bannerStyle.shortName)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(model.cameraConfig.showTurnoOverlay ? Color.white : FrescoColor.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(FrescoColor.panel)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Estilo del cintillo de esta escena")
    }

    private func styleButton(_ style: TVBannerStyle) -> some View {
        Button(action: {
            model.cameraConfig.bannerStyle = style
            if !model.cameraConfig.showTurnoOverlay { model.cameraConfig.showTurnoOverlay = true }
        }) {
            if model.cameraConfig.bannerStyle == style {
                Label(style.shortName, systemImage: "checkmark")
            } else {
                Label(style.shortName, systemImage: style.icon)
            }
        }
    }

    private var cameraLookMenu: some View {
        Menu {
            ForEach(CameraLookPreset.allCases) { look in
                Button(action: { model.selectCameraLook(look) }) {
                    HStack {
                        Text(look.rawValue)
                        if model.cameraConfig.preset == look {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            Divider()
            Button("Ajustar luz, negros y nitidez…") {
                model.openSettings(.video)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9))
                Text(model.cameraConfig.preset.rawValue)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(model.cameraConfig.preset == .raw ? FrescoColor.muted : Color(red: 0.98, green: 0.82, blue: 0.30))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(FrescoColor.panel)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var resolutionBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "tv.fill")
                .font(.system(size: 9))
            Text("\(model.preset.name) · \(model.preset.fps) FPS")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
        }
        .foregroundStyle(FrescoColor.accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(FrescoColor.panel)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    private var broadcastBanner: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Barra superior de titular
            HStack(spacing: 8) {
                Text(model.bannerTopic)
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(red: 0.95, green: 0.8, blue: 0.2)) // Amarillo llamativo

                Spacer()

                Text("CONEX STUDIO")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .padding(.trailing, 8)
            }
            .background(Color(red: 0.1, green: 0.1, blue: 0.12))

            // Barra inferior con aviso legal / subtítulo
            HStack {
                Text(model.bannerText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(red: 0.15, green: 0.17, blue: 0.22))
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }
}

/// Aviso arriba del monitor cuando la voz está silenciada. Solo se ve aquí: no sale en la transmisión.
struct MutedMicBanner: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        let muted = model.mutedMics
        VStack {
            if !muted.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text(text(muted))
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                    Button("Activar") { model.unmuteMics() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.white)
                        .foregroundStyle(FrescoColor.live)
                        .clipShape(Capsule())
                }
                .foregroundStyle(Color.white)
                .padding(.leading, 12)
                .padding(.trailing, 5)
                .padding(.vertical, 5)
                .background(FrescoColor.live.opacity(model.publishing ? 1 : 0.92))
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                .padding(.top, 10)
                .help("Este aviso no sale en la transmisión.")
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.15), value: muted.isEmpty)
    }

    private func text(_ muted: [MicMuteCheck.Input]) -> String {
        let names = MicMuteCheck.phrase(muted)
        let state = muted.count > 1 ? "silenciados" : (muted.first?.name == "Voz" ? "silenciada" : "silenciado")
        return model.publishing ? "\(names) \(state): no te escuchan" : "\(names) \(state)"
    }
}
