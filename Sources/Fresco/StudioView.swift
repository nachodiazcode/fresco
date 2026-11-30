import FrescoCore
import SwiftUI

struct StudioView: View {
    @StateObject private var model = StudioModel()

    var body: some View {
        Group {
            if model.layoutMode == .obs {
                obsLayout
            } else {
                classicLayout
            }
        }
        .background(FrescoColor.background)
        .sheet(isPresented: $model.showSettingsSheet) {
            SettingsSheetView(model: model)
        }
        .alert(muteAlertTitle, isPresented: Binding(
            get: { model.muteAlert },
            // Solo cierra el aviso: los botones deciden. Así no se pierde "Transmitir" si SwiftUI cierra antes de la acción.
            set: { if !$0 { model.muteAlert = false } }
        )) {
            Button("Activar y transmitir") { model.confirmGoLive(unmute: true) }
            Button("Transmitir así") { model.confirmGoLive(unmute: false) }
            Button("Cancelar", role: .cancel) { model.cancelGoLive() }
        } message: {
            Text(muteAlertMessage)
        }
        .onChange(of: model.presetID) { _, _ in model.savePreferences() }
        .onChange(of: model.systemAudio) { _, _ in model.savePreferences() }
        .onChange(of: model.cameraMic) { _, _ in model.savePreferences() }
        .onChange(of: model.macMic) { _, _ in model.savePreferences() }
        .onChange(of: model.showsCursor) { _, _ in model.savePreferences() }
        .onChange(of: model.record) { _, _ in model.savePreferences() }
        // audioConfig y cameraConfig ya se aplican en su didSet. Repetirlo aquí los aplicaba dos veces por cambio.
        .onChange(of: model.destinations) { _, _ in model.savePreferences() }
    }

    private var obsLayout: some View {
        VStack(spacing: 0) {
            // Header OBS moderno
            HStack(spacing: 12) {
                Circle()
                    .fill(model.paused ? Color.orange : (model.running ? FrescoColor.live : FrescoColor.accent))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Conex Studio")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FrescoColor.text)
                    Text(studioCrumb)
                        .font(.system(size: 10))
                        .foregroundStyle(FrescoColor.muted)
                        .lineLimit(1)
                }
                if model.paused, let since = model.pausedSince {
                    HStack(spacing: 5) {
                        Image(systemName: "pause.fill")
                        Text("EN PAUSA")
                        Text(since, style: .timer)
                            .monospacedDigit()
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange)
                    .clipShape(Capsule())
                }
                Spacer(minLength: 8)
                if !model.errorText.isEmpty {
                    Text(model.errorText)
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.live)
                        .lineLimit(1)
                }
                LivePlannerButton(model: model)
                LiveShareMenu(model: model)
                Button(action: { model.openSettings(.destinations) }) {
                    Label("Ajustes", systemImage: "gearshape.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.06))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(FrescoColor.text)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(FrescoColor.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(FrescoColor.line).frame(height: 1) }

            // Escenas/Fuentes y el panel derecho van de arriba a abajo; el mezclador queda solo bajo el monitor.
            // Así Fuentes y el chat ganan el alto del mezclador, y el mezclador no deja media fila vacía.
            HStack(spacing: 0) {
                ProjectSidebar(model: model)
                VStack(spacing: 0) {
                    ZStack {
                        OBSStudioCanvasView(model: model)
                        WindowAnchor { id in
                            if model.excludeWindowID != id {
                                model.excludeWindowID = id
                            }
                        }
                        .frame(width: 1, height: 1)
                        .opacity(0.001)
                        .allowsHitTesting(false)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    OBSDocksView(model: model)
                }
                TickerRailView(model: model)
            }

            // Barra de estado OBS
            OBSStatusBarView(model: model)
        }
        .sheet(isPresented: $model.showLivePlanner) {
            LivePlannerSheet(model: model)
        }
    }

    private var muteAlertTitle: String {
        model.mutedMics.count > 1 ? "Tus micrófonos están silenciados" : "Tu micrófono está silenciado"
    }

    private var muteAlertMessage: String {
        let muted = model.mutedMics
        let verb = muted.count > 1 ? "están" : "está"
        return "En el mezclador, \(MicMuteCheck.phrase(muted)) \(verb) en silencio. Si sales así, no te van a escuchar."
    }

    private var studioCrumb: String {
        let folder = model.activeFolder?.name ?? SceneLibrary.senderoName
        let scene = model.activeScene == nil ? "Sin escena" : model.activeSceneName
        return "\(folder)  ·  \(scene)"
    }

    private var classicLayout: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                PreviewView(sink: model.preview)
                LogoDragOverlay(model: model)
                MutedMicBanner(model: model)
                VStack {
                    HStack {
                        Spacer()
                        EditGraphicsButton(model: model)
                    }
                    Spacer()
                }
                .padding(12)
                if model.selectedSource == nil {
                    Text("Conecta el iPhone con un cable directo al Mac.")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(FrescoColor.muted)
                        .padding(16)
                }
                WindowAnchor { id in
                    if model.excludeWindowID != id {
                        model.excludeWindowID = id
                    }
                }
                .frame(width: 1, height: 1)
                .opacity(0.001)
                .allowsHitTesting(false)
            }
            // El programa es 16:9: el monitor guarda esa forma y deja bordes, en vez de apretar la imagen
            // cuando la ventana queda angosta. Así el logo que arrastras también calza con lo que sale.
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FrescoColor.background)

