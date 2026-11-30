import AppKit
import FrescoCore
import SwiftUI

// MARK: - Preparar y compartir el directo

extension StudioModel {
    /// El directo que se puede editar o compartir: el que YouTube tiene programado o al aire.
    var plannedBroadcast: YTBroadcast? {
        guard let planned = ytPlanned, !planned.finished else { return nil }
        return planned
    }

    /// Sin canal conectado igual sirve: el enlace del canal siempre lleva al directo en curso.
    var liveShareURL: URL {
        if let planned = plannedBroadcast { return planned.url }
        if !ytBroadcastID.isEmpty, let url = URL(string: "https://youtu.be/\(ytBroadcastID)") { return url }
        return YouTubeChannelTarget.liveURL
    }

    var livePrivateWarning: String? {
        plannedBroadcast?.plan.privacy == .privado ? "El directo es privado: el enlace solo te sirve a ti." : nil
    }

    func liveShareText() -> String {
        let planned = plannedBroadcast
        let raw = planned?.plan.title ?? (ytTitle.isEmpty ? ytPlan.title : ytTitle)
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? YouTubeChannelTarget.title : title
        let link = liveShareURL.absoluteString
        if let planned, !running, !planned.onAir, planned.plan.start > Date().addingTimeInterval(120) {
            return "📅 \(name)\n\(Self.longDate(planned.plan.start)) en YouTube\n\(link)"
        }
        return "🔴 En vivo: \(name)\n\(link)"
    }

