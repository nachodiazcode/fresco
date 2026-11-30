import AppKit
import FrescoCore
import SwiftUI

private struct MixerLane: Identifiable {
    var id: String
    var title: String
}

struct OBSDocksView: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        HStack(spacing: 8) {
            // DOCK 3: Mezclador de Audio (Vúmetros dinámicos)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "waveform")
                        .font(.system(size: 10))
                        .foregroundStyle(FrescoColor.accent)
                    Text("MEZCLADOR DE AUDIO")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(FrescoColor.muted)
                    mixerAddButton
                    Spacer()
                    Button(action: { model.audioConfig.monitorEnabled.toggle() }) {
                        HStack(spacing: 4) {
                            Image(systemName: model.audioConfig.monitorEnabled ? "headphones" : "speaker.slash.fill")
                                .font(.system(size: 9))
                            Text(model.audioConfig.monitorEnabled ? "Monitoreo ON" : "Monitoreo OFF")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(model.audioConfig.monitorEnabled ? FrescoColor.accent.opacity(0.22) : Color.white.opacity(0.06))
                        .foregroundStyle(model.audioConfig.monitorEnabled ? FrescoColor.accent : FrescoColor.muted)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Escuchar tu guitarra y micrófono en vivo por los audífonos")
                }
                .padding(.bottom, 2)

                AudioMixerDockView(model: model)
                    .frame(maxHeight: .infinity)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(dockWell)
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(FrescoColor.line.opacity(0.6), lineWidth: 1))

            // DOCK 4: Controles Principales
            dockContainer(title: "Controles", icon: "antenna.radiowaves.left.and.right", width: 205) {
                controlsDock
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(height: 248)
        .background(FrescoColor.panel)
        .overlay(alignment: .top) {
            Rectangle().fill(FrescoColor.line).frame(height: 1)
        }
    }

    private var mixerAddButton: some View {
        Menu {
            if hiddenMixerLanes.isEmpty {
                Button("Todas las pistas están visibles") {}
                    .disabled(true)
            } else {
                ForEach(hiddenMixerLanes) { lane in
                    Button(lane.title) { model.showMixerLane(lane.id) }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(FrescoColor.accent)
                .frame(width: 16, height: 16)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Agregar una pista al mezclador")
    }

    private var hiddenMixerLanes: [MixerLane] {
        var lanes = [
            MixerLane(id: "desktop", title: "Audio Mac"),
            MixerLane(id: "voice", title: model.audioConfig.um2Mode ? "Voz (Ch 1)" : "Mic cámara"),
            MixerLane(id: "bed", title: "Pista"),
            MixerLane(id: "guest", title: "Invitados"),
            MixerLane(id: "macMic", title: "Mic Mac"),
        ]
        if model.audioConfig.um2Mode {
            lanes.insert(MixerLane(id: "guitar", title: "Guitarra (Ch 2)"), at: 2)
        }
        return lanes.filter { model.mixerHidden.contains($0.id) }
    }

    // MARK: - Contenedor genérico para cada Dock de OBS
    private func dockContainer<Content: View>(title: String, icon: String, width: CGFloat?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(FrescoColor.accent)
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(FrescoColor.muted)
                Spacer()
            }
            .padding(.bottom, 2)

            content()
                .frame(maxHeight: .infinity)
        }
        .padding(8)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background(dockWell)
        .cornerRadius(6)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(FrescoColor.line.opacity(0.6), lineWidth: 1))
    }


    // Las fuentes viven ahora en el panel de la izquierda (ProjectSidebar), por escena.
    private var dockWell: Color {
        Color(red: 12.0 / 255, green: 28.0 / 255, blue: 54.0 / 255)
    }