            rail
                .frame(width: 320)
                .background(FrescoColor.panel)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    private var rail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                profilePicker
                Text("Conex Studio")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(FrescoColor.text)
                Text("Estudio 4K/120 FPS nativo con Mini Capzule para U-Phoria UM2.")
                    .font(.system(size: 12))
                    .foregroundStyle(FrescoColor.muted)
                    .fixedSize(horizontal: false, vertical: true)

                sourceBlock
                presetBlock
                audioBlock
                conexAudioBlock
                destinationBlock
                actionBlock

                if !model.errorText.isEmpty {
                    Text(model.errorText)
                        .font(.system(size: 12))
                        .foregroundStyle(FrescoColor.live)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !model.logLines.isEmpty {
                    Text(model.logLines.joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(FrescoColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !model.encoderReport.isEmpty {
                    Text(model.encoderReport)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(FrescoColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
        }
    }

    private var profilePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            section("Estudio")
            Picker("Estudio", selection: Binding(
                get: { model.activeProfileID },
                set: { model.switchProfile(to: $0) }
            )) {
                ForEach(model.profiles) { profile in
                    Text(profile.name).tag(profile.id)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(model.running)
            Text(profileDestinationNote)
                .font(.system(size: 11))
                .foregroundStyle(FrescoColor.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var profileDestinationNote: String {
        if model.activeProfileID == "musica" {
            let ready = model.destinations.contains {
                $0.enabled && model.destinationAllowed($0) && !$0.streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if ready { return "Estudio Música. Transmitir sale por las claves de este estudio." }
            return "Estudio Música. Pega aquí las claves de Multicanales antes de transmitir."
        }
        return "Estudio Sendero. La gráfica, el audio y estas claves quedan guardados al cambiar."
    }

    private var sourceBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            section("Fuente")
            Picker("Fuente", selection: Binding(
                get: { model.sourceID },
                set: { model.userChoseSource($0) }
            )) {
                if model.sources.isEmpty {
                    Text("Sin fuentes").tag("")
                }
                ForEach(model.sources) { source in
                    Text("\(source.title) · \(source.detail)").tag(source.id)
                }
            }
            .labelsHidden()
            .disabled(model.running)
            if model.selectedSource?.continuity == true {
                Text("Cable directo al Mac. Un hub se calienta y se queda con parte de la señal.")
                    .font(.system(size: 11))
                    .foregroundStyle(FrescoColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Refrescar") { Task { await model.reloadSources() } }
                    .disabled(model.running)
                Button("Cámara") { model.askCamera() }
                    .disabled(model.running)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .foregroundStyle(FrescoColor.accent)
        }
    }

    private var presetBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            section("Tamaño")
            Picker("Tamaño", selection: $model.presetID) {
                ForEach(StreamPreset.all) { preset in
                    Text(preset.name).tag(preset.id)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.running)
            Text(model.preset.detail)
                .font(.system(size: 11))
                .foregroundStyle(FrescoColor.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var audioBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            section("Audio")
            Toggle("Audio del Mac", isOn: $model.systemAudio).disabled(model.running)
            Toggle("Micrófono de la cámara", isOn: $model.cameraMic).disabled(model.running)
            Toggle("Micrófono del Mac", isOn: $model.macMic).disabled(model.running)
            Toggle("Cursor, si la fuente es la pantalla", isOn: $model.showsCursor).disabled(model.running)
            Toggle("Grabar copia en MP4 (en Películas)", isOn: $model.record).disabled(model.running)
            Text("El audio del Mac pide permiso de Grabación de pantalla aunque la imagen sea el iPhone.")
                .font(.system(size: 11))
                .foregroundStyle(FrescoColor.muted)
                .fixedSize(horizontal: false, vertical: true)
            if !model.screenGranted {
                VStack(alignment: .leading, spacing: 6) {
                    Button("Permitir captura de pantalla") { model.askScreen() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12))
                        .foregroundStyle(FrescoColor.accent)

                    if model.askedScreenOnce {
                        Text("⚠️ Tras activarlo en Ajustes, reinicia la app para que macOS aplique el permiso:")
                            .font(.system(size: 11))
                            .foregroundStyle(FrescoColor.muted)
                            .fixedSize(horizontal: false, vertical: true)

                        Button("Reiniciar Conex Studio") { model.relaunch() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
            }
        }
        .toggleStyle(.checkbox)
        .font(.system(size: 12))
        .foregroundStyle(FrescoColor.text)
    }

    private var conexAudioBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            section("Conex Studio Audio (UM2 & Covers)")

            Toggle("Modo U-Phoria UM2 (Ch 1: Voz L · Ch 2: Guitarra R)", isOn: $model.audioConfig.um2Mode)
                .disabled(model.running)

            Toggle("✨ Auto-Master YouTube (-14 LUFS + Limitador)", isOn: $model.audioConfig.autoMaster)
                .disabled(model.running)

            if model.audioConfig.um2Mode {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("🎤 Voz (Canal 1):")
                        Spacer()
                        Text("\(Int(model.audioConfig.voiceGain * 100))%")
                    }
                    .font(.system(size: 11))
                    Slider(value: $model.audioConfig.voiceGain, in: 0.0...2.0)
                        .disabled(model.running)

                    HStack {
                        Text("✨ Reverb de Voz:")
                        Spacer()
                        Text("\(Int(model.audioConfig.voiceReverb * 100))%")
                    }
                    .font(.system(size: 11))
                    Slider(value: $model.audioConfig.voiceReverb, in: 0.0...1.0)
                        .disabled(model.running)

                    HStack {
                        Text("🎸 Guitarra (Canal 2):")
                        Spacer()
                        Text("\(Int(model.audioConfig.guitarGain * 100))%")
                    }
                    .font(.system(size: 11))
                    Slider(value: $model.audioConfig.guitarGain, in: 0.0...2.0)
                        .disabled(model.running)

                    HStack {
                        Text("🎸 Tono / Calidez:")
                        Spacer()
                        Text("\(Int(model.audioConfig.guitarWarmth * 100))%")
                    }
                    .font(.system(size: 11))
                    Slider(value: $model.audioConfig.guitarWarmth, in: 0.0...1.0)
                        .disabled(model.running)
                }
                .padding(8)
                .background(FrescoColor.background)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(FrescoColor.line, lineWidth: 1))
            }

            HStack {
                Text("🎵 Pista del Mac (Fondo):")
                Spacer()
                Text("\(Int(model.audioConfig.desktopGain * 100))%")
            }
            .font(.system(size: 11))
            Slider(value: $model.audioConfig.desktopGain, in: 0.0...1.5)
                .disabled(model.running)
        }
        .toggleStyle(.checkbox)
        .font(.system(size: 12))
        .foregroundStyle(FrescoColor.text)
    }

    private var destinationBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            section("Destinos")
            ForEach($model.destinations) { $destination in
                if model.destinationAllowed(destination) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle(destination.name, isOn: $destination.enabled)
                            .toggleStyle(.checkbox)
                            .disabled(model.running)
                        Spacer()
                        if destination.name == "RTMP" {
                            Button("Quitar") { model.removeDestination(destination.id) }
                                .buttonStyle(.borderless)
                                .font(.system(size: 11))
                                .disabled(model.running)
                        }
                    }
                    TextField(serverPlaceholder(destination.name), text: $destination.server)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.running)
                    SecureField("Clave de transmisión", text: $destination.streamKey)
                        .textFieldStyle(.roundedBorder)
                        .disabled(model.running)
                    Text(destinationNote(destination.name))
                        .font(.system(size: 11))
                        .foregroundStyle(FrescoColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .background(FrescoColor.background)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(FrescoColor.line, lineWidth: 1))
                }
            }
            Button("Agregar destino RTMP") { model.addDestination() }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .foregroundStyle(FrescoColor.accent)
                .disabled(model.running)
            Text(uploadLine)
                .font(.system(size: 12))
                .foregroundStyle(FrescoColor.accent)
                .fixedSize(horizontal: false, vertical: true)
            Text("La clave queda en este Mac, igual que en OBS.")
                .font(.system(size: 11))
                .foregroundStyle(FrescoColor.muted)
        }
        .font(.system(size: 12))
        .foregroundStyle(FrescoColor.text)
    }

