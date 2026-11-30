import AppKit
import AVFoundation
import FrescoCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case destinations
    case youtube
    case video
    case tvGraphics
    case guests
    case media
    case audio
    case permissions
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .destinations: return "Destinos"
        case .youtube: return "Canal YouTube"
        case .video: return "Video"
        case .tvGraphics: return "Cintillo TV"
        case .guests: return "Invitados"
        case .media: return "Fondo"
        case .audio: return "Audio"
        case .permissions: return "Permisos"
        case .about: return "Acerca de"
        }
    }

    var subtitle: String {
        switch self {
        case .destinations: return "A dónde sale tu directo. Un solo encode, varios destinos a la vez."
        case .youtube: return "Título, descripción y comentarios del directo."
        case .video: return "Resolución, fluidez y grabación local."
        case .tvGraphics: return "Personaliza titular, mensaje inferior, diseño y efectos en vivo."
        case .guests: return "Hasta tres invitados, por enlace o por una ventana."
        case .media: return "Música, imagen o video de fondo, sin frenar el programa."
        case .audio: return "Entradas, Behringer UM2 y masterización para YouTube."
        case .permissions: return "Lo que macOS necesita que autorices."
        case .about: return "Conex Studio"
        }
    }

    var icon: String {
        switch self {
        case .destinations: return "antenna.radiowaves.left.and.right"
        case .youtube: return "play.rectangle.fill"
        case .video: return "video.fill"
        case .tvGraphics: return "tv.inset.filled"
        case .guests: return "person.2.fill"
        case .media: return "photo.on.rectangle.angled"
        case .audio: return "waveform"
        case .permissions: return "lock.shield.fill"
        case .about: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .destinations: return Color(red: 0.25, green: 0.52, blue: 0.96)
        case .youtube: return Color(red: 0.90, green: 0.16, blue: 0.18)
        case .video: return Color(red: 0.96, green: 0.55, blue: 0.20)
        case .tvGraphics: return Color(red: 0.88, green: 0.12, blue: 0.14)
        case .guests: return Color(red: 0.49, green: 0.73, blue: 0.67)
        case .media: return Color(red: 0.93, green: 0.62, blue: 0.28)
        case .audio: return Color(red: 0.92, green: 0.30, blue: 0.48)
        case .permissions: return Color(red: 0.25, green: 0.72, blue: 0.42)
        case .about: return Color(white: 0.5)
        }
    }
}

