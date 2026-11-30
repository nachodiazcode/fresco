import AppKit
import CoreImage
import FrescoCore
import UniformTypeIdentifiers

extension StudioModel {
    func bootDesk() {
        ytClientID = defaults.string(forKey: Key.ytClient) ?? ""
        ytClientSecret = defaults.string(forKey: Key.ytSecret) ?? ""
        youtube.clientID = ytClientID
        youtube.clientSecret = ytClientSecret
        youtube.refreshToken = defaults.string(forKey: Key.ytRefresh) ?? ""
        if let planData = defaults.data(forKey: Key.ytPlan),
           let plan = try? JSONDecoder().decode(YTPlan.self, from: planData) {
            ytPlan = plan
        }
        syncIntroCountdown()

        invites.claim = { [weak self] name, done in
            Task { @MainActor in
                guard let self else {
                    done(nil)
                    return
                }
                guard let slot = GuestRoster.claimIndex(self.seats), self.seats.indices.contains(slot) else {
                    done(nil)
                    return
                }
                self.seats[slot].linked = true
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { self.seats[slot].name = trimmed }
                self.engine.setGuestMix(active: self.seats.contains(where: \.linked))
                self.syncGuestSource()
                self.applyGuestNames()
                done(slot)
            }
        }
        invites.onLeave = { [weak self] slot in
            Task { @MainActor in
                guard let self, self.seats.indices.contains(slot) else { return }
                self.seats[slot].linked = false
                self.engine.clearLinkedGuest(slot: slot)
                self.engine.setGuestMix(active: self.seats.contains(where: \.linked))
                self.syncGuestSource()
            }
        }
        invites.onJPEG = { [weak self] slot, data in
            self?.engine.pushGuestJPEG(slot: slot, data: data)
        }
        invites.onPCM = { [weak self] _, data in
            self?.engine.pushGuestPCM(data)
        }
        invites.onPublicURL = { [weak self] url in
            Task { @MainActor in
                guard let self else { return }
                let token = self.inviteToken()
                self.inviteURL = url.hasSuffix("/") ? "\(url)i/\(token)" : "\(url)/i/\(token)"
                self.inviteStatus = "Enlace listo. Compártelo por WhatsApp."
                self.inviteBusy = false
            }
        }
        invites.onStatus = { [weak self] text in
            Task { @MainActor in
                self?.inviteStatus = text
                self?.inviteBusy = false
            }
        }

        invites.start(token: inviteToken())
        if let saved = defaults.string(forKey: Key.twitchLogin) {
            let login = TwitchIRC.login(saved)
            if TwitchIRC.isLogin(login) { twitchLogin = login }
        }
        if youtubeOnly {
            twitchStatus = "Twitch apagado: solo YouTube"
        } else {
            startTwitchChat()
        }
        restoreMedia()
        if !youtube.refreshToken.isEmpty, !ytClientID.isEmpty, !ytClientSecret.isEmpty {
            Task { await self.reconnectYouTube() }
        }
    }

    func rememberYouTubeClient() {
        youtube.clientID = ytClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        youtube.clientSecret = ytClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        savePreferences()
    }

    func connectYouTube() async {
        rememberYouTubeClient()
        guard !youtube.clientID.isEmpty, !youtube.clientSecret.isEmpty else {
            ytStatus = "Pega el ID y el secreto del cliente de escritorio."
            return
        }
        if let problem = Self.clientProblem(id: youtube.clientID, secret: youtube.clientSecret) {
            ytStatus = problem
            return
        }
        ytBusy = true
        ytStatus = "Abriendo el navegador…"
        defer { ytBusy = false }
        do {
            let channel = try acceptChannel(try await youtube.connect())
            ytChannel = channel.title
            ytConnected = true
            clearDemoChat()
            ytStatus = "Conectado a \(channel.title)"
            savePreferences()
            await refreshYouTube()
        } catch {
            ytConnected = false
            ytStatus = error.localizedDescription
        }
    }

    func startYouTubeConnect() {
        ytConnectTask?.cancel()
        ytConnectTask = Task { [weak self] in
            await self?.connectYouTube()
            self?.ytConnectTask = nil
        }
    }

    func cancelYouTubeConnect() {
        ytConnectTask?.cancel()
        ytConnectTask = nil
    }