    func copyLiveLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(liveShareURL.absoluteString, forType: .string)
        flashShare("Enlace copiado")
    }

    func copyLiveMessage() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(liveShareText(), forType: .string)
        flashShare("Mensaje copiado")
    }

    func shareLiveWhatsApp() {
        let text = liveShareText()
        var app = URLComponents(string: "whatsapp://send")
        app?.queryItems = [URLQueryItem(name: "text", value: text)]
        if let url = app?.url, NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
            return
        }
        var web = URLComponents(string: "https://wa.me/")
        web?.queryItems = [URLQueryItem(name: "text", value: text)]
        if let url = web?.url { NSWorkspace.shared.open(url) }
    }

    func flashShare(_ text: String) {
        shareNote = text
        shareNoteReset?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.shareNote = "" }
        }
        shareNoteReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    // MARK: Panel

    func openLivePlanner() {
        plannerKeyMissing = false
        if ytPlan.start < Date().addingTimeInterval(60) { ytPlan.start = YTPlan.nextHalfHour() }
        if ytPlan.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !ytTitle.isEmpty {
            ytPlan.title = ytTitle
        }
        plannerStatus = ytConnected ? "Buscando tu próximo directo…" : ""
        showLivePlanner = true
        if ytConnected { Task { await loadPlannedBroadcast() } }
    }

    func connectFromPlanner() {
        showLivePlanner = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            MainActor.assumeIsolated { self?.openSettings(.youtube) }
        }
    }

    func loadPlannedBroadcast() async {
        guard ytConnected else { return }
        ytBusy = true
        defer { ytBusy = false }
        do {
            if let found = try await youtube.nextBroadcast() {
                ytPlanned = found
                ytBroadcastID = found.id
                var plan = found.plan
                if !plan.scheduled { plan.start = ytPlan.start }
                ytPlan = plan
                plannerStatus = Self.describe(found)
            } else {
                ytPlanned = nil
                plannerStatus = "No tienes directos programados. Completa los datos y créalo."
            }
        } catch {
            plannerStatus = error.localizedDescription
        }
    }

    /// Elige una imagen, la ajusta a 1280×720 y la sube como miniatura del directo cargado.
    func uploadThumbnail() {
        guard let target = plannedBroadcast else {
            plannerStatus = "Primero carga o crea el directo."
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .heic]
        panel.allowsMultipleSelection = false
        panel.message = "Miniatura del directo. Se ajusta sola a 1280×720."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let jpeg = YouTubeLive.thumbnailJPEG(from: url) else {
            plannerStatus = "No pude leer esa imagen."
            return
        }
        ytBusy = true
        plannerStatus = "Subiendo miniatura…"
        Task {
            defer { ytBusy = false }
            do {
                try await youtube.setThumbnail(videoID: target.id, jpeg: jpeg)
                ytThumbPreview = NSImage(data: jpeg)
                plannerStatus = "Miniatura subida. YouTube puede tardar unos minutos en mostrarla."
            } catch {
                plannerStatus = error.localizedDescription
            }
        }
    }

    func startNewPlannedBroadcast() {
        ytPlanned = nil
        plannerKeyMissing = false
        plannerStatus = "Directo nuevo: se crea aparte del que ya tenías."
    }

    func savePlannedBroadcast(newKey: Bool = false) async {
        guard ytConnected else {
            plannerStatus = "Conecta el canal primero."
            return
        }
        let editing = plannedBroadcast
        if YouTubeLive.cleanTitle(ytPlan.title).isEmpty {
            plannerStatus = "Ponle un título."
            return
        }
        if ytPlan.scheduled, !(editing?.onAir ?? false), ytPlan.start < Date().addingTimeInterval(60) {
            plannerStatus = "Esa hora ya pasó. Elige una más adelante o marca Ahora."
            return
        }
        if editing == nil, running {
            plannerStatus = "Estás al aire. Crea el próximo directo cuando detengas este."
            return
        }
        ytBusy = true
        defer { ytBusy = false }
        do {
            let made: YTBroadcast
            var note: String?
            if let editing, editing.isDefault {
                let result = try await youtube.updateDefaultBroadcast(editing, plan: ytPlan)
                made = result.0
                note = result.latencyNote
            } else if let editing {
                made = try await youtube.updateBroadcast(id: editing.id, plan: ytPlan)
            } else {
                made = try await youtube.createBroadcast(ytPlan)
            }
            ytPlanned = made
            ytBroadcastID = made.id
            ytTitle = made.plan.title
            ytDescription = made.plan.description
            savePreferences()
            // El de «Transmitir ahora» ya está unido a la clave predeterminada.
            if !made.onAir, !made.isDefault {
                let streamID = try await linkStream(to: made, newKey: newKey)
                ytPlanned?.boundStreamID = streamID
            }
            plannerKeyMissing = false
            plannerStatus = (editing == nil ? "Listo en YouTube. " : "Cambios guardados. ") + Self.describe(made)
            if let note { plannerStatus += " " + note }
        } catch {
            plannerStatus = error.localizedDescription
        }
    }

    /// Une el directo a la clave de Destinos, para que Transmitir salga justo en este directo.
    private func linkStream(to broadcast: YTBroadcast, newKey: Bool) async throws -> String {
        let youtubeRows = destinations.indices.filter { destinations[$0].server.lowercased().contains("youtube.com") }
        let key = youtubeRows
            .map { destinations[$0].streamKey.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        var streamID: String?
        if !key.isEmpty, !newKey {
            streamID = try await youtube.streamID(forKey: key)
        }
        if streamID == nil {
            guard key.isEmpty || newKey else {
                plannerKeyMissing = true
                throw YTError(message: "El directo quedó creado, pero tu clave de YouTube de Destinos no aparece en @\(YouTubeChannelTarget.handle). Si es de otro canal, cambia de estudio; si no, crea una clave nueva aquí abajo.")
            }
            let made = try await youtube.makeStream()
            streamID = made.id
            if youtubeRows.isEmpty {
                destinations.insert(
                    StreamDestination(name: "YouTube", server: "rtmp://a.rtmp.youtube.com/live2", streamKey: made.key, enabled: true),
                    at: 0
                )
            } else {
                for row in youtubeRows { destinations[row].streamKey = made.key }
            }
            savePreferences()
        }
        guard let streamID else { throw YTError(message: "No encontré la clave para unir el directo.") }
        if streamID != broadcast.boundStreamID {
            try await youtube.bind(broadcastID: broadcast.id, streamID: streamID)
        }
        return streamID
    }

    static func describe(_ broadcast: YTBroadcast) -> String {
        if broadcast.onAir { return "Al aire ahora. Puedes cambiar título, descripción, privacidad y miniatura." }
        if broadcast.isDefault {
            return "Directo de «Transmitir ahora» · \(broadcast.plan.privacy.label). YouTube le copió los datos del anterior: cámbialos aquí."
        }
        if broadcast.plan.scheduled {
            return "Programado para \(longDate(broadcast.plan.start).lowercased()) · \(broadcast.plan.privacy.label)"
        }
        return "Listo: sale al aire apenas aprietes Transmitir · \(broadcast.plan.privacy.label)"
    }

    static func longDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_CL")
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            formatter.dateFormat = "'Hoy a las' HH:mm"
        } else if calendar.isDateInTomorrow(date) {
            formatter.dateFormat = "'Mañana a las' HH:mm"
        } else {
            formatter.dateFormat = "EEEE d 'de' MMMM 'a las' HH:mm"
        }
        let text = formatter.string(from: date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_CL")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "EEE d · HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - Botones de la barra superior

struct LivePlannerButton: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        Button(action: { model.openLivePlanner() }) {
            Label(label, systemImage: icon)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(FrescoColor.accent.opacity(0.28))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(FrescoColor.text)
        .help("Título, descripción, privacidad, latencia y hora del directo en YouTube")
    }

    private var label: String {
        guard let planned = model.plannedBroadcast else { return "Preparar directo" }
        if planned.onAir { return "Directo en YouTube" }
        if planned.plan.scheduled { return "Directo \(StudioModel.shortDate(planned.plan.start))" }
        return "Directo listo"
    }

    private var icon: String {
        model.plannedBroadcast == nil ? "calendar.badge.plus" : "calendar.badge.clock"
    }
}