struct SettingsSheetView: View {
    @ObservedObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Rectangle().fill(FrescoColor.line).frame(width: 1)
                content
            }
            footer
        }
        .frame(width: 860, height: 640)
        .background(FrescoColor.background)
        .onAppear { model.refreshPermissions() }
    }

    // MARK: - Barra lateral

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Conex Studio")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FrescoColor.text)
                    Text("Ajustes")
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 16)
            .padding(.bottom, 14)

            ForEach(SettingsSection.allCases) { section in
                sidebarItem(section)
            }

            Spacer()

            if model.running {
                HStack(spacing: 6) {
                    Circle().fill(FrescoColor.live).frame(width: 7, height: 7)
                    Text("Al aire")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FrescoColor.live)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(FrescoColor.panel)
    }

    private func sidebarItem(_ section: SettingsSection) -> some View {
        let selected = model.settingsSection == section
        return Button(action: { model.settingsSection = section }) {
            HStack(spacing: 9) {
                iconTile(section.icon, tint: section.tint, size: 22)
                Text(section.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(FrescoColor.text)
                Spacer()
                if let badge = badge(for: section) {
                    Circle().fill(badge).frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(selected ? Color.white.opacity(0.09) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Punto de aviso en la barra lateral cuando algo requiere atención.
    private func badge(for section: SettingsSection) -> Color? {
        switch section {
        case .destinations:
            return model.destinations.contains { $0.enabled && model.destinationAllowed($0) && !isReady($0) } ? .orange : nil
        case .audio:
            return model.systemAudio && !model.screenGranted ? .orange : nil
        case .permissions:
            let missing = model.cameraAuth != .authorized || model.micAuth != .authorized || !model.screenGranted
            return missing ? .orange : nil
        default:
            return nil
        }
    }

    // MARK: - Contenido

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.settingsSection.title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(FrescoColor.text)
                    Text(model.settingsSection.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(FrescoColor.muted)
                }

                if model.running && model.settingsSection != .about && model.settingsSection != .permissions {
                    notice(
                        icon: "dot.radiowaves.left.and.right",
                        text: "Estás al aire. Los faders y efectos cambian en vivo; entradas, resolución y destinos se aplican al detener.",
                        tint: FrescoColor.live
                    )
                }

                switch model.settingsSection {
                case .destinations: destinationsSection
                case .youtube: youtubeSection
                case .video: videoSection
                case .tvGraphics: tvGraphicsSection
                case .guests: guestsSection
                case .media: mediaSection
                case .audio: audioSection
                case .permissions: permissionsSection
                case .about: aboutSection
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Text("Las claves se guardan solo en este Mac.")
                .font(.system(size: 11))
                .foregroundStyle(FrescoColor.muted)
            Spacer()
            Button("Listo") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(FrescoColor.accent)
                .controlSize(.large)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(FrescoColor.panel)
        .overlay(alignment: .top) { Rectangle().fill(FrescoColor.line).frame(height: 1) }
    }

    // MARK: - Destinos

    private var destinationsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                row(
                    icon: "play.rectangle.fill",
                    tint: SettingsSection.youtube.tint,
                    title: "Solo YouTube por ahora",
                    subtitle: "Twitch y Kick no aparecen ni transmiten, y su chat no entra al programa. Un destino RTMP propio sigue sirviendo para pruebas."
                ) {
                    Toggle("", isOn: Binding(get: { model.youtubeOnly }, set: { model.setYouTubeOnly($0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(model.running)
                }
            }
            ForEach($model.destinations) { $destination in
                if model.destinationAllowed(destination) {
                    destinationCard($destination)
                }
            }

            Button(action: { model.addDestination() }) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                    Text("Agregar destino RTMP personalizado")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(FrescoColor.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(FrescoColor.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                )
            }
            .buttonStyle(.plain)
            .disabled(model.running)

            card {
                row(icon: "arrow.up.circle.fill", tint: SettingsSection.destinations.tint, title: "Subida necesaria", subtitle: uploadSubtitle) {
                    Text(uploadValue)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(FrescoColor.text)
                }
            }
        }
    }

    private func destinationCard(_ destination: Binding<StreamDestination>) -> some View {
        let item = destination.wrappedValue
        let brand = brandStyle(item.name)
        return card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    iconTile(brand.icon, tint: brand.color, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name == "RTMP" ? "RTMP personalizado" : item.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(FrescoColor.text)
                        statusChip(destinationStatus(item))
                    }
                    Spacer()
                    if item.name == "RTMP" {
                        Button(action: { model.removeDestination(item.id) }) {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(FrescoColor.muted)
                        }
                        .buttonStyle(.borderless)
                        .help("Quitar destino")
                        .disabled(model.running)
                    }
                    Toggle("", isOn: destination.enabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .tint(brand.color)
                        .disabled(model.running)
                }

                VStack(alignment: .leading, spacing: 8) {
                    fieldLabel("Servidor")
                    fieldBox {
                        TextField(serverPlaceholder(item.name), text: destination.server)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                    }

                    fieldLabel("Clave de transmisión")
                    HStack(spacing: 6) {
                        fieldBox {
                            if model.revealedKeys.contains(item.id) {
                                TextField("Pega aquí tu clave", text: destination.streamKey)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                            } else {
                                SecureField("Pega aquí tu clave", text: destination.streamKey)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                            }
                        }
                        squareButton(model.revealedKeys.contains(item.id) ? "eye.slash" : "eye", help: "Mostrar u ocultar la clave") {
                            model.toggleReveal(item.id)
                        }
                        squareButton("doc.on.clipboard", help: "Pegar desde el portapapeles") {
                            if let text = NSPasteboard.general.string(forType: .string) {
                                destination.wrappedValue.streamKey = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                    }
                }
                .disabled(model.running)
                .opacity(item.enabled ? 1 : 0.55)

                HStack(alignment: .top) {
                    Text(destinationNote(item.name))
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if let link = keyURL(item.name) {
                        Link(destination: link) {
                            HStack(spacing: 3) {
                                Text("Obtener clave")
                                Image(systemName: "arrow.up.right")
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(brand.color)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    // MARK: - Video

    private var videoSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionLabel("Escenas, Invitados (Estilo Restream / Zoom) y Transiciones GPU")
            card {
                VStack(alignment: .leading, spacing: 10) {
                    row(
                        icon: "person.2.crop.square.stack.fill",
                        tint: FrescoColor.accent,
                        title: "Transición de Escena en Vivo (60 FPS)",
                        subtitle: "Animación suave en GPU al pasar entre Intro, Yo, Yo + Invitado y Más Invitados."
                    ) {
                        HStack(spacing: 8) {
                            Picker("", selection: $model.cameraConfig.transitionKind) {
                                ForEach(SceneTransitionKind.allCases) { tr in
                                    Text(tr.rawValue).tag(tr)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)

                            Button("Probar") { model.triggerTestTransition() }
                                .controlSize(.small)
                        }
                    }
                    divider
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Tu Nombre (Host)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(FrescoColor.muted)
                                TextField("Tú (Anfitrión)", text: $model.cameraConfig.hostName)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Invitado 1")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(FrescoColor.muted)
                                TextField("Invitado 1", text: $model.cameraConfig.guest1Name)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Invitado 2")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(FrescoColor.muted)
                                TextField("Invitado 2", text: $model.cameraConfig.guest2Name)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Invitado 3")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(FrescoColor.muted)
                                TextField("Invitado 3", text: $model.cameraConfig.guest3Name)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                            }
                        }
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Título de Escena Intro")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(FrescoColor.muted)
                                TextField("COMENZAMOS EN BREVE", text: $model.cameraConfig.introTitle)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, weight: .bold))
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Subtítulo de Intro")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(FrescoColor.muted)
                                TextField("Prepara tus audífonos · Estamos en vivo", text: $model.cameraConfig.introSubtitle)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))
                            }
                        }
                        HStack {
                            Text("Puedes renombrar cualquier escena con el lápiz (✎) en el panel Escenas.")
                                .font(.system(size: 11))
                                .foregroundStyle(FrescoColor.muted)
                            Spacer()
                            Button("Restaurar 4 escenas base") {
                                model.resetDefaultScenes()
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }

            sectionLabel("Gráficos de TV en Vivo (Cintillo, Titular y Reloj)")
            card {
                VStack(alignment: .leading, spacing: 10) {
                    row(
                        icon: "tv.inset.filled",
                        tint: Color(red: 0.88, green: 0.12, blue: 0.14),
                        title: "Activar Cintillo y Gráficos de TV",
                        subtitle: "Se quema en GPU a 60 FPS dentro del video MP4 y del stream en vivo (0% CPU)."
                    ) {
                        Toggle("", isOn: $model.cameraConfig.showTurnoOverlay)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    divider
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Estilo activo: \(model.cameraConfig.bannerStyle.rawValue)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(FrescoColor.text)
                            Text("Titular: \(model.cameraConfig.turnoHeadline)")
                                .font(.system(size: 10))
                                .foregroundStyle(FrescoColor.muted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Personalizar Diseños, Mensaje y Efectos →") {
                            model.settingsSection = .tvGraphics
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.88, green: 0.12, blue: 0.14))
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
            }

            sectionLabel("Estudio de cámara GPU (Rescate M1 720p & Anti-Reflejo)")
            card {
                VStack(spacing: 0) {
                    row(
                        icon: "sparkles",
                        tint: Color(red: 0.96, green: 0.76, blue: 0.20),
                        title: "Look de cámara en Metal GPU",
                        subtitle: "Limpia el grano del sensor 720p y recupera negros profundos sin gastar CPU."
                    ) {
                        Picker("", selection: Binding(
                            get: { model.cameraConfig.preset },
                            set: { model.selectCameraLook($0) }
                        )) {
                            ForEach(CameraLookPreset.allCases) { look in
                                Text(look.rawValue).tag(look)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }
                    divider
                    sliderRow("Anti-ruido 720p (Denoise)", value: $model.cameraConfig.denoise, range: 0...1, percent: true)
                    divider
                    sliderRow("Negros profundos (Quitar gris)", value: $model.cameraConfig.blackCrush, range: 0...1, percent: true)
                    divider
                    sliderRow("Luz de rostro (Exposición)", value: $model.cameraConfig.exposure, range: -0.3...0.8, percent: true)
                    divider
                    sliderRow("Contraste cine (Curva S)", value: $model.cameraConfig.contrast, range: 0.85...1.6, percent: true)
                    divider
                    sliderRow("Nitidez (Ojos y detalle)", value: $model.cameraConfig.sharpness, range: 0...1, percent: true)
                    divider
                    sliderRow("Calidez de piel", value: $model.cameraConfig.warmth, range: -0.4...0.5, percent: true)
                    divider
                    sliderRow("Viñeta de estudio (f/1.4)", value: $model.cameraConfig.vignette, range: 0...1, percent: true)
                }
            }

            sectionLabel("Calidad de salida")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(StreamPreset.all) { preset in
                    presetCard(preset)
                }
            }
            .disabled(model.running)

            notice(
                icon: "info.circle",
                text: "Twitch y Kick recomiendan hasta 1080p60 (~6 Mb/s). 4K60 y 1080p120 están pensados para YouTube y para grabar en MP4.",
                tint: SettingsSection.video.tint
            )

            sectionLabel("Captura y grabación")
            card {
                VStack(spacing: 0) {
                    row(icon: "record.circle", tint: FrescoColor.live, title: "Grabar copia en MP4", subtitle: "Archivo maestro en Películas › Fresco, resistente a cortes.") {
                        Toggle("", isOn: $model.record).toggleStyle(.switch).labelsHidden().disabled(model.running)
                    }
                    divider
                    row(icon: "folder.fill", tint: Color(red: 0.35, green: 0.62, blue: 0.95), title: "Carpeta de grabaciones", subtitle: "~/Movies/Fresco") {
                        Button("Abrir") { model.openRecordings() }
                            .controlSize(.small)
                    }
                    divider
                    row(icon: "cursorarrow", tint: Color(white: 0.55), title: "Mostrar cursor", subtitle: "Solo cuando la fuente es la pantalla.") {
                        Toggle("", isOn: $model.showsCursor).toggleStyle(.switch).labelsHidden().disabled(model.running)
                    }
                }
            }

            sectionLabel("Encoder de hardware")
            card {
                VStack(alignment: .leading, spacing: 10) {
                    row(icon: "cpu.fill", tint: SettingsSection.video.tint, title: "Media Engine de Apple Silicon", subtitle: "Prueba 2 segundos de codificación H.264 por hardware.") {
                        Button(model.busy ? "Probando…" : "Probar") { model.probeEncoder() }
                            .controlSize(.small)
                            .disabled(model.running || model.busy)
                    }
                    if !model.encoderReport.isEmpty {
                        Text(model.encoderReport)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(FrescoColor.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.black.opacity(0.25))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .padding([.horizontal, .bottom], 12)
                    }
                }
            }
        }
    }

    private var tvGraphicsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 1. Interruptor principal
            card {
                VStack(spacing: 0) {
                    row(
                        icon: "tv.inset.filled",
                        tint: SettingsSection.tvGraphics.tint,
                        title: "Activar Cintillo y Gráficos de TV",
                        subtitle: "Quema en Metal GPU a 60 FPS los gráficos profesionales dentro de la grabación MP4 y el streaming en vivo."
                    ) {
                        Toggle("", isOn: $model.cameraConfig.showTurnoOverlay)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }

            // 2. Previsualización en Vivo del Cintillo
            sectionLabel("Vista Previa en Tiempo Real")
            card {
                VStack(spacing: 0) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(white: 0.08))
                            .frame(height: 140)

                        VStack {
                            HStack {
                                if !model.cameraConfig.turnoHashtag.isEmpty {
                                    Text(model.cameraConfig.turnoHashtag.uppercased())
                                        .font(.system(size: 9, weight: .black))
                                        .foregroundStyle(.white)
                                        .padding(4)
                                        .background(Color.black.opacity(0.4))
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                }
                                Spacer()
                                if model.cameraConfig.bannerShowLiveBadge {
                                    HStack(spacing: 3) {
                                        Circle().fill(Color.red).frame(width: 5, height: 5)
                                        Text("EN VIVO")
                                            .font(.system(size: 8, weight: .heavy))
                                            .foregroundStyle(.black)
                                    }
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.white)
                                    .clipShape(Capsule())
                                }
                            }
                            .padding(8)
                            Spacer()
                        }

                        VStack(spacing: 0) {
                            let style = model.cameraConfig.bannerStyle
                            let bc = style.bannerColor
                            let btc = style.bannerTextColor
                            let ac = style.accentLineColor
                            ZStack {
                                Color(red: bc.r, green: bc.g, blue: bc.b).opacity(bc.a)
                                VStack(spacing: 0) {
                                    Color(red: ac.r, green: ac.g, blue: ac.b).opacity(ac.a)
                                        .frame(height: 2)
                                    Spacer()
                                }
                                HStack {
                                    if model.cameraConfig.bannerShowArrows {
                                        Text("»»")
                                            .font(.system(size: 13, weight: .heavy))
                                            .foregroundStyle(Color(red: btc.r, green: btc.g, blue: btc.b).opacity(0.6))
                                            .padding(.leading, 6)
                                    }
                                    Spacer()
                                    Text(model.cameraConfig.turnoHeadline.uppercased())
                                        .font(.system(size: 13, weight: .black))
                                        .foregroundStyle(Color(red: btc.r, green: btc.g, blue: btc.b))
                                        .lineLimit(1)
                                        .shadow(color: .black.opacity(0.6), radius: 2, x: 1, y: 1)
                                    Spacer()
                                    if model.cameraConfig.bannerShowArrows {
                                        Text("««")
                                            .font(.system(size: 13, weight: .heavy))
                                            .foregroundStyle(Color(red: btc.r, green: btc.g, blue: btc.b).opacity(0.6))
                                            .padding(.trailing, 6)
                                    }
                                }
                            }
                            .frame(height: 34)

                            let tb = style.tickerBackgroundColor
                            let ttc = style.tickerTextColor
                            let tbc = style.tickerBrandColor
                            HStack(spacing: 6) {
                                Text(model.cameraConfig.turnoBrand.isEmpty ? "CONEX" : model.cameraConfig.turnoBrand.uppercased())
                                    .font(.system(size: 9, weight: .black))
                                    .foregroundStyle(Color(red: tbc.r, green: tbc.g, blue: tbc.b))
                                    .padding(.leading, 8)

                                Rectangle()
                                    .fill(style.isDarkTicker ? Color.white.opacity(0.2) : Color.black.opacity(0.3))
                                    .frame(width: 1, height: 12)

                                Text(model.cameraConfig.turnoTicker.isEmpty ? "Sin mensaje" : model.cameraConfig.turnoTicker)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(Color(red: ttc.r, green: ttc.g, blue: ttc.b))
                                    .lineLimit(1)

                                Spacer()

                                if model.cameraConfig.turnoShowClock {
                                    Text("🕒 22:30:00")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color(red: ttc.r, green: ttc.g, blue: ttc.b).opacity(0.8))
                                        .padding(.trailing, 8)
                                }
                            }
                            .frame(height: 22)
                            .background(Color(red: tb.r, green: tb.g, blue: tb.b).opacity(tb.a))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .padding(12)
                }
            }

            // 3. Selector Visual de Estilos / Diseños
            sectionLabel("Diseño y Efecto Visual")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(TVBannerStyle.allCases) { st in
                    let isSelected = model.cameraConfig.bannerStyle == st
                    Button(action: { model.cameraConfig.bannerStyle = st }) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(Color(red: st.bannerColor.r, green: st.bannerColor.g, blue: st.bannerColor.b))
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle().stroke(Color.white.opacity(0.4), lineWidth: 1)
                                )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(st.rawValue)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(FrescoColor.text)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(SettingsSection.tvGraphics.tint)
                            }
                        }
                        .padding(10)
                        .background(isSelected ? SettingsSection.tvGraphics.tint.opacity(0.15) : Color(white: 0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(isSelected ? SettingsSection.tvGraphics.tint : Color.white.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // 4. Mensaje Inferior (Ticker)
            sectionLabel("Mensaje Inferior (Opiniones, Avisos, Canción o Redes)")
            card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Texto que corre en la barra blanca/inferior del programa:")
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                        .padding(.horizontal, 14)
                        .padding(.top, 12)

                    TextField("Escribe aquí el mensaje inferior...", text: $model.cameraConfig.turnoTicker)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .padding(.horizontal, 14)

                    Text("Presets rápidos con 1-click:")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(FrescoColor.muted)
                        .padding(.horizontal, 14)

                    VStack(alignment: .leading, spacing: 6) {
                        tickerPresetButton(
                            title: "💬 Opiniones del programa",
                            message: "Las opiniones vertidas en este programa son de exclusiva responsabilidad de quienes las emiten."
                        )
                        tickerPresetButton(
                            title: "🎸 Cover en Vivo / Acústico",
                            message: "Cover en vivo · Guitarra y voz en directo a 60 FPS · Behringer UM2"
                        )
                        tickerPresetButton(
                            title: "📱 WhatsApp & Peticiones",
                            message: "Escríbenos en el chat y pide tu canción favorita para tocarla en vivo"
                        )
                        tickerPresetButton(
                            title: "📸 Redes Sociales",
                            message: "Síguenos y suscríbete · Transmisión en vivo por Conex Studio"
                        )
                        tickerPresetButton(
                            title: "🎮 Gameplay & Charla",
                            message: "Jugando en directo a 1080p60 · ¡Bienvenido al chat!"
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }

            // 5. Titular Principal y Marca
            sectionLabel("Titular Principal y Marca del Canal")
            card {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Titular Rojo Principal (En mayúsculas)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(FrescoColor.muted)
                        TextField("EN VIVO · SESIÓN DE COVERS & ESTUDIO", text: $model.cameraConfig.turnoHeadline)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, weight: .bold))

                        HStack(spacing: 6) {
                            headlinePresetChip("🎸 COVERS") {
                                model.cameraConfig.turnoHeadline = "EN VIVO · SESIÓN DE COVERS & ESTUDIO"
                            }
                            headlinePresetChip("🎮 GAMER") {
                                model.cameraConfig.turnoHeadline = "MODO GAMER · GAMEPLAY & TRANSMISIÓN"
                            }
                            headlinePresetChip("🎙️ PODCAST") {
                                model.cameraConfig.turnoHeadline = "PODCAST EN VIVO · CONEX STUDIO"
                            }
                            headlinePresetChip("⚡ GREEN DAY") {
                                model.cameraConfig.turnoHeadline = "ACÚSTICO EN VIVO · GREEN DAY DOOKIE"
                            }
                        }
                        .padding(.top, 2)
                    }

                    divider

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Marca / Canal (Barra Inferior)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(FrescoColor.muted)
                            TextField("CONEX", text: $model.cameraConfig.turnoBrand)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, weight: .bold))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Hashtag")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(FrescoColor.muted)
                            TextField("#CONEX EN VIVO", text: $model.cameraConfig.turnoHashtag)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                        }
                    }

                    divider
                    Text("Logotipo del programa")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FrescoColor.muted)
                    LogoEditor(model: model)
                }
                .padding(14)
            }

            // 6. Efectos y Adornos
            sectionLabel("Efectos y Adornos Visuales")
            card {
                VStack(spacing: 0) {
                    row(
                        icon: "chevron.left.forwardslash.chevron.right",
                        tint: Color(red: 0.96, green: 0.55, blue: 0.20),
                        title: "Flechas decorativas »» ««",
                        subtitle: "Muestra las flechas de estilo noticiero en los costados del titular."
                    ) {
                        Toggle("", isOn: $model.cameraConfig.bannerShowArrows)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    divider
                    row(
                        icon: "clock.fill",
                        tint: Color(red: 0.25, green: 0.52, blue: 0.96),
                        title: "Reloj digital en vivo (🕒 HH:mm:ss)",
                        subtitle: "Hora sincronizada con macOS al segundo en la esquina derecha de la barra inferior."
                    ) {
                        Toggle("", isOn: $model.cameraConfig.turnoShowClock)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    divider
                    row(
                        icon: "dot.radiowaves.left.and.right",
                        tint: Color(red: 0.88, green: 0.12, blue: 0.14),
                        title: "Insignia \"● EN VIVO\"",
                        subtitle: "Pastilla blanca con punto rojo, arriba a la derecha. Con Editar la mueves. Apágala si no la quieres en el aire."
                    ) {
                        Toggle("", isOn: $model.cameraConfig.bannerShowLiveBadge)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }
        }
    }

    private func tickerPresetButton(title: String, message: String) -> some View {
        Button(action: { model.cameraConfig.turnoTicker = message }) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(FrescoColor.text)
                Text("— \(message)")
                    .font(.system(size: 10))
                    .foregroundStyle(FrescoColor.muted)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "arrow.turn.down.left")
                    .font(.system(size: 9))
                    .foregroundStyle(SettingsSection.tvGraphics.tint)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(white: 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }

    private func headlinePresetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color(white: 0.16))
                .foregroundStyle(FrescoColor.text)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func presetCard(_ preset: StreamPreset) -> some View {
        let selected = model.presetID == preset.id
        let tint = SettingsSection.video.tint
        return Button(action: { model.presetID = preset.id }) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(preset.name)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(FrescoColor.text)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected ? tint : FrescoColor.muted.opacity(0.5))
                }
                Text("\(preset.width)×\(preset.height) · \(preset.fps) fps")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(FrescoColor.muted)
                HStack(spacing: 6) {
                    Text(String(format: "%.1f Mb/s", Double(preset.videoBitrate) / 1_000_000))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.07))
                        .clipShape(Capsule())
                        .foregroundStyle(FrescoColor.text)
                    Text(presetUse(preset.id))
                        .font(.system(size: 10))
                        .foregroundStyle(selected ? tint : FrescoColor.muted)
                        .lineLimit(1)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? tint.opacity(0.12) : FrescoColor.panel)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? tint : FrescoColor.line.opacity(0.7), lineWidth: selected ? 1.5 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Audio

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionLabel("Entradas")
            card {
                VStack(spacing: 0) {
                    row(icon: "macbook", tint: Color(red: 0.35, green: 0.62, blue: 0.95), title: "Audio del Mac", subtitle: "Todo lo que suena en el Mac: YouTube, Spotify, Capzule, pistas de fondo.") {
                        Toggle("", isOn: $model.systemAudio).toggleStyle(.switch).labelsHidden().disabled(model.running)
                    }
                    if model.systemAudio && !model.screenGranted {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("macOS entrega el audio del Mac a través del permiso de Grabación de pantalla. Sin él, este canal queda en silencio.")
                                .font(.system(size: 11))
                                .foregroundStyle(FrescoColor.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Dar permiso") { model.askScreen() }
                                .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color.orange.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    }
                    divider
                    row(icon: "cable.connector", tint: SettingsSection.audio.tint, title: "Micrófono de la cámara / iPhone", subtitle: "El audio que llega junto con la cámara elegida.") {
                        Toggle("", isOn: $model.cameraMic).toggleStyle(.switch).labelsHidden().disabled(model.running)
                    }
                    divider
                    row(icon: "mic.fill", tint: Color(red: 0.6, green: 0.45, blue: 0.95), title: "Micrófono del Mac", subtitle: "La entrada predeterminada de macOS (Ajustes › Sonido › Entrada).") {
                        Toggle("", isOn: $model.macMic).toggleStyle(.switch).labelsHidden().disabled(model.running)
                    }
                }
            }

            sectionLabel("Procesamiento")
            card {
                VStack(spacing: 0) {
                    row(icon: "guitars.fill", tint: Color(red: 0.95, green: 0.6, blue: 0.2), title: "Modo Behringer UM2", subtitle: "Separa Ch 1 (voz) y Ch 2 (guitarra) y los centra en estéreo.") {
                        Toggle("", isOn: $model.audioConfig.um2Mode).toggleStyle(.switch).labelsHidden()
                    }
                    divider
                    row(icon: "sparkles", tint: Color(red: 0.95, green: 0.8, blue: 0.2), title: "Auto-Master YouTube", subtitle: "Nivela hacia −14 LUFS con limitador a −1 dBFS.") {
                        Toggle("", isOn: $model.audioConfig.autoMaster).toggleStyle(.switch).labelsHidden()
                    }
                    divider
                    sliderRow("Reverb de voz", value: $model.audioConfig.voiceReverb, range: 0...1, percent: true)
                    divider
                    sliderRow("Calidez de guitarra", value: $model.audioConfig.guitarWarmth, range: 0...1, percent: true)
                }
            }

            sectionLabel("Niveles")
            card {
                VStack(spacing: 0) {
                    sliderRow("Audio del Mac", value: $model.audioConfig.desktopGain, range: 0...1.5, percent: false)
                    divider
                    sliderRow("Voz (Ch 1)", value: $model.audioConfig.voiceGain, range: 0...4, percent: false)
                    divider
                    sliderRow("Guitarra (Ch 2)", value: $model.audioConfig.guitarGain, range: 0...2, percent: false)
                    divider
                    sliderRow("Micrófono del Mac", value: $model.audioConfig.macMicGain, range: 0...4, percent: false)
                }
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, percent: Bool) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(FrescoColor.text)
                .frame(width: 140, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
            Text(percent ? "\(Int(value.wrappedValue * 100))%" : dbText(value.wrappedValue))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(FrescoColor.muted)
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Permisos

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                VStack(spacing: 0) {
                    permissionRow(
                        icon: "camera.fill", tint: SettingsSection.permissions.tint,
                        title: "Cámara", subtitle: "iPhone (Continuity) o cámara del Mac.",
                        status: model.cameraAuth,
                        request: { model.askCamera(); model.refreshPermissions() },
                        pane: "Privacy_Camera"
                    )
                    divider
                    permissionRow(
                        icon: "mic.fill", tint: SettingsSection.audio.tint,
                        title: "Micrófono", subtitle: "Behringer UM2, micrófono del iPhone o del Mac.",
                        status: model.micAuth,
                        request: { model.askMicrophone() },
                        pane: "Privacy_Microphone"
                    )
                    divider
                    row(icon: "rectangle.dashed.badge.record", tint: Color(red: 0.35, green: 0.62, blue: 0.95), title: "Grabación de pantalla y audio", subtitle: "Para capturar la pantalla y el audio del Mac.") {
                        HStack(spacing: 8) {
                            statusChip(model.screenGranted ? ("Concedido", .green) : ("Pendiente", .orange))
                            if !model.screenGranted {
                                Button("Dar permiso") { model.askScreen() }
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }

            if !model.screenGranted {
                notice(
                    icon: "arrow.clockwise.circle",
                    text: "Después de activar Grabación de pantalla en Ajustes del Sistema, macOS exige reabrir la app para aplicarlo.",
                    tint: SettingsSection.video.tint
                )
                Button(action: { model.relaunch() }) {
                    Label("Reiniciar Conex Studio", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .tint(FrescoColor.accent)
                .disabled(model.running)
            }

            Button(action: { model.refreshPermissions() }) {
                Label("Volver a comprobar", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(FrescoColor.accent)
        }
    }

    private func permissionRow(icon: String, tint: Color, title: String, subtitle: String, status: AVAuthorizationStatus, request: @escaping () -> Void, pane: String) -> some View {
        row(icon: icon, tint: tint, title: title, subtitle: subtitle) {
            HStack(spacing: 8) {
                statusChip(authChip(status))
                switch status {
                case .notDetermined:
                    Button("Permitir", action: request).controlSize(.small)
                case .denied, .restricted:
                    Button("Abrir Ajustes") { model.openPrivacyPane(pane) }.controlSize(.small)
                default:
                    EmptyView()
                }
            }
        }
    }

    // MARK: - Acerca de

    private var aboutSection: some View {
        VStack(spacing: 14) {
            card {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 96, height: 96)
                        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                    Text("Conex Studio")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(FrescoColor.text)
                    Text("Versión \(appVersion)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(FrescoColor.muted)
                    Text("Estudio de covers y streaming nativo para Apple Silicon. Swift puro: sin Electron, sin Chromium, sin plugins.")
                        .font(.system(size: 12))
                        .foregroundStyle(FrescoColor.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                    HStack(spacing: 6) {
                        statusChip(("Media Engine H.264", SettingsSection.video.tint))
                        statusChip(("Behringer UM2", SettingsSection.audio.tint))
                        statusChip(("MP4 + RTMP", SettingsSection.destinations.tint))
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
            }
        }
    }

    // MARK: - Canal YouTube

    private var youtubeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            notice(
                icon: "checkmark.circle.fill",
                text: "Para transmitir no necesitas nada de esta sección: la clave va en Destinos y basta con apretar Transmitir. Esto es opcional y sirve para leer el chat y programar directos desde la app.",
                tint: .green
            )
            notice(
                icon: "play.rectangle.fill",
                text: "Canal: \(YouTubeChannelTarget.title) (@\(YouTubeChannelTarget.handle)). Crea un cliente OAuth de escritorio en Google Cloud (gratis, sin tarjeta), activa YouTube Data API v3 y entra con la cuenta dueña del canal. Deja la app «En producción»: en modo Prueba, Google corta el acceso cada 7 días.",
                tint: SettingsSection.youtube.tint
            )
            Link(destination: YouTubeChannelTarget.streamsURL) {
                HStack(spacing: 4) {
                    Text("Abrir @\(YouTubeChannelTarget.handle)")
                    Image(systemName: "arrow.up.right")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SettingsSection.youtube.tint)
            }
            Link(destination: URL(string: "https://console.cloud.google.com/apis/credentials")!) {
                HStack(spacing: 4) {
                    Text("Abrir credenciales de Google Cloud")
                    Image(systemName: "arrow.up.right")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SettingsSection.youtube.tint)
            }

            card {
                VStack(alignment: .leading, spacing: 10) {
                    fieldLabel("ID de cliente")
                    fieldBox {
                        TextField("xxxx.apps.googleusercontent.com", text: $model.ytClientID)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    fieldLabel("Secreto")
                    fieldBox {
                        SecureField("Secreto del cliente", text: $model.ytClientSecret)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    if let problem = StudioModel.clientProblem(id: model.ytClientID, secret: model.ytClientSecret) {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Button(model.ytConnected ? "Reconectar" : "Conectar") {
                            model.startYouTubeConnect()
                        }
                        .disabled(model.ytBusy || StudioModel.clientProblem(id: model.ytClientID, secret: model.ytClientSecret) != nil)
                        if model.ytBusy, model.ytConnectTask != nil {
                            Button("Cancelar") { model.cancelYouTubeConnect() }
                        }
                        Button("Desconectar") { model.disconnectYouTube() }
                            .disabled(!model.ytConnected && model.youtube.refreshToken.isEmpty)
                        Spacer()
                        if model.ytBusy { ProgressView().controlSize(.small) }
                    }
                    Text(model.ytChannel.isEmpty ? model.ytStatus : "\(model.ytChannel) · \(model.ytStatus)")
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            }
            .onChange(of: model.ytClientID) { _, _ in model.rememberYouTubeClient() }
            .onChange(of: model.ytClientSecret) { _, _ in model.rememberYouTubeClient() }

            card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(model.ytViewers.map { "\($0) viendo" } ?? "Espectadores al conectar")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(FrescoColor.text)
                        Spacer()
                        Button("Traer directo") { Task { await model.refreshYouTube() } }
                            .disabled(model.ytBusy || !model.ytConnected)
                    }
                    fieldLabel("Título")
                    fieldBox {
                        TextField("Título del directo", text: $model.ytTitle)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                    }
                    fieldLabel("Descripción")
                    fieldBox {
                        TextEditor(text: $model.ytDescription)
                            .font(.system(size: 12))
                            .frame(minHeight: 72)
                            .scrollContentBackground(.hidden)
                    }
                    HStack {
                        Button("Publicar") { Task { await model.publishYouTube() } }
                            .buttonStyle(.borderedProminent)
                            .tint(SettingsSection.youtube.tint)
                            .disabled(model.ytBusy || model.ytBroadcastID.isEmpty)
                        Spacer()
                    }
                }
                .padding(14)
            }

            sectionLabel("Comentarios en el programa")
            card {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Mostrar en el programa", isOn: chatBool(\.showOnProgram))
                    Toggle("Insignias de rol", isOn: chatBool(\.showRoles))
                    Toggle("Ocultar !comandos", isOn: chatBool(\.hideCommands))
                    Toggle("Solo Super Chats", isOn: chatBool(\.onlySuper))
                    HStack {
                        Text("Esquina")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("Esquina", selection: Binding(
                            get: { model.cameraConfig.chatStyle.corner },
                            set: { model.cameraConfig.chatStyle.corner = $0 }
                        )) {
                            ForEach(ChatDockCorner.allCases) { corner in
                                Text(corner.rawValue).tag(corner)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 160)
                    }
                    HStack {
                        Text("Recuadro")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("Recuadro", selection: Binding(
                            get: { model.cameraConfig.chatStyle.frame },
                            set: { model.cameraConfig.chatStyle.frame = $0 }
                        )) {
                            ForEach(ChatFrameStyle.allCases) { frame in
                                Text(frame.rawValue).tag(frame)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 160)
                    }
                    ChatFrameSample(frame: model.cameraConfig.chatStyle.frame)
                    Stepper("Líneas: \(model.cameraConfig.chatStyle.maxLines)", value: Binding(
                        get: { model.cameraConfig.chatStyle.maxLines },
                        set: { model.cameraConfig.chatStyle.maxLines = min(6, max(1, $0)) }
                    ), in: 1...6)
                    HStack {
                        Text("Opacidad")
                        Slider(value: Binding(
                            get: { Double(model.cameraConfig.chatStyle.opacity) },
                            set: { model.cameraConfig.chatStyle.opacity = Float($0) }
                        ), in: 0.4...1)
                    }
                    HStack {
                        Text("Tamaño")
                        Slider(value: Binding(
                            get: { Double(model.cameraConfig.chatStyle.fontScale) },
                            set: { model.cameraConfig.chatStyle.fontScale = Float($0) }
                        ), in: 0.8...1.4)
                    }
                    fieldLabel("Palabras ocultas, separadas por coma")
                    fieldBox {
                        TextField("spoiler, enlace", text: Binding(
                            get: { model.cameraConfig.chatStyle.blockedWords },
                            set: { model.cameraConfig.chatStyle.blockedWords = $0 }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    }
                }
                .font(.system(size: 12))
                .padding(14)
            }
        }
    }

    private func chatBool(_ key: WritableKeyPath<YouTubeChatStyle, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.cameraConfig.chatStyle[keyPath: key] },
            set: { model.cameraConfig.chatStyle[keyPath: key] = $0 }
        )
    }

    // MARK: - Invitados

    private var guestsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            notice(
                icon: "iphone",
                text: "El iPhone abre la cámara solo con un enlace https. El botón crea ese enlace con cloudflared, si ya lo instalaste. El http de tu red no sirve para la cámara.",
                tint: SettingsSection.guests.tint
            )
            ForEach(0..<3, id: \.self) { slot in
                card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(model.seats.indices.contains(slot) && model.seats[slot].linked ? FrescoColor.accent : Color.white.opacity(0.2))
                                .frame(width: 8, height: 8)
                            TextField("Nombre", text: Binding(
                                get: { model.seats.indices.contains(slot) ? model.seats[slot].name : "" },
                                set: { model.renameSeat(slot, name: $0) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            Text(model.seats.indices.contains(slot) && model.seats[slot].linked ? "en el programa" : "libre")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(FrescoColor.muted)
                        }
                        Picker("Fuente", selection: Binding(
                            get: { model.seats.indices.contains(slot) ? model.seats[slot].sourceID : "" },
                            set: { model.userChoseSeat(slot, sourceID: $0) }
                        )) {
                            Text("Sin fuente de este Mac").tag("")
                            ForEach(model.sources.filter { $0.id != model.sourceID }) { source in
                                Text(source.title).tag(source.id)
                            }
                        }
                    }
                    .padding(12)
                }
            }

            card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Button(model.inviteBusy ? "Creando enlace…" : "Crear enlace para WhatsApp") {
                            model.createInvite()
                        }
                        .disabled(model.inviteBusy)
                        Button("Copiar") { model.copyInvite() }
                        Button("WhatsApp") { model.shareWhatsApp() }
                        Spacer()
                    }
                    Text(model.inviteStatus)
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if !model.inviteURL.isEmpty {
                        Text(model.inviteURL)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(FrescoColor.text)
                            .textSelection(.enabled)
                        if let image = conexQR(model.inviteURL) {
                            Image(nsImage: image)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 140, height: 140)
                                .padding(8)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    Text("Red local, sin cámara: \(model.invites.lanURL())")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(FrescoColor.muted)
                        .textSelection(.enabled)
                }
                .padding(14)
            }
        }
    }

    // MARK: - Fondo

    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionLabel("Fuentes de imagen y video en esta escena")
            card {
                VStack(alignment: .leading, spacing: 10) {
                    row(
                        icon: "photo.badge.plus",
                        tint: FrescoColor.accent,
                        title: "Imagen al lado de tu cara",
                        subtitle: "JPG, PNG, HEIC o WebP. Se coloca automáticamente junto a ti y puedes moverla u ordenarla en Fuentes."
                    ) {
                        Button("Agregar imagen…") { model.addImageSource() }
                    }
                    divider
                    row(
                        icon: "film.stack",
                        tint: Color.purple,
                        title: "Video en esta escena",
                        subtitle: "MP4, MOV o M4V en bucle o con pausa, al lado de tu cara o como fondo. Se ordena como en OBS."
                    ) {
                        Button("Agregar video…") { model.addVideoSource() }
                    }
                    Text("También tienes los botones directos + Imagen y + Video arriba del panel Fuentes, donde puedes subir o bajar cualquier capa.")
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                }
            }

            sectionLabel("Música y fondo global")
            notice(
                icon: "speedometer",
                text: "La música se prepara en una cola aparte y el programa solo copia muestras. Las imágenes se convierten una vez en GPU y el video suelta cuadros atrasados sin frenar la transmisión.",
                tint: SettingsSection.media.tint
            )
            card {
                VStack(alignment: .leading, spacing: 10) {
                    row(icon: "music.note", tint: SettingsSection.media.tint, title: "Música de fondo", subtitle: model.musicTitle.isEmpty ? "Ningún archivo" : model.musicTitle) {
                        HStack(spacing: 6) {
                            Button("Elegir") { model.pickMusic() }
                            Button("Quitar") { model.clearMusic() }
                                .disabled(model.musicTitle.isEmpty)
                        }
                    }
                    Text("El silencio de la pista está en el mezclador, canal Pista. Si el monitoreo está activo, la pista también sale por los audífonos.")
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                        .padding(.horizontal, 14)
                    divider
                    row(icon: "photo", tint: SettingsSection.media.tint, title: "Fondo global (imagen)", subtitle: "JPG, PNG o HEIC. Queda fija detrás del programa en todas las escenas.") {
                        Button("Elegir") { model.pickBackdropImage() }
                    }
                    divider
                    row(icon: "film", tint: SettingsSection.media.tint, title: "Fondo global (video)", subtitle: model.backdropTitle.isEmpty ? "MP4 o MOV, en bucle" : model.backdropTitle) {
                        HStack(spacing: 6) {
                            Button("Elegir") { model.pickBackdropVideo() }
                            Button("Quitar fondo") { model.clearBackdropFile() }
                                .disabled(model.backdropTitle.isEmpty)
                        }
                    }
                    Text("En Solo Yo y Solo Pantalla el fondo ocupa el cuadro y tú pasas a un recuadro. La música sola no cambia la imagen.")
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                }
            }

            sectionLabel("Ahora suena")
            card {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Mostrar la tarjeta", isOn: $model.cameraConfig.showNowPlaying)
                    fieldLabel("Tema")
                    fieldBox {
                        TextField("Nombre del tema", text: $model.cameraConfig.nowPlayingTitle)
                            .textFieldStyle(.plain)
                    }
                    fieldLabel("Artista")
                    fieldBox {
                        TextField("Artista", text: $model.cameraConfig.nowPlayingArtist)
                            .textFieldStyle(.plain)
                    }
                }
                .padding(14)
            }
        }
    }

    // MARK: - Piezas reutilizables

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FrescoColor.panel)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(FrescoColor.line.opacity(0.7), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func row<Trailing: View>(icon: String, tint: Color, title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            iconTile(icon, tint: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(FrescoColor.text)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(FrescoColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var divider: some View {
        Rectangle()
            .fill(FrescoColor.line.opacity(0.6))
            .frame(height: 1)
            .padding(.leading, 54)
    }

    private func iconTile(_ name: String, tint: Color, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [tint, tint.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            )
            .clipShape(RoundedRectangle(cornerRadius: size * 0.26))
    }

    private func statusChip(_ chip: (String, Color)) -> some View {
        Text(chip.0)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(chip.1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(chip.1.opacity(0.15))
            .clipShape(Capsule())
    }

    private func notice(icon: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(FrescoColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(tint.opacity(0.10))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(tint.opacity(0.25), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(FrescoColor.muted)
            .padding(.leading, 4)
            .padding(.bottom, -6)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(FrescoColor.muted)
    }

    private func fieldBox<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Color.black.opacity(0.28))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(FrescoColor.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func squareButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(FrescoColor.text)
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(FrescoColor.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Datos

    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(short) (\(build))"
    }

    private var uploadValue: String {
        let count = model.enabledCount
        guard count > 0 else { return "—" }
        return String(format: "%.1f Mb/s", estimatedUploadMbps(preset: model.preset, destinations: count))
    }

    private var uploadSubtitle: String {
        let count = model.enabledCount
        guard count > 0 else { return "Activa al menos un destino." }
        return "\(model.preset.name) hacia \(count) \(count == 1 ? "destino" : "destinos"). Deja un 30 % de margen en tu conexión."
    }

    private func isReady(_ destination: StreamDestination) -> Bool {
        !destination.server.trimmingCharacters(in: .whitespaces).isEmpty
            && !destination.streamKey.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func destinationStatus(_ destination: StreamDestination) -> (String, Color) {
        guard destination.enabled else { return ("Apagado", FrescoColor.muted) }
        if destination.server.trimmingCharacters(in: .whitespaces).isEmpty { return ("Falta el servidor", .orange) }
        if destination.streamKey.trimmingCharacters(in: .whitespaces).isEmpty { return ("Falta la clave", .orange) }
        return ("Listo para transmitir", .green)
    }

    private func authChip(_ status: AVAuthorizationStatus) -> (String, Color) {
        switch status {
        case .authorized: return ("Concedido", .green)
        case .notDetermined: return ("Sin pedir", FrescoColor.muted)
        default: return ("Denegado", FrescoColor.live)
        }
    }

    private func brandStyle(_ name: String) -> (icon: String, color: Color) {
        switch name {
        case "YouTube": return ("play.rectangle.fill", Color(red: 0.93, green: 0.16, blue: 0.16))
        case "Twitch": return ("gamecontroller.fill", Color(red: 0.57, green: 0.27, blue: 1.0))
        case "Kick": return ("bolt.fill", Color(red: 0.32, green: 0.85, blue: 0.25))
        default: return ("server.rack", Color(white: 0.5))
        }
    }

    private func keyURL(_ name: String) -> URL? {
        switch name {
        case "YouTube": return URL(string: "https://studio.youtube.com/channel/UC/livestreaming")
        case "Twitch": return URL(string: "https://dashboard.twitch.tv/settings/stream")
        case "Kick": return URL(string: "https://kick.com/dashboard/settings/stream")
        default: return nil
        }
    }

    private func presetUse(_ id: String) -> String {
        switch id {
        case "4k60": return "YouTube 4K · máster"
        case "1080p120": return "Grabación ultra fluida"
        case "1080p60": return "Twitch · Kick · YouTube"
        default: return "Conexiones lentas"
        }
    }

    private func serverPlaceholder(_ name: String) -> String {
        if name == "Kick" { return "rtmps://….global-contribute.live-video.net:443/app" }
        return "rtmp://…"
    }

    private func destinationNote(_ name: String) -> String {
        switch name {
        case "YouTube": return "Servidor y clave en YouTube Studio › Emitir en directo."
        case "Twitch": return "Servidor clásico: rtmp://live.twitch.tv/app"
        case "Kick": return "Cada cuenta tiene su propia URL. Panel › Ajustes › Stream."
        default: return "Servidor y clave por separado, o una URL completa."
        }
    }

    private func dbText(_ gain: Float) -> String {
        if gain <= 0.001 { return "−∞ dB" }
        return String(format: "%+.1f dB", 20 * log10(gain))
    }
}