    /// Lo que se suele pegar por error en estos campos: la dirección o la clave RTMP de Destinos.
    static func clientProblem(id: String, secret: String) -> String? {
        let cleanID = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleanID.isEmpty { return nil }
        if cleanID.hasPrefix("rtmp") {
            return "Eso es la dirección RTMP: va en Destinos, y ya está ahí. Aquí va el ID de cliente de Google Cloud. Para transmitir no necesitas esta sección."
        }
        if !cleanID.hasSuffix(".apps.googleusercontent.com") {
            return "Ese ID no es de un cliente OAuth: termina en .apps.googleusercontent.com y se copia desde Credenciales en Google Cloud."
        }
        // Una clave de transmisión de YouTube tiene la forma abcd-efgh-ijkl-mnop-qrst.
        let cleanSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleanSecret.range(of: "^[a-z0-9]{4}(-[a-z0-9]{4}){4}$", options: .regularExpression) != nil {
            return "En Secreto pegaste una clave de transmisión. Esa va en Destinos; aquí va el secreto del cliente OAuth (empieza con GOCSPX-)."
        }
        return nil
    }

    func reconnectYouTube() async {
        ytStatus = "Reconectando el canal…"
        do {
            let channel = try acceptChannel(try await youtube.channel())
            ytChannel = channel.title
            ytConnected = true
            clearDemoChat()
            ytStatus = "Conectado a \(channel.title)"
            await refreshYouTube()
        } catch {
            ytConnected = false
            ytStatus = error.localizedDescription
        }
    }

    private func acceptChannel(_ channel: YTChannel) throws -> YTChannel {
        let wanted = YouTubeChannelTarget.handle
        let got = channel.handle
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            .lowercased()
        guard got.isEmpty || got == wanted else {
            youtube.refreshToken = ""
            savePreferences()
            throw YTError(message: "Entraste con \(channel.title) (\(channel.handle)). Este estudio usa @\(wanted).")
        }
        return channel
    }

    func disconnectYouTube() {
        ytPoll?.cancel()
        ytPoll = nil
        youtube.refreshToken = ""
        ytConnected = false
        ytChannel = ""
        ytBroadcastID = ""
        ytLiveChatID = ""
        ytViewers = nil
        ytStatus = "Desconectado"
        chatLines.removeAll { $0.platform == .youtube }
        pushProgramChat()
        savePreferences()
    }

    func commitTwitchLogin() {
        let login = TwitchIRC.login(twitchLogin)
        guard TwitchIRC.isLogin(login) else {
            twitchStatus = "Ese canal de Twitch no sirve."
            return
        }
        twitchLogin = login
        defaults.set(login, forKey: Key.twitchLogin)
        chatLines.removeAll { $0.platform == .twitch }
        pushProgramChat()
        if !youtubeOnly { startTwitchChat() }
    }

    func startTwitchChat() {
        let login = twitchLogin
        twitchChat.start(login: login, onLine: { [weak self] line in
            Task { @MainActor in
                self?.mergeChat([line])
            }
        }, onStatus: { [weak self] text in
            Task { @MainActor in
                self?.twitchStatus = text
            }
        })
    }

    func refreshYouTube() async {
        guard ytConnected || !youtube.refreshToken.isEmpty else {
            ytStatus = "Conecta el canal primero."
            return
        }
        ytBusy = true
        defer { ytBusy = false }
        do {
            let listing = try await youtube.listing()
            applyListing(listing)
            startChatPoll()
        } catch {
            ytStatus = error.localizedDescription
        }
    }