    // MARK: - Dock 4: Controles Principales
    // Botones parejos como los de OBS: cada uno dice lo que hace y cambia de color cuando está activo.
    private var controlsDock: some View {
        VStack(spacing: 5) {
            Button(action: { model.toggleStreaming() }) {
                HStack(spacing: 6) {
                    if model.starting {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: model.publishing ? "stop.fill" : "dot.radiowaves.left.and.right")
                    }
                    Text(model.publishing ? "Detener transmisión" : (model.starting ? "Conectando… · Cancelar" : "Iniciar transmisión"))
                    if model.publishing {
                        Text(Self.clock(model.streamingDuration)).monospacedDigit().opacity(0.85)
                    }
                }
            }
            .buttonStyle(OBSControlButtonStyle(active: model.publishing || model.starting, tint: FrescoColor.live))
            .disabled(model.busy && !model.starting && !model.publishing)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Transmitir a los destinos encendidos (⌘↩)")

            Button(action: { model.toggleRecording() }) {
                HStack(spacing: 6) {
                    Image(systemName: model.recording ? "stop.fill" : "record.circle")
                    Text(model.recording ? "Detener grabación" : "Iniciar grabación")
                    if model.recording {
                        Text(Self.clock(model.recordingDuration)).monospacedDigit().opacity(0.85)
                    }
                }
            }
            .buttonStyle(OBSControlButtonStyle(active: model.recording, tint: Color(red: 0.72, green: 0.13, blue: 0.20)))
            .disabled(model.starting || (model.busy && !model.running))
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .help("Graba un MP4 en Películas › Fresco. Se puede con o sin transmitir (⇧⌘R)")

            Button(action: { model.togglePause() }) {
                HStack(spacing: 6) {
                    Image(systemName: model.paused ? "play.fill" : "pause.fill")
                    Text(model.paused ? "Volver al aire" : "Pausar transmisión")
                    if model.paused, let since = model.pausedSince {
                        Text(since, style: .timer).monospacedDigit().opacity(0.85)
                    }
                }
            }
            .buttonStyle(OBSControlButtonStyle(active: model.paused, tint: Color.orange.opacity(0.9)))
            .disabled(!model.publishing)
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .help("Tapa la cámara con «\(model.cameraConfig.pauseTitle)» y calla los micrófonos sin cortar el directo (⇧⌘P)")

            Button(action: { model.openLivePlanner() }) {
                HStack(spacing: 6) {
                    Image(systemName: model.plannedBroadcast == nil ? "calendar.badge.plus" : "calendar.badge.clock")
                    Text("Preparar directo")
                }
            }
            .buttonStyle(OBSControlButtonStyle())
            .help("Título, descripción, privacidad, latencia, miniatura y enlace para compartir")

            HStack(spacing: 5) {
                Picker("Calidad", selection: $model.presetID) {
                    ForEach(StreamPreset.all) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .disabled(model.running)
                .help(model.running ? "La calidad se elige antes de salir al aire" : "Calidad del directo")

                Button(action: { model.openSettings(.destinations) }) {
                    Image(systemName: "gearshape.fill")
                }
                .buttonStyle(OBSControlButtonStyle())
                .frame(width: 34)
                .help("Ajustes (⌘,)")
                .keyboardShortcut(",", modifiers: .command)
            }

            Spacer(minLength: 0)
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
}

/// Botón de los Controles, a la manera de OBS: ancho completo, gris cuando está quieto y de color cuando está activo.
struct OBSControlButtonStyle: ButtonStyle {
    var active = false
    var tint: Color = FrescoColor.accent

    func makeBody(configuration: Configuration) -> some View {
        OBSControlButtonBody(configuration: configuration, active: active, tint: tint)
    }
}

private struct OBSControlButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let active: Bool
    let tint: Color
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(active ? Color.white : FrescoColor.text)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 27)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(active ? tint : Color.white.opacity(configuration.isPressed ? 0.18 : 0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(Color.white.opacity(active ? 0.25 : 0.08), lineWidth: 1)
            )
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

struct ChatFrameSample: View {
    var frame: ChatFrameStyle

    var body: some View {
        VStack(alignment: .leading, spacing: frame == .column ? 4 : 6) {
            bubble("Super chat", "CLP 1.000", superChat: true)
            bubble("hincha", "Vamos la U", superChat: false)
        }
        .padding(frame == .column ? 8 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(frame == .column ? Color.black.opacity(0.5) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            if frame == .column {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(glow, lineWidth: 2)
                    .shadow(color: glow.opacity(0.85), radius: 5)
            }
        }
    }

    private var glow: Color {
        switch frame {
        case .classic:
            return Color(red: 0.12, green: 0.45, blue: 0.95)
        case .cyan:
            return Color(red: 0.2, green: 0.95, blue: 0.98)
        case .magenta:
            return Color(red: 0.86, green: 0.28, blue: 1)
        case .red, .column:
            return Color(red: 1, green: 0.16, blue: 0.28)
        }
    }

    private func bubble(_ author: String, _ text: String, superChat: Bool) -> some View {
        let onCyan = frame != .classic && superChat
        return VStack(alignment: .leading, spacing: 1) {
            Text(author)
                .font(.system(size: 10, weight: .bold))
            Text(text)
                .font(.system(size: 11))
        }
        .foregroundStyle(onCyan ? Color(red: 0.05, green: 0.1, blue: 0.16) : Color.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bubbleFill(superChat: superChat))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            if frame != .classic && frame != .column && !superChat {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(glow, lineWidth: 1.6)
                    .shadow(color: glow.opacity(0.9), radius: 4)
            }
        }
    }

    private func bubbleFill(superChat: Bool) -> Color {
        if frame != .classic && superChat {
            return Color(red: 0.25, green: 0.86, blue: 0.96)
        }
        if frame == .classic {
            return Color(red: 0.12, green: 0.38, blue: 0.86)
        }
        if frame == .column {
            return Color.white.opacity(0.04)
        }
        return Color.black.opacity(0.55)
    }
}

/// Estado local del chat. La app no usa @State (la macro no está en este toolchain).
private final class ChatPanelState: ObservableObject {
    /// No se publica: solo decide si bajar solo, no se dibuja.
    var atBottom = true
    @Published var unseen = 0
    @Published var showOptions = false
}

/// El chat del directo, como el de Streamlabs pero pensado para el Sendero:
/// un mensaje por línea, baja solo (salvo que estés leyendo más arriba), marca lo que sale en pantalla
/// y deja las opciones en un engranaje para que el chat use todo el alto.
struct ChatDockView: View {
    @ObservedObject var model: StudioModel
    @StateObject private var panel = ChatPanelState()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if !model.ytConnected {
                connectCard
            }
            if model.hasDemoChat {
                demoBar
            }
            if let featured = model.featuredComment {
                featuredBar(featured)
            }
            messages
            footer
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Encabezado: al aire, tiempo y gente viendo

    private var header: some View {
        HStack(spacing: 6) {
            if model.publishing {
                HStack(spacing: 4) {
                    Circle().fill(Color(red: 0.95, green: 0.22, blue: 0.25)).frame(width: 7, height: 7)
                    Text(model.paused ? "EN PAUSA" : "EN VIVO")
                        .font(.system(size: 10, weight: .heavy))
                    Text(OBSDocksView.clock(model.streamingDuration))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(FrescoColor.muted)
                }
            } else {
                HStack(spacing: 4) {
                    Circle().stroke(FrescoColor.muted, lineWidth: 1).frame(width: 7, height: 7)
                    Text(model.ytConnected ? "Fuera del aire" : "Sin canal")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(FrescoColor.muted)
                }
            }
            Spacer(minLength: 4)
            if let viewers = model.ytViewers {
                Label("\(viewers)", systemImage: "eye.fill")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(FrescoColor.text)
                    .help("\(viewers) personas viendo ahora")
            }
            Button(action: { Task { await model.refreshYouTube() } }) {
                if model.ytBusy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(FrescoColor.muted)
            .frame(width: 18, height: 18)
            .disabled(!model.ytConnected || model.ytBusy)
            .help("Actualizar el chat (si se quedó pegado o cambiaste de directo)")
            Button(action: { panel.showOptions.toggle() }) {
                Image(systemName: "gearshape.fill").font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(panel.showOptions ? FrescoColor.accent : FrescoColor.muted)
            .frame(width: 18, height: 18)
            .help("Opciones del chat en pantalla")
            .popover(isPresented: $panel.showOptions, arrowEdge: .bottom) {
                ChatOptionsView(model: model)
            }
        }
        .foregroundStyle(FrescoColor.text)
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Conecta tu canal de YouTube para ver el chat aquí.")
                .font(.system(size: 11))
                .foregroundStyle(FrescoColor.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Conectar canal") { model.openSettings(.youtube) }
                .font(.system(size: 11, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: Chat de ejemplo (sin canal)

    private var demoOffer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Mientras tanto puedes probar cómo se ve: carga unos comentarios de ejemplo y haz clic en uno para ponerlo grande en pantalla.")
                .font(.system(size: 10))
                .foregroundStyle(FrescoColor.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: { model.loadDemoChat() }) {
                Label("Probar con mensajes de ejemplo", systemImage: "text.bubble")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 6)
    }

    private var demoBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "flask.fill")
                .font(.system(size: 10))
                .foregroundStyle(Color.orange)
            Text("Mensajes de ejemplo · se borran al salir al aire")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(FrescoColor.text)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Borrar") { model.clearDemoChat() }
                .font(.system(size: 10))
                .buttonStyle(.link)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: Comentario destacado

    /// Lo que está grande en pantalla ahora, con un botón para sacarlo.
    private func featuredBar(_ line: ChatOverlayLine) -> some View {
        let tint = model.publishing ? Color(red: 0.95, green: 0.22, blue: 0.25) : FrescoColor.accent
        let seconds = model.cameraConfig.chatStyle.featuredSeconds
        return HStack(spacing: 7) {
            Image(systemName: "text.bubble.fill")
                .font(.system(size: 12))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(seconds > 0 ? "EN PANTALLA · se quita en \(seconds) s" : "EN PANTALLA")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(tint)
                Text("\(line.author): \(line.text)")
                    .font(.system(size: 11))
                    .foregroundStyle(FrescoColor.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Button(action: { model.clearFeatured() }) {
                Label("Quitar", systemImage: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Saca el comentario de la pantalla")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(tint.opacity(0.14))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint.opacity(0.55), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: Mensajes

    private var messages: some View {
        let lines = model.panelChat()
        let onAir = model.programChatIDs()
        let featuredID = model.featuredComment?.id
        let style = model.cameraConfig.chatStyle
        return ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        if lines.isEmpty {
                            if model.ytConnected {
                                Text("Todavía no hay comentarios.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(FrescoColor.muted)
                                    .padding(.vertical, 4)
                            } else if !model.running {
                                demoOffer
                            }
                        }
                        ForEach(lines) { line in
                            ChatMessageRow(
                                line: line,
                                showPlatform: !model.youtubeOnly,
                                onAir: onAir.contains(line.id),
                                featured: featuredID == line.id,
                                filtered: !YouTubeChatFilter.accepts(line, style: style),
                                onPick: { model.toggleFeatured(line) }
                            )
                            .id(line.id)
                        }
                        // Si este pie se ve, estás abajo: los nuevos bajan solos.
                        Color.clear
                            .frame(height: 1)
                            .id("chat-bottom")
                            .onAppear {
                                panel.atBottom = true
                                if panel.unseen != 0 { panel.unseen = 0 }
                            }
                            .onDisappear { panel.atBottom = false }
                    }
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear { proxy.scrollTo("chat-bottom", anchor: .bottom) }
                .onChange(of: lines.last?.id) { oldLast, _ in
                    if panel.atBottom {
                        withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("chat-bottom", anchor: .bottom) }
                    } else {
                        // Un mismo pedido a YouTube puede traer varios mensajes.
                        let before = oldLast.flatMap { old in lines.firstIndex { $0.id == old } }
                        panel.unseen += before.map { max(1, lines.count - 1 - $0) } ?? 1
                    }
                }

                if panel.unseen > 0 {
                    Button(action: {
                        panel.unseen = 0
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("chat-bottom", anchor: .bottom) }
                    }) {
                        Label(panel.unseen == 1 ? "1 mensaje nuevo" : "\(panel.unseen) mensajes nuevos", systemImage: "arrow.down")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(FrescoColor.accent)
                            .foregroundStyle(Color.white)
                            .clipShape(Capsule())
                            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 6)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Pie: solo lectura

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "eye")
                .font(.system(size: 9))
            Text("Solo lectura")
                .font(.system(size: 10))
            Spacer(minLength: 4)
            Button(action: { model.openYouTubeChat() }) {
                Label("Escribir en YouTube", systemImage: "arrow.up.right.square")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(FrescoColor.accent)
            .disabled(!model.ytConnected)
            .help("Abre el chat del directo en el navegador para responder")
        }
        .foregroundStyle(FrescoColor.muted)
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

private final class RowHover: ObservableObject {
    @Published var on = false
}

/// Un mensaje en una línea: nombre en color y el texto a continuación, como en Streamlabs.
/// Un clic lo pone grande en pantalla (como en StreamYard); otro clic lo quita.
private struct ChatMessageRow: View {
    let line: ChatOverlayLine
    let showPlatform: Bool
    let onAir: Bool
    let featured: Bool
    let filtered: Bool
    let onPick: () -> Void
    @StateObject private var hover = RowHover()

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let badge {
                Image(systemName: badge.symbol)
                    .font(.system(size: 9))
                    .foregroundStyle(badge.color)
                    .help(badge.help)
            }
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if featured {
                Text("EN PANTALLA")
                    .font(.system(size: 8, weight: .heavy))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(FrescoColor.accent)
                    .foregroundStyle(Color.white)
                    .clipShape(Capsule())
            } else if hover.on {
                Label("Mostrar", systemImage: "tv")
                    .font(.system(size: 9, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.12))
                    .foregroundStyle(FrescoColor.text)
                    .clipShape(Capsule())
            } else if onAir {
                Image(systemName: "tv.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(FrescoColor.accent)
                    .help("Se ve en pantalla")
            }
        }
        .padding(.horizontal, isSuper || featured || hover.on ? 6 : 2)
        .padding(.vertical, isSuper || featured ? 4 : (hover.on ? 2 : 0))
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(rowFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(featured ? FrescoColor.accent : Color.clear, lineWidth: 1)
        )
        .overlay(alignment: .leading) {
            if onAir && !featured {
                RoundedRectangle(cornerRadius: 1).fill(FrescoColor.accent).frame(width: 2).offset(x: -4)
            }
        }
        .opacity(filtered && !featured && !hover.on ? 0.45 : 1)
        .contentShape(Rectangle())
        .onHover { inside in
            if hover.on != inside { hover.on = inside }
        }
        .onTapGesture(perform: onPick)
        .contextMenu {
            Button(featured ? "Quitar de la pantalla" : "Mostrar en pantalla", action: onPick)
            Divider()
            Button("Copiar mensaje") { Self.copy(line.text) }
            Button("Copiar nombre") { Self.copy(line.author) }
        }
        .help(featured ? "En pantalla. Clic para quitarlo" : "Clic para mostrarlo grande en pantalla")
    }

    private var rowFill: Color {
        if featured { return FrescoColor.accent.opacity(0.22) }
        if isSuper { return Color(red: 0.98, green: 0.55, blue: 0.20).opacity(0.18) }
        if hover.on { return Color.white.opacity(0.06) }
        return Color.clear
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private var isSuper: Bool { line.role == .superChat || !line.superAmount.isEmpty }

    private var message: AttributedString {
        var name = AttributedString(line.author)
        name.font = .system(size: 11, weight: .bold)
        name.foregroundColor = Self.nameColor(line)
        var out = name
        if !line.superAmount.isEmpty {
            var amount = AttributedString(" " + line.superAmount)
            amount.font = .system(size: 11, weight: .heavy)
            amount.foregroundColor = Color(red: 0.98, green: 0.70, blue: 0.30)
            out += amount
        }
        var text = AttributedString("  " + line.text)
        text.font = .system(size: 12)
        text.foregroundColor = FrescoColor.text
        out += text
        return out
    }

    private var badge: (symbol: String, color: Color, help: String)? {
        if showPlatform && line.platform == .twitch {
            return ("gamecontroller.fill", Color(red: 0.57, green: 0.40, blue: 0.96), "Twitch")
        }
        switch line.role {
        case .owner: return ("checkmark.seal.fill", Color(red: 0.96, green: 0.78, blue: 0.28), "Dueño del canal")
        case .moderator: return ("wrench.fill", Color(red: 0.35, green: 0.85, blue: 0.95), "Moderador")
        case .member: return ("star.fill", Color(red: 0.45, green: 0.85, blue: 0.50), "Miembro")
        case .superChat: return ("dollarsign.circle.fill", Color(red: 0.98, green: 0.55, blue: 0.20), "Super Chat")
        case .viewer: return nil
        }
    }

    /// Color por rol; los espectadores tienen un color propio que no cambia entre mensajes.
    private static func nameColor(_ line: ChatOverlayLine) -> Color {
        switch line.role {
        case .owner: return Color(red: 0.96, green: 0.78, blue: 0.28)
        case .moderator: return Color(red: 0.35, green: 0.85, blue: 0.95)
        case .member: return Color(red: 0.45, green: 0.85, blue: 0.50)
        case .superChat: return Color(red: 0.98, green: 0.55, blue: 0.20)
        case .viewer:
            let palette: [Color] = [
                Color(red: 0.55, green: 0.72, blue: 1.00),
                Color(red: 0.98, green: 0.55, blue: 0.60),
                Color(red: 0.70, green: 0.60, blue: 1.00),
                Color(red: 0.45, green: 0.85, blue: 0.80),
                Color(red: 1.00, green: 0.70, blue: 0.45),
                Color(red: 0.85, green: 0.65, blue: 0.95),
                Color(red: 0.60, green: 0.88, blue: 0.55),
            ]
            let sum = line.author.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
            return palette[sum % palette.count]
        }
    }
}

/// Opciones del chat en pantalla, en un popover para que el chat use todo el alto.
private struct ChatOptionsView: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chat en pantalla")
                .font(.system(size: 13, weight: .bold))
            Toggle("Mostrar en esta escena", isOn: Binding(
                get: { model.sceneLayer(\.chat) },
                set: { model.setSceneLayer(\.chat, $0) }
            ))
            HStack {
                Text("Líneas en pantalla")
                Spacer()
                Stepper(value: Binding(
                    get: { model.cameraConfig.chatStyle.maxLines },
                    set: { model.cameraConfig.chatStyle.maxLines = min(6, max(1, $0)) }
                ), in: 1...6) {
                    Text("\(model.cameraConfig.chatStyle.maxLines)")
                        .monospacedDigit()
                }
            }
            Picker("Recuadro", selection: Binding(
                get: { model.cameraConfig.chatStyle.frame },
                set: { model.cameraConfig.chatStyle.frame = $0 }
            )) {
                ForEach(ChatFrameStyle.allCases) { frame in
                    Text(frame.rawValue).tag(frame)
                }
            }
            ChatFrameSample(frame: model.cameraConfig.chatStyle.frame)
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Comentario destacado")
                    .font(.system(size: 12, weight: .semibold))
                Text("Haz clic en un mensaje para mostrarlo grande en pantalla. Mientras está, el chat chico se esconde.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Se quita solo", selection: Binding(
                    get: { model.cameraConfig.chatStyle.featuredSeconds },
                    set: { model.cameraConfig.chatStyle.featuredSeconds = $0 }
                )) {
                    ForEach(YouTubeChatFilter.featuredDurations, id: \.self) { seconds in
                        Text(seconds == 0 ? "Nunca" : "A los \(seconds) s").tag(seconds)
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Ritmo en pantalla")
                    .font(.system(size: 12, weight: .semibold))
                Text("Con mucha gente el chat pasa tan rápido que no se alcanza a leer. Así entra de a uno; los Super Chats pasan primero. En este panel igual ves todo.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Entra un mensaje", selection: Binding(
                    get: { model.cameraConfig.chatStyle.paceSeconds },
                    set: { model.cameraConfig.chatStyle.paceSeconds = $0 }
                )) {
                    Text("Todos al tiro").tag(0)
                    Text("Cada 3 s · tranquilo").tag(3)
                    Text("Cada 6 s · muy tranquilo").tag(6)
                }
            }
            Divider()
            Toggle("Ocultar !comandos", isOn: flag(\.hideCommands))
            Toggle("Solo Super Chats", isOn: flag(\.onlySuper))
            VStack(alignment: .leading, spacing: 3) {
                Text("Palabras que no salen en pantalla")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("separadas por coma", text: Binding(
                    get: { model.cameraConfig.chatStyle.blockedWords },
                    set: { model.cameraConfig.chatStyle.blockedWords = $0 }
                ))
                .textFieldStyle(.roundedBorder)
            }
            if !model.youtubeOnly {
                TextField("Canal de Twitch", text: $model.twitchLogin)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.commitTwitchLogin() }
            }
            Divider()
            Button("Canal de YouTube…") { model.openSettings(.youtube) }
        }
        .font(.system(size: 12))
        .toggleStyle(.checkbox)
        .padding(14)
        .frame(width: 270)
    }

    private func flag(_ key: WritableKeyPath<YouTubeChatStyle, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.cameraConfig.chatStyle[keyPath: key] },
            set: { model.cameraConfig.chatStyle[keyPath: key] = $0 }
        )
    }
}

// MARK: - Dock 3: Mezclador de Audio Aislado (Consola estilo OBS)
/// El mezclador ya no observa los niveles: solo cada vúmetro lo hace (`LiveMeter`).
/// Antes los niveles, que cambian 20 veces por segundo, redibujaban todos los sliders y botones.
struct AudioMixerDockView: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                // Audio del Mac (YouTube, Capzule, pistas)
                if model.mixerShows("desktop") {
                    AudioChannelStripView(
                        title: "Audio Mac",
                        icon: "macbook",
                        levels: model.audioLevels,
                        levelKey: \AudioLevels.desktopPeak,
                        gain: $model.audioConfig.desktopGain,
                        range: 0.0...1.5,
                        isMuted: model.audioConfig.desktopMuted,
                        isOff: !model.systemAudio,
                        onToggleMute: { model.audioConfig.desktopMuted.toggle() },
                        onRemove: { model.hideMixerLane("desktop") }
                    )
                }

                if model.mixerShows("voice") {
                    AudioChannelStripView(
                        title: model.audioConfig.um2Mode ? "Voz (Ch 1)" : "Mic cámara",
                        icon: "mic.fill",
                        levels: model.audioLevels,
                        levelKey: \AudioLevels.voicePeak,
                        gain: $model.audioConfig.voiceGain,
                        range: 0.0...4.0,
                        fxLabel: "Reverb",
                        fxValue: $model.audioConfig.voiceReverb,
                        isMuted: model.audioConfig.voiceMuted,
                        isOff: !model.cameraMic,
                        onToggleMute: { model.audioConfig.voiceMuted.toggle() },
                        onRemove: { model.hideMixerLane("voice") }
                    )
                }

                if model.audioConfig.um2Mode && model.mixerShows("guitar") {
                    AudioChannelStripView(
                        title: "Guitarra (Ch 2)",
                        icon: "guitars.fill",
                        levels: model.audioLevels,
                        levelKey: \AudioLevels.guitarPeak,
                        gain: $model.audioConfig.guitarGain,
                        range: 0.0...2.0,
                        fxLabel: "Tono",
                        fxValue: $model.audioConfig.guitarWarmth,
                        isMuted: model.audioConfig.guitarMuted,
                        isOff: !model.cameraMic,
                        onToggleMute: { model.audioConfig.guitarMuted.toggle() },
                        onRemove: { model.hideMixerLane("guitar") }
                    )
                }

                if model.mixerShows("bed") {
                    AudioChannelStripView(
                        title: "Pista",
                        icon: "music.note",
                        levels: model.audioLevels,
                        levelKey: \AudioLevels.bedPeak,
                        gain: $model.audioConfig.bedGain,
                        range: 0.0...1.0,
                        isMuted: model.audioConfig.bedMuted,
                        isOff: model.musicTitle.isEmpty,
                        onToggleMute: { model.audioConfig.bedMuted.toggle() },
                        onRemove: { model.hideMixerLane("bed") }
                    )
                }

                if model.mixerShows("guest") {
                    AudioChannelStripView(
                        title: "Invitados",
                        icon: "person.2.fill",
                        levels: model.audioLevels,
                        levelKey: \AudioLevels.guestPeak,
                        gain: $model.audioConfig.guestGain,
                        range: 0.0...1.5,
                        isMuted: model.audioConfig.guestMuted,
                        isOff: !model.seats.contains(where: \.linked),
                        onToggleMute: { model.audioConfig.guestMuted.toggle() },
                        onRemove: { model.hideMixerLane("guest") }
                    )
                }

                if model.mixerShows("macMic") {
                    AudioChannelStripView(
                        title: "Mic Mac",
                        icon: "mic.circle.fill",
                        levels: model.audioLevels,
                        levelKey: \AudioLevels.macMicPeak,
                        gain: $model.audioConfig.macMicGain,
                        range: 0.0...4.0,
                        isMuted: model.audioConfig.macMicMuted,
                        isOff: !model.macMic,
                        onToggleMute: { model.audioConfig.macMicMuted.toggle() },
                        onRemove: { model.hideMixerLane("macMic") }
                    )
                }

                // Master Out (-14 LUFS)
                AudioChannelStripView(
                    title: "Master",
                    icon: "slider.vertical.3",
                    levels: model.audioLevels,
                        levelKey: \AudioLevels.masterPeak,
                    gain: .constant(1.0),
                    range: 0.0...1.0,
                    isMaster: true,
                    autoMaster: $model.audioConfig.autoMaster
                )
            }
        }
    }
}