struct LiveShareMenu: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        Menu {
            Button("Copiar enlace") { model.copyLiveLink() }
            Button("Copiar mensaje con enlace") { model.copyLiveMessage() }
            Button("Enviar por WhatsApp") { model.shareLiveWhatsApp() }
            ShareLink(
                item: model.liveShareURL,
                subject: Text(YouTubeChannelTarget.title),
                message: Text(model.liveShareText())
            ) {
                Label("Más opciones…", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button("Abrir en YouTube") { NSWorkspace.shared.open(model.liveShareURL) }
            if let warning = model.livePrivateWarning {
                Divider()
                Text(warning)
            }
        } label: {
            Label(model.shareNote.isEmpty ? "Compartir" : model.shareNote, systemImage: model.shareNote.isEmpty ? "square.and.arrow.up" : "checkmark")
                .font(.system(size: 11, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule())
        .help("Comparte el enlace del directo: \(model.liveShareURL.absoluteString)")
    }
}

// MARK: - Panel Preparar directo

struct LivePlannerSheet: View {
    @ObservedObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss

    private var editing: YTBroadcast? { model.plannedBroadcast }
    private var onAir: Bool { editing?.onAir ?? false }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    connectionBanner
                    textFields
                    privacyRow
                    whenRow
                    latencyRow
                    kidsRow
                    thumbnailRow
                    actions
                    if model.plannerKeyMissing { keyMissingCard }
                    shareCard
                }
                .padding(20)
            }
        }
        .frame(width: 560, height: 700)
        .background(FrescoColor.background)
        .onChange(of: model.ytPlan) { _, _ in model.savePreferences() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color(red: 1, green: 0.2, blue: 0.2))
            VStack(alignment: .leading, spacing: 2) {
                Text("Preparar directo")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(FrescoColor.text)
                Text("YouTube · @\(YouTubeChannelTarget.handle)")
                    .font(.system(size: 11))
                    .foregroundStyle(FrescoColor.muted)
            }
            Spacer()
            if model.ytBusy { ProgressView().controlSize(.small) }
            Button("Listo") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(FrescoColor.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(FrescoColor.line).frame(height: 1) }
    }

    @ViewBuilder
    private var connectionBanner: some View {
        if model.ytConnected {
            if !model.plannerStatus.isEmpty {
                banner(icon: editing == nil ? "info.circle" : (onAir ? "dot.radiowaves.left.and.right" : "calendar"), text: model.plannerStatus, tint: onAir ? FrescoColor.live : FrescoColor.accent)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                banner(
                    icon: "doc.on.clipboard",
                    text: "Escribe aquí con calma y pásalo a YouTube Studio con los botones de abajo. Si algún día conectas el canal (opcional), este panel crea y programa el directo solo.",
                    tint: FrescoColor.accent
                )
            }
        }
    }

    private var textFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel("Título", counter: "\(model.ytPlan.title.count)/100", over: model.ytPlan.title.count > 100)
                TextField("Ej: Sendero del Chuncho · La U vs Colo-Colo", text: $model.ytPlan.title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(8)
                    .background(Color.black.opacity(0.22))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                HStack(spacing: 6) {
                    if !model.cameraConfig.turnoHeadline.isEmpty, model.cameraConfig.turnoHeadline != model.ytPlan.title {
                        chip("Usar «\(String(model.cameraConfig.turnoHeadline.prefix(28)))»") {
                            model.ytPlan.title = model.cameraConfig.turnoHeadline
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel("Descripción", counter: "\(model.ytPlan.description.count)/5000", over: model.ytPlan.description.count > 5000)
                TextEditor(text: $model.ytPlan.description)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 96)
                    .background(Color.black.opacity(0.22))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private var privacyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("Privacidad")
            Picker("Privacidad", selection: $model.ytPlan.privacy) {
                ForEach(YTPrivacy.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            hint(model.ytPlan.privacy.hint)
        }
    }

    private var whenRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("Cuándo")
            Picker("Cuándo", selection: $model.ytPlan.scheduled) {
                Text("Ahora").tag(false)
                Text("Programar").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(onAir || (editing?.isDefault ?? false))
            if editing?.isDefault ?? false {
                hint("Es el directo de «Transmitir ahora»: sale al aire apenas aprietes Transmitir. Para programar uno con fecha, usa «Crear otro directo».")
            } else if model.ytPlan.scheduled && !onAir {
                HStack(spacing: 10) {
                    DatePicker("", selection: $model.ytPlan.start, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                    chip("En 15 min") { model.ytPlan.start = Date().addingTimeInterval(15 * 60) }
                    chip("En 1 hora") { model.ytPlan.start = Date().addingTimeInterval(3600) }
                    chip("Mañana a esta hora") { model.ytPlan.start = Date().addingTimeInterval(86_400) }
                }
                hint("YouTube publica la página del directo con cuenta regresiva. Comparte el enlace desde ya.")
            } else {
                hint(onAir ? "Ya estás al aire." : "El directo queda listo y sale al aire apenas aprietes Transmitir.")
            }
        }
    }

    private var latencyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("Latencia")
            Picker("Latencia", selection: $model.ytPlan.latency) {
                ForEach(YTLatency.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .frame(width: 220)
            .disabled(onAir)
            hint(model.ytPlan.latency == .ultraLow
                 ? "Recomendada: el chat te responde casi al tiro. No admite subtítulos ni más de 1080p."
                 : "Más retraso, pero YouTube guarda más búfer si la conexión tiembla.")
        }
    }

    private var kidsRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Contenido creado para niños", isOn: $model.ytPlan.madeForKids)
                .font(.system(size: 12))
                .foregroundStyle(FrescoColor.text)
            hint("YouTube pide declararlo. Si lo activas, el chat y los comentarios se apagan.")
        }
    }

    @ViewBuilder
    private var thumbnailRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("Miniatura")
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.25))
                    if let preview = model.ytThumbPreview {
                        Image(nsImage: preview)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(FrescoColor.muted)
                    }
                }
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 6) {
                    Button("Elegir imagen y subir…") { model.uploadThumbnail() }
                        .disabled(!model.ytConnected || model.ytBusy || editing == nil)
                    hint(editing == nil
                         ? (model.ytConnected ? "Primero crea o carga el directo." : "Conecta el canal para subir la miniatura desde aquí.")
                         : "JPG, PNG o HEIC. Se ajusta sola a 1280×720.")
                }
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if model.ytConnected {
            connectedActions
        } else {
            studioActions
        }
    }

    /// Sin canal conectado: copiar y pegar en YouTube Studio, con lo que hay que elegir allá.
    private var studioActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("Copiar título") { copy(YouTubeLive.cleanTitle(model.ytPlan.title), note: "Título copiado") }
                    .disabled(model.ytPlan.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Copiar descripción") { copy(YouTubeLive.cleanDescription(model.ytPlan.description), note: "Descripción copiada") }
                    .disabled(model.ytPlan.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
                Button(action: { NSWorkspace.shared.open(URL(string: "https://www.youtube.com/livestreaming")!) }) {
                    Label("Abrir YouTube Studio", systemImage: "arrow.up.right.square")
                        .font(.system(size: 12, weight: .bold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.85, green: 0.2, blue: 0.2))
            }
            hint("En Studio: Editar → pega título y descripción, elige \(model.ytPlan.privacy.label)\(model.ytPlan.scheduled ? " y programa para \(StudioModel.longDate(model.ytPlan.start).lowercased())" : ""). En Configuración de la emisión → Latencia, marca \(model.ytPlan.latency == .ultraLow ? "Ultrabaja" : model.ytPlan.latency == .low ? "Baja" : "Normal").")
            Button("Conectar el canal para hacerlo automático…") { model.connectFromPlanner() }
                .buttonStyle(.link)
                .font(.system(size: 11))
        }
    }

    private func copy(_ text: String, note: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.flashShare(note)
    }

    private var connectedActions: some View {
        HStack(spacing: 10) {
            if editing != nil {
                Button("Crear otro directo") { model.startNewPlannedBroadcast() }
                    .disabled(model.ytBusy || model.running)
            }
            Spacer()
            Button(action: { Task { await model.savePlannedBroadcast() } }) {
                Text(primaryLabel)
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.85, green: 0.2, blue: 0.2))
            .disabled(!model.ytConnected || model.ytBusy)
            .keyboardShortcut(.defaultAction)
        }
    }

    private var primaryLabel: String {
        if editing != nil { return "Guardar cambios en YouTube" }
        return model.ytPlan.scheduled ? "Programar en YouTube" : "Crear directo en YouTube"
    }

    private var keyMissingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Crear una clave nueva solo para Conex")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(FrescoColor.text)
            hint("YouTube crea una clave reutilizable «Conex Studio», la app la deja en Destinos y une este directo a ella. Tu clave anterior sigue sirviendo en otros programas.")
            Button("Crear clave y unir el directo") {
                Task { await model.savePlannedBroadcast(newKey: true) }
            }
            .disabled(model.ytBusy || model.running)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var shareCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldLabel("Compartir")
            Text(model.liveShareURL.absoluteString)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(FrescoColor.text)
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.22))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack(spacing: 8) {
                Button("Copiar enlace") { model.copyLiveLink() }
                Button("Copiar mensaje") { model.copyLiveMessage() }
                Button("WhatsApp") { model.shareLiveWhatsApp() }
                ShareLink(
                    item: model.liveShareURL,
                    subject: Text(YouTubeChannelTarget.title),
                    message: Text(model.liveShareText())
                ) {
                    Label("Más…", systemImage: "square.and.arrow.up")
                }
                Spacer()
                if !model.shareNote.isEmpty {
                    Label(model.shareNote, systemImage: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green)
                }
            }
            if let warning = model.livePrivateWarning {
                hint(warning).foregroundStyle(.orange)
            } else if model.plannedBroadcast == nil {
                hint("Este enlace siempre lleva a tu directo en curso. Al crear o programar uno, cambia por el enlace exacto.")
            }
        }
        .padding(14)
        .background(FrescoColor.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Piezas

    private func fieldLabel(_ text: String, counter: String? = nil, over: Bool = false) -> some View {
        HStack {
            Text(text.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(FrescoColor.muted)
            Spacer()
            if let counter {
                Text(counter)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(over ? FrescoColor.live : FrescoColor.muted)
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(FrescoColor.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func banner(icon: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(FrescoColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(tint.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func chip(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.08))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(FrescoColor.text)
    }
}