    private var actionBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(model.running ? "Detener" : (model.starting ? "Conectando… · Cancelar" : "Transmitir")) {
                if model.running {
                    model.stop()
                } else if model.starting {
                    model.cancelStart()
                } else {
                    model.goLive { [weak model] in model?.transmit(publish: true) }
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.borderedProminent)
            .tint(model.running ? FrescoColor.live : FrescoColor.accent)
            .disabled(model.busy && !model.running && !model.starting)

            if model.running {
                Button(model.paused ? "Volver al aire" : "Pausar") { model.togglePause() }
                    .buttonStyle(.bordered)
            }
            if !model.running {
                Button("Grabar en MP4 (sin transmitir)") { model.recordOnly() }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
            }

            Button("Medir sin publicar") { model.transmit(publish: false) }
                .disabled(model.running || model.busy)
            Button("Probar encoder") { model.probeEncoder() }
                .disabled(model.running || model.busy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(footerText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(FrescoColor.muted)
                .lineLimit(1)
            Spacer(minLength: 8)
            // La vista clásica no tiene la barra de abajo de Paneles: sin esto no había cómo volver.
            Button(action: { model.layoutMode = .obs }) {
                Label("Volver a la vista de paneles  ⌘0", systemImage: "rectangle.3.group.fill")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Escenas, fuentes, mezclador y chat, como OBS (⌘0)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(FrescoColor.panel)
        .overlay(alignment: .top) { Rectangle().fill(FrescoColor.line).frame(height: 1) }
    }

    private var footerText: String {
        guard model.stats.running else {
            return "en espera · previa 30"
        }
        let path = model.stats.capturePath.contains("conversión") ? "NV12 con conversión" : "NV12 directo"
        let hardware = model.stats.hardwareEncoder ? "hardware" : "sin hardware"
        return String(
            format: "%@ · %@ · captura %.0f · encode %.0f · previa 30 · CPU %.0f%% · RAM %.0f MB · %@ · caídas %d · %.0f kb/s",
            hardware,
            path,
            model.stats.captureFPS,
            model.stats.encodeFPS,
            model.stats.cpuPercent,
            model.stats.memoryMB,
            model.stats.thermal,
            model.stats.dropped,
            model.stats.bitrateKbps
        )
    }

    private var uploadLine: String {
        let count = model.enabledCount
        guard count > 0 else {
            return "Puedes prender YouTube, Twitch, Kick y otro RTMP al mismo tiempo."
        }
        let mbps = estimatedUploadMbps(preset: model.preset, destinations: count)
        return String(format: "%.1f Mb/s de subida para %d %@ · el encode es uno solo.", mbps, count, count == 1 ? "destino" : "destinos")
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(FrescoColor.muted)
            .textCase(.uppercase)
    }

    private func serverPlaceholder(_ name: String) -> String {
        if name == "Kick" { return "rtmps://….global-contribute.live-video.net:443/app" }
        return "Servidor"
    }

    private func destinationNote(_ name: String) -> String {
        switch name {
        case "YouTube":
            return "Servidor de YouTube Live. La clave sale del estudio en vivo."
        case "Twitch":
            return "Si el panel te da otro servidor, pégalo. El clásico sigue siendo rtmp://live.twitch.tv/app."
        case "Kick":
            return "Kick no tiene un servidor único. En el panel: Canal → URL y clave. Es RTMPS."
        default:
            return "Servidor y clave por separado, o una URL completa."
        }
    }
}

private struct WindowAnchor: NSViewRepresentable {
    var onWindow: (UInt32) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onWindow: onWindow)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.isHidden = true
        DispatchQueue.main.async { context.coordinator.report(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if context.coordinator.lastWindowID == 0 {
            context.coordinator.report(nsView)
        }
    }

    final class Coordinator {
        var onWindow: (UInt32) -> Void
        var lastWindowID: UInt32 = 0

        init(onWindow: @escaping (UInt32) -> Void) {
            self.onWindow = onWindow
        }

        func report(_ view: NSView) {
            guard let window = view.window, window.windowNumber > 0 else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = NSColor(srgbRed: 16.0 / 255, green: 40.0 / 255, blue: 72.0 / 255, alpha: 1)
            let id = UInt32(window.windowNumber)
            if id != lastWindowID {
                lastWindowID = id
                onWindow(id)
            }
        }
    }
}

enum FrescoColor {
    // Azul de estudio, del mismo lado que Restream. El programa (logo, cintillo) no usa esto.
    static let background = Color(red: 16.0 / 255, green: 40.0 / 255, blue: 72.0 / 255)
    static let panel = Color(red: 23.0 / 255, green: 52.0 / 255, blue: 95.0 / 255)
    static let line = Color(red: 58.0 / 255, green: 90.0 / 255, blue: 144.0 / 255)
    static let text = Color(red: 232.0 / 255, green: 238.0 / 255, blue: 248.0 / 255)
    static let muted = Color(red: 154.0 / 255, green: 176.0 / 255, blue: 210.0 / 255)
    static let accent = Color(red: 61.0 / 255, green: 126.0 / 255, blue: 255.0 / 255)
    static let live = Color(red: 209.0 / 255, green: 107.0 / 255, blue: 85.0 / 255)
}