    func publishYouTube() async {
        let id = ytBroadcastID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            ytStatus = "Primero trae el directo del canal."
            return
        }
        ytBusy = true
        defer { ytBusy = false }
        do {
            try await youtube.publish(
                id: id,
                title: ytTitle,
                description: ytDescription,
                categoryID: ytCategoryID,
                snippetData: ytSnippetData
            )
            ytStatus = "Título y descripción publicados."
            await refreshYouTube()
        } catch {
            ytStatus = error.localizedDescription
        }
    }

    func createInvite() {
        if !inviteURL.isEmpty {
            inviteStatus = "El enlace ya está listo."
            return
        }
        guard GuestInviteServer.findCloudflared() != nil else {
            inviteURL = ""
            inviteStatus = "Falta cloudflared. Instálalo con: brew install cloudflared. Un enlace http de la red no abre la cámara del iPhone."
            return
        }
        inviteBusy = true
        inviteStatus = "Abriendo el túnel seguro…"
        invites.startTunnel()
    }

    func shareWhatsApp() {
        let link = inviteURL.isEmpty ? invites.lanURL() : inviteURL
        let text = inviteURL.isEmpty
            ? "Entra a mi directo: \(link). La cámara del iPhone se abre con el enlace https."
            : "Entra a mi directo de Conex Studio: \(link)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        var parts = URLComponents(string: "https://wa.me/")
        parts?.queryItems = [URLQueryItem(name: "text", value: text)]
        if let url = parts?.url {
            NSWorkspace.shared.open(url)
        }
    }

    func copyInvite() {
        let link = inviteURL.isEmpty ? invites.lanURL() : inviteURL
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        inviteStatus = "Enlace copiado."
    }

    func pickMusic() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mp3, .mpeg4Audio, .wav, .aiff]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Elige la música de fondo. Se mezcla sin frenar el video."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        musicTitle = url.deletingPathExtension().lastPathComponent
        if cameraConfig.nowPlayingTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cameraConfig.nowPlayingTitle = musicTitle
            cameraConfig.showNowPlaying = true
        }
        defaults.set(url.path, forKey: Key.musicPath)
        engine.setMusic(url: url)
        savePreferences()
    }

    func clearMusic() {
        musicTitle = ""
        defaults.removeObject(forKey: Key.musicPath)
        engine.setMusic(url: nil)
        savePreferences()
    }

    func pickBackdropImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .heic]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Imagen de fondo. En Solo Yo y Solo Pantalla tú quedas en un recuadro."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        storeBackdrop(url, kind: "image")
        engine.showBackdropImage(url)
    }

    func pickBackdropVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Video de fondo. Si se atrasa, se saltan cuadros para no trabar el directo."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        storeBackdrop(url, kind: "video")
        engine.showBackdropVideo(url)
    }

    func clearBackdropFile() {
        backdropTitle = ""
        defaults.removeObject(forKey: Key.backdropPath)
        defaults.removeObject(forKey: Key.backdropKind)
        engine.clearBackdrop()
        savePreferences()
    }

    // MARK: - Fuentes de imagen y video por escena + orden OBS

    /// Orden OBS normalizado de las fuentes de la escena activa (índice 0 = arriba / primer plano).
    var activeSourceOrder: [SceneLayerID] {
        cameraConfig.effectiveSourceOrder
    }

    func mediaSource(id: UUID) -> SceneMediaSource? {
        cameraConfig.mediaSources.first { $0.id == id }
    }

    /// Botón fácil para agregar una o más fuentes de imagen directo al lado de tu cara.
    func addImageSource(placement: MediaPlacementPreset? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .webP]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Elige una imagen (PNG, JPG, HEIC). Se agrega al lado de tu cara y luego puedes moverla u ordenarla."
        panel.prompt = "Agregar imagen"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            appendMediaSource(url: url, kind: .image, placement: placement)
        }
    }

    /// Botón fácil para agregar una fuente de video (MP4/MOV) directo al lado de tu cara.
    func addVideoSource(placement: MediaPlacementPreset? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Elige un video (MP4 o MOV). Se agrega al lado de tu cara sin trabar el directo."
        panel.prompt = "Agregar video"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appendMediaSource(url: url, kind: .video, placement: placement)
    }

    func appendMediaSource(url: URL, kind: SceneMediaKind, placement: MediaPlacementPreset? = nil) {
        let info = MediaProbe.inspect(url: url, kind: kind)
        let layout = activeScene?.layout ?? cameraConfig.sceneLayout
        let chosenPlacement = placement ?? MediaStageLayout.smartPlacement(
            for: layout,
            existing: cameraConfig.mediaSources,
            hostOnRight: cameraConfig.mediaBesideHostRight
        )
        let cleanName = url.deletingPathExtension().lastPathComponent
        let baseName = cleanName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (kind == .image ? "Imagen" : "Video")
            : cleanName

        var item = SceneMediaSource(
            name: baseName,
            kind: kind,
            path: url.path,
            visible: true,
            placement: chosenPlacement,
            aspectRatio: info.aspectRatio,
            fitMode: chosenPlacement == .background ? .fill : .fit,
            rounded: chosenPlacement != .background && chosenPlacement != .fullScreen && !info.hasTransparency,
            hasTransparency: info.hasTransparency,
            loop: true,
            paused: false,
            opacity: 1.0
        )
        let rect = MediaStageLayout.resolvedRect(for: item, layout: layout, bannerOn: cameraConfig.showTurnoOverlay, hostOnRight: cameraConfig.mediaBesideHostRight)
        item.x = Double(rect.minX)
        item.y = Double(rect.minY)
        item.width = Double(rect.width)
        item.height = Double(rect.height)

        var next = cameraConfig
        next.mediaSources.append(item)
        var order = SceneSourceStack.normalized(order: next.sourceOrder, mediaSources: next.mediaSources)
        let layerID = SceneLayerID.media(item.id)
        if chosenPlacement == .background {
            order = SceneSourceStack.moveBelowCamera(layerID, in: order)
        } else {
            // Al estilo OBS: la fuente recién agregada aparece arriba (en primer lugar) para verla y ordenarla al tiro.
            order = SceneSourceStack.moveToFront(layerID, in: order)
        }
        next.sourceOrder = order
        cameraConfig = next
        selectedSourceLayer = layerID
        engine.syncMediaSources(cameraConfig.mediaSources)
        savePreferences()
    }

    func updateMediaSource(_ id: UUID, _ mutate: (inout SceneMediaSource) -> Void) {
        var next = cameraConfig
        guard let idx = next.mediaSources.firstIndex(where: { $0.id == id }) else { return }
        let before = next.mediaSources[idx]
        mutate(&next.mediaSources[idx])
        guard next.mediaSources[idx] != before else { return }
        cameraConfig = next
        let after = next.mediaSources[idx]
        if before.visible != after.visible || before.path != after.path || before.loop != after.loop || before.paused != after.paused {
            engine.syncMediaSources(cameraConfig.mediaSources)
        }
        savePreferences()
    }

    func setMediaPlacement(_ id: UUID, _ preset: MediaPlacementPreset) {
        var next = cameraConfig
        guard let idx = next.mediaSources.firstIndex(where: { $0.id == id }) else { return }
        let layout = activeScene?.layout ?? next.sceneLayout
        let currentRect = MediaStageLayout.resolvedRect(for: next.mediaSources[idx], layout: layout, bannerOn: next.showTurnoOverlay, hostOnRight: next.mediaBesideHostRight)
        next.mediaSources[idx].placement = preset
        let layerID = SceneLayerID.media(id)
        var order = SceneSourceStack.normalized(order: next.sourceOrder, mediaSources: next.mediaSources)

        switch preset {
        case .background:
            next.mediaSources[idx].fitMode = .fill
            next.mediaSources[idx].rounded = false
            next.mediaSources[idx].x = 0
            next.mediaSources[idx].y = 0
            next.mediaSources[idx].width = 1
            next.mediaSources[idx].height = 1
            order = SceneSourceStack.moveBelowCamera(layerID, in: order)
        case .fullScreen:
            next.mediaSources[idx].fitMode = .fit
            next.mediaSources[idx].rounded = false
            next.mediaSources[idx].x = 0
            next.mediaSources[idx].y = 0
            next.mediaSources[idx].width = 1
            next.mediaSources[idx].height = 1
            if !SceneSourceStack.isAboveCamera(layerID, in: order) {
                order = SceneSourceStack.moveToFront(layerID, in: order)
            }
        case .besideRight, .besideLeft:
            next.mediaSources[idx].fitMode = .fit
            next.mediaSources[idx].rounded = !next.mediaSources[idx].hasTransparency
            let r = MediaStageLayout.resolvedRect(for: next.mediaSources[idx], layout: layout, bannerOn: next.showTurnoOverlay, hostOnRight: next.mediaBesideHostRight)
            next.mediaSources[idx].x = Double(r.minX)
            next.mediaSources[idx].y = Double(r.minY)
            next.mediaSources[idx].width = Double(r.width)
            next.mediaSources[idx].height = Double(r.height)
            if !SceneSourceStack.isAboveCamera(layerID, in: order) {
                order = SceneSourceStack.moveAboveCamera(layerID, in: order)
            }
        case .custom:
            next.mediaSources[idx].x = Double(currentRect.minX)
            next.mediaSources[idx].y = Double(currentRect.minY)
            next.mediaSources[idx].width = Double(currentRect.width)
            next.mediaSources[idx].height = Double(currentRect.height)
        }

        next.sourceOrder = order
        cameraConfig = next
        savePreferences()
    }

    func writeMediaRect(_ id: UUID, rect: CGRect) {
        var next = cameraConfig
        guard let idx = next.mediaSources.firstIndex(where: { $0.id == id }) else { return }
        let frameAspect = CGFloat(preset.width) / CGFloat(max(preset.height, 1))
        let clamped = MediaStageLayout.clampedRect(
            rect,
            aspectRatio: CGFloat(next.mediaSources[idx].aspectRatio),
            preserveAspect: next.mediaSources[idx].fitMode == .fit,
            frameAspect: frameAspect
        )
        next.mediaSources[idx].placement = .custom
        next.mediaSources[idx].x = Double(clamped.minX)
        next.mediaSources[idx].y = Double(clamped.minY)
        next.mediaSources[idx].width = Double(clamped.width)
        next.mediaSources[idx].height = Double(clamped.height)
        cameraConfig = next
    }

    func toggleMediaVisibility(_ id: UUID) {
        updateMediaSource(id) { $0.visible.toggle() }
    }

    func toggleMediaPause(_ id: UUID) {
        updateMediaSource(id) { $0.paused.toggle() }
    }

    func restartMediaVideo(_ id: UUID) {
        updateMediaSource(id) {
            $0.visible = true
            $0.paused = false
        }
        engine.restartMediaVideo(id: id)
    }

    func replaceMediaFile(_ id: UUID) {
        guard let existing = mediaSource(id: id) else { return }
        let panel = NSOpenPanel()
        if existing.kind == .image {
            panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .webP]
            panel.message = "Elige otra imagen para «\(existing.name)»."
        } else {
            panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
            panel.message = "Elige otro video para «\(existing.name)»."
        }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let info = MediaProbe.inspect(url: url, kind: existing.kind)
        updateMediaSource(id) { media in
            media.path = url.path
            media.aspectRatio = info.aspectRatio
            media.hasTransparency = info.hasTransparency
            if media.placement == .custom {
                let frameAspect = CGFloat(preset.width) / CGFloat(max(preset.height, 1))
                let adjusted = MediaStageLayout.clampedRect(
                    CGRect(x: media.x, y: media.y, width: media.width, height: media.height),
                    aspectRatio: CGFloat(info.aspectRatio),
                    preserveAspect: media.fitMode == .fit,
                    frameAspect: frameAspect
                )
                media.x = Double(adjusted.minX)
                media.y = Double(adjusted.minY)
                media.width = Double(adjusted.width)
                media.height = Double(adjusted.height)
            }
        }
    }

    func removeMediaSource(_ id: UUID) {
        var next = cameraConfig
        next.mediaSources.removeAll { $0.id == id }
        next.sourceOrder.removeAll { $0 == .media(id) }
        next.sourceOrder = SceneSourceStack.normalized(order: next.sourceOrder, mediaSources: next.mediaSources)
        cameraConfig = next
        if selectedSourceLayer == .media(id) {
            selectedSourceLayer = nil
        }
        engine.syncMediaSources(cameraConfig.mediaSources)
        savePreferences()
    }

    func copyMediaSourceToAllScenes(_ id: UUID) {
        guard let source = mediaSource(id: id) else { return }
        for index in scenes.indices where scenes[index].id != selectedSceneID {
            var clone = source
            clone.id = UUID()
            scenes[index].mediaSources.append(clone)
            var order = SceneSourceStack.normalized(order: scenes[index].sourceOrder, mediaSources: scenes[index].mediaSources)
            order = source.placement == .background
                ? SceneSourceStack.moveBelowCamera(.media(clone.id), in: order)
                : SceneSourceStack.moveToFront(.media(clone.id), in: order)
            scenes[index].sourceOrder = order
        }
        savePreferences()
    }

    func canMoveSourceLayer(_ id: SceneLayerID, by offset: Int) -> Bool {
        SceneSourceStack.canMove(id, by: offset, in: activeSourceOrder)
    }

    func moveSourceLayer(_ id: SceneLayerID, by offset: Int) {
        let updated = SceneSourceStack.move(id, by: offset, in: activeSourceOrder)
        applySourceOrder(updated)
    }

    func moveSourceLayer(_ id: SceneLayerID, toPositionOf target: SceneLayerID) {
        let current = activeSourceOrder
        guard let targetIndex = current.firstIndex(of: target) else { return }
        let updated = SceneSourceStack.move(id, toIndex: targetIndex, in: current)
        applySourceOrder(updated)
    }

    func moveSourceLayerToFront(_ id: SceneLayerID) {
        applySourceOrder(SceneSourceStack.moveToFront(id, in: activeSourceOrder))
    }

    func moveSourceLayerAboveCamera(_ id: SceneLayerID) {
        applySourceOrder(SceneSourceStack.moveAboveCamera(id, in: activeSourceOrder))
    }

    func moveSourceLayerBelowCamera(_ id: SceneLayerID) {
        applySourceOrder(SceneSourceStack.moveBelowCamera(id, in: activeSourceOrder))
    }

    func resetSourceOrder() {
        let fresh = SceneSourceStack.normalized(order: SceneLayerID.defaultOrder, mediaSources: cameraConfig.mediaSources)
        applySourceOrder(fresh)
    }

    private func applySourceOrder(_ order: [SceneLayerID]) {
        guard order != cameraConfig.sourceOrder else { return }
        var next = cameraConfig
        next.sourceOrder = order
        cameraConfig = next
        savePreferences()
    }

    /// Lo que sale en pantalla. Con el chat tranquilo entra un mensaje cada tantos segundos;
    /// el panel sigue mostrando todo.
    func pushProgramChat() {
        let style = cameraConfig.chatStyle
        let candidates = chatLines.filter { YouTubeChatFilter.accepts($0, style: style) }
        chatPacer.interval = Double(style.paceSeconds)
        let now = ProcessInfo.processInfo.systemUptime
        let released = chatPacer.update(candidates, now: now)
        let lines = YouTubeChatFilter.programLines(released, style: style)
        programLines = lines
        engine.updateChat(lines)
        scheduleChatPace(now: now)
    }

    private func scheduleChatPace(now: Double) {
        chatPaceTimer?.invalidate()
        chatPaceTimer = nil
        guard chatPacer.pending > 0 else { return }
        let timer = Timer(timeInterval: chatPacer.wait(now: now), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.chatPaceTimer = nil
                self?.pushProgramChat()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        chatPaceTimer = timer
    }

    func filteredChat() -> [ChatOverlayLine] {
        programLines
    }

    /// Todo el chat para el panel (no solo las líneas que caben en pantalla).
    func panelChat() -> [ChatOverlayLine] {
        let youtubeOnly = cameraConfig.chatStyle.youtubeOnly
        return chatLines.filter { !youtubeOnly || $0.platform == .youtube }
    }

    /// Mensajes que se ven ahora en el programa. Con un comentario destacado, el chat chico se esconde.
    func programChatIDs() -> Set<String> {
        guard cameraConfig.chatStyle.showOnProgram, cameraConfig.featuredComment == nil else { return [] }
        return Set(filteredChat().map(\.id))
    }

    // MARK: Comentario destacado

    var featuredComment: ChatOverlayLine? { cameraConfig.featuredComment }

    /// Clic en un comentario del panel: entra grande en pantalla; otro clic lo quita.
    func toggleFeatured(_ line: ChatOverlayLine) {
        setFeatured(YouTubeChatFilter.toggleFeatured(current: cameraConfig.featuredComment, picked: line))
    }

    func clearFeatured() {
        setFeatured(nil)
    }

    private func setFeatured(_ line: ChatOverlayLine?) {
        featuredHideTask?.cancel()
        featuredHideTask = nil
        if cameraConfig.featuredComment != line {
            cameraConfig.featuredComment = line
        }
        let seconds = cameraConfig.chatStyle.featuredSeconds
        guard let line, seconds > 0 else { return }
        let id = line.id
        featuredHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            guard !Task.isCancelled, let self, self.cameraConfig.featuredComment?.id == id else { return }
            self.featuredHideTask = nil
            self.cameraConfig.featuredComment = nil
        }
    }

    // MARK: Micrófono silenciado

    /// Micrófonos para hablar que están encendidos pero no se escuchan.
    var mutedMics: [MicMuteCheck.Input] {
        MicMuteCheck.muted(audio: audioConfig, cameraMic: cameraMic, macMic: macMic)
    }

    func unmuteMics() {
        var audio = audioConfig
        MicMuteCheck.unmute(&audio, cameraMic: cameraMic, macMic: macMic)
        if audio != audioConfig { audioConfig = audio }
    }

    /// Antes de salir al aire: si la voz está silenciada, pregunta primero.
    func goLive(_ action: @escaping () -> Void) {
        // Los mensajes de ejemplo nunca salen al aire.
        if !publishing { clearDemoChat() }
        guard !publishing, !starting, !mutedMics.isEmpty else {
            action()
            return
        }
        pendingGoLive = action
        muteAlert = true
    }

    func confirmGoLive(unmute: Bool) {
        let action = pendingGoLive
        pendingGoLive = nil
        muteAlert = false
        if unmute { unmuteMics() }
        action?()
    }

    func cancelGoLive() {
        pendingGoLive = nil
        muteAlert = false
    }

    // MARK: Los tres diseños

    var currentLook: ProgramLook {
        ProgramLook.current(layout: activeScene?.layout ?? cameraConfig.sceneLayout, banner: cameraConfig.bannerStyle)
    }

    /// Un clic en el panel: "Estadio" y "Mesa Radio" cambian el diseño de la escena; "Noticiero" e "Inclinado" eligen el cintillo.
    func applyLook(_ look: ProgramLook) {
        let layout = activeScene?.layout ?? cameraConfig.sceneLayout
        let target = look.applied(layout: layout, banner: cameraConfig.bannerStyle)
        if target.banner != cameraConfig.bannerStyle { cameraConfig.bannerStyle = target.banner }
        if target.layout != layout { updateActiveSceneLayout(target.layout) }
        if look != .estadio && look != .radio && look != .navegando, !sceneLayer(\.banner) { setSceneLayer(\.banner, true) }
    }

    // MARK: Chat de ejemplo

    var hasDemoChat: Bool {
        chatLines.contains(where: DemoChat.isDemo)
    }

    /// Para probar el panel y el comentario destacado sin canal. No se puede al aire.
    func loadDemoChat() {
        guard !running else { return }
        mergeChat(DemoChat.lines)
    }

    func clearDemoChat() {
        guard hasDemoChat else { return }
        if let featured = cameraConfig.featuredComment, DemoChat.isDemo(featured) { clearFeatured() }
        chatLines.removeAll(where: DemoChat.isDemo)
        pushProgramChat()
    }

    // MARK: Luz automática de la cámara

    /// Mide la cara en el último cuadro del monitor y ajusta la luz del look. Nil si no hay imagen que medir.
    func autoLight() -> AutoLight.Result? {
        guard !cameraConfig.cameraHidden, let frame = preview.latest(), let measured = AutoLight.meanLuma(of: frame) else { return nil }
        // "Natural" no procesa la imagen: para poder subir la luz hace falta un look.
        let applied: Float = cameraConfig.preset == .raw ? 0 : cameraConfig.exposure
        let result = AutoLight.exposure(current: applied, measured: measured)
        var next = cameraConfig
        if next.preset == .raw { next.applyPreset(.studioPro) }
        next.exposure = result.exposure
        if result.darkRoom {
            // En una pieza oscura, hundir negros y oscurecer esquinas se come la cara.
            next.blackCrush = min(next.blackCrush, 0.2)
            next.vignette = min(next.vignette, 0.15)
        }
        if next != cameraConfig { cameraConfig = next }
        return result
    }

    // MARK: Barra de abajo sin transmitir

    /// Una vez por segundo mide CPU, RAM, cuadros de la previa y temperatura. Al aire, manda el motor.
    func startIdleStats() {
        guard idleStatsTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickIdleStats() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        idleStatsTimer = timer
    }

    /// La portada cuenta hacia atrás hasta el directo programado en "Preparar directo".
    func syncIntroCountdown() {
        let target = IntroCountdown.target(scheduled: ytPlan.scheduled, start: ytPlan.start, now: Date())
        if cameraConfig.introCountdownTo != target { cameraConfig.introCountdownTo = target }
    }

    private func tickIdleStats() {
        // Un directo programado para mañana entra a la cuenta regresiva cuando faltan 24 horas; y se va a la hora.
        syncIntroCountdown()
        // Se mide siempre para que la ventana de un segundo no quede vieja al terminar una transmisión.
        let sample = idleSampler.sample()
        guard !running else { return }
        if idleStats.stats != sample { idleStats.stats = sample }
    }

    /// El chat de YouTube en el navegador, para escribir (el panel es solo lectura).
    func openYouTubeChat() {
        let id = ytBroadcastID.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = URLComponents(string: "https://www.youtube.com/live_chat")
        parts?.queryItems = [URLQueryItem(name: "is_popout", value: "1"), URLQueryItem(name: "v", value: id)]
        let url = id.isEmpty ? YouTubeChannelTarget.liveURL : (parts?.url ?? YouTubeChannelTarget.liveURL)
        NSWorkspace.shared.open(url)
    }

    private func inviteToken() -> String {
        if let saved = defaults.string(forKey: Key.inviteToken), saved.count >= 8 {
            return saved
        }
        let alphabet = Array("abcdefghijkmnopqrstuvwxyz23456789")
        var out = ""
        for _ in 0..<10 {
            out.append(alphabet.randomElement() ?? "a")
        }
        defaults.set(out, forKey: Key.inviteToken)
        return out
    }

    private func restoreMedia() {
        if let path = defaults.string(forKey: Key.musicPath), FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            musicTitle = url.deletingPathExtension().lastPathComponent
            engine.setMusic(url: url)
        }
        if let path = defaults.string(forKey: Key.backdropPath), FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            backdropTitle = url.lastPathComponent
            if defaults.string(forKey: Key.backdropKind) == "video" {
                engine.showBackdropVideo(url)
            } else {
                engine.showBackdropImage(url)
            }
        }
        engine.syncMediaSources(cameraConfig.mediaSources)
    }

    private func storeBackdrop(_ url: URL, kind: String) {
        backdropTitle = url.lastPathComponent
        defaults.set(url.path, forKey: Key.backdropPath)
        defaults.set(kind, forKey: Key.backdropKind)
        savePreferences()
    }

    private func applyListing(_ listing: YTListing) {
        ytBroadcastID = listing.id
        ytTitle = listing.title
        ytDescription = listing.description
        ytCategoryID = listing.categoryID.isEmpty ? "22" : listing.categoryID
        ytLiveChatID = listing.liveChatID
        ytViewers = listing.viewers
        ytSnippetData = listing.snippetData
        if listing.life.isEmpty {
            ytStatus = ytChannel.isEmpty ? "Directo listo" : "Conectado a \(ytChannel)"
        } else {
            ytStatus = listing.life
        }
    }

    private func startChatPoll() {
        ytPoll?.cancel()
        guard !ytLiveChatID.isEmpty else { return }
        ytPoll = Task { [weak self] in
            var pageToken = ""
            var ticks = 0
            while !Task.isCancelled {
                guard let self else { return }
                let chatID = await MainActor.run { self.ytLiveChatID }
                guard !chatID.isEmpty else { return }
                do {
                    let page = try await self.youtube.chat(liveChatID: chatID, pageToken: pageToken)
                    pageToken = page.nextToken
                    ticks += 1
                    await MainActor.run {
                        self.mergeChat(page.lines)
                    }
                    if ticks % 5 == 0, let listing = try? await self.youtube.listing() {
                        await MainActor.run {
                            self.ytViewers = listing.viewers
                            if !listing.liveChatID.isEmpty, listing.liveChatID != self.ytLiveChatID {
                                self.ytLiveChatID = listing.liveChatID
                            }
                        }
                    }
                    let wait = max(4, page.waitSeconds)
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                } catch {
                    if Task.isCancelled { return }
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                }
            }
        }
    }

    private func mergeChat(_ incoming: [ChatOverlayLine]) {
        var seen = Set(chatLines.map(\.id))
        for line in incoming where seen.insert(line.id).inserted {
            chatLines.append(line)
        }
        if chatLines.count > 200 {
            chatLines.removeFirst(chatLines.count - 200)
        }
        pushProgramChat()
    }
}

func conexQR(_ text: String) -> NSImage? {
    guard !text.isEmpty, let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
    filter.setValue(Data(text.utf8), forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    let rep = NSCIImageRep(ciImage: scaled)
    let image = NSImage(size: rep.size)
    image.addRepresentation(rep)
    return image
}
