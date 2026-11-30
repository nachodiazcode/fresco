import FrescoCore
import SwiftUI
import UniformTypeIdentifiers

/// Escenas y Fuentes a la izquierda del monitor, como los docks de OBS, con lo que a OBS le falta:
/// atajos ⌘1…⌘9 a la vista, la escena al aire en rojo, fuentes con estado y un ojo por escena,
/// el audio en la misma lista y confirmación antes de borrar.
struct ProjectSidebar: View {
    @ObservedObject var model: StudioModel
    @StateObject private var local = SidebarLocalState()

    var body: some View {
        VStack(spacing: 8) {
            scenesDock
            sourcesDock
            transitionBar
        }
        .padding(8)
        .frame(width: 276)
        .background(FrescoColor.panel)
        .overlay(alignment: .trailing) {
            Rectangle().fill(FrescoColor.line.opacity(0.85)).frame(width: 1)
        }
        .background(sceneHotkeys)
        .confirmationDialog(
            "¿Eliminar «\(SceneNaming.shortName(local.sceneToDelete?.name ?? ""))»?",
            isPresented: Binding(get: { local.sceneToDelete != nil }, set: { if !$0 { local.sceneToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Eliminar escena", role: .destructive) {
                if let scene = local.sceneToDelete {
                    if model.selectedSceneID != scene.id { model.selectScene(scene) }
                    model.removeSelectedScene()
                }
                local.sceneToDelete = nil
            }
            Button("Cancelar", role: .cancel) { local.sceneToDelete = nil }
        } message: {
            Text("Se borran su diseño, su huincha y sus fuentes. No se puede deshacer.")
        }
    }

    // MARK: - Escenas

    private var scenesDock: some View {
        let list = model.folderScenes
        let listHeight = min(max(CGFloat(list.count) * 27 + 6, 60), 250)
        return SidebarDock {
            HStack(spacing: 6) {
                DockTitle(title: "Escenas", icon: "rectangle.stack.fill")
                Spacer(minLength: 4)
                folderMenu
            }
            if model.editingFolderID != nil {
                HStack(spacing: 6) {
                    TextField("Nombre de la carpeta", text: $model.editingFolderName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .onSubmit { model.commitRenameFolder() }
                    Button(action: { model.commitRenameFolder() }) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(FrescoColor.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        } content: {
            ScrollView {
                VStack(spacing: 2) {
                    if list.isEmpty {
                        Text("Carpeta vacía. El + de abajo agrega la primera escena.")
                            .font(.system(size: 11))
                            .foregroundStyle(FrescoColor.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    }
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, scene in
                        sceneRow(scene, number: index + 1)
                    }
                }
                .padding(3)
            }
            .frame(height: listHeight)
        } toolbar: {
            DockToolButton(symbol: "plus", help: "Nueva escena") { model.addScene() }
            DockToolButton(symbol: "plus.square.on.square", help: "Duplicar la escena") {
                if let scene = model.activeScene { model.duplicateScene(scene) }
            }
            DockToolButton(symbol: "trash", help: "Eliminar la escena", disabled: model.scenes.count < 2) {
                local.sceneToDelete = model.activeScene
            }
            Spacer(minLength: 0)
            DockToolButton(symbol: "chevron.up", help: "Subir la escena",
                           disabled: !model.canMoveScene(model.selectedSceneID, by: -1)) {
                model.moveSceneInFolder(model.selectedSceneID, by: -1)
            }
            DockToolButton(symbol: "chevron.down", help: "Bajar la escena",
                           disabled: !model.canMoveScene(model.selectedSceneID, by: 1)) {
                model.moveSceneInFolder(model.selectedSceneID, by: 1)
            }
        }
    }

    private var folderMenu: some View {
        Menu {
            ForEach(model.folders) { folder in
                Button(action: { model.selectFolder(folder.id) }) {
                    if folder.id == model.activeFolderID {
                        Label("\(folder.name) · \(folder.sceneIDs.count)", systemImage: "checkmark")
                    } else {
                        Text("\(folder.name) · \(folder.sceneIDs.count)")
                    }
                }
            }
            Divider()
            Button("Nueva carpeta") { model.addFolder() }
            Button("Cambiar nombre…") { model.startRenamingFolder() }
            Button("Eliminar carpeta") { model.removeActiveFolder() }
                .disabled(model.folders.count < 2)
        } label: {
            Label(model.activeFolder?.name ?? "Carpeta", systemImage: "folder.fill")
                .font(.system(size: 10, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .tint(FrescoColor.accent)
        .frame(maxWidth: 150, alignment: .trailing)
        .help("Carpeta de escenas")
    }

    @ViewBuilder
    private func sceneRow(_ scene: StudioSceneItem, number: Int) -> some View {
        if model.editingSceneID == scene.id {
            HStack(spacing: 6) {
                Image(systemName: scene.layout.icon)
                    .font(.system(size: 10))
                    .foregroundStyle(FrescoColor.accent)
                    .frame(width: 16)
                TextField("Nombre de escena", text: $model.editingSceneName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit { model.commitRenameScene() }
                Button(action: { model.commitRenameScene() }) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(FrescoColor.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
        } else {
            SceneRow(
                scene: scene,
                number: number,
                selected: model.selectedSceneID == scene.id,
                onAir: model.selectedSceneID == scene.id && model.publishing,
                select: { model.selectScene(scene) },
                rename: { model.startRenamingScene(scene) }
            )
            .contextMenu { sceneMenu(scene) }
        }
    }

    @ViewBuilder
    private func sceneMenu(_ scene: StudioSceneItem) -> some View {
        Button("Cambiar nombre") { model.startRenamingScene(scene) }
        Button("Duplicar") { model.duplicateScene(scene) }
        Menu("Diseño") {
            ForEach(SceneLayoutKind.allCases) { kind in
                Button(action: {
                    if model.selectedSceneID != scene.id { model.selectScene(scene) }
                    model.updateActiveSceneLayout(kind)
                }) {
                    if kind == scene.layout {
                        Label(kind.rawValue, systemImage: "checkmark")
                    } else {
                        Text(kind.rawValue)
                    }
                }
            }
        }
        Divider()
        Button("Subir") { model.moveSceneInFolder(scene.id, by: -1) }
            .disabled(!model.canMoveScene(scene.id, by: -1))
        Button("Bajar") { model.moveSceneInFolder(scene.id, by: 1) }
            .disabled(!model.canMoveScene(scene.id, by: 1))
        if model.folders.count > 1 {
            Menu("Mover a carpeta") {
                ForEach(model.folders.filter { $0.id != model.activeFolderID }) { folder in
                    Button(folder.name) { model.moveScene(scene.id, to: folder.id) }
                }
            }
        }
        Divider()
        Button("Eliminar…", role: .destructive) { local.sceneToDelete = scene }
            .disabled(model.scenes.count < 2)
    }

    /// ⌘1…⌘9 cambian de escena, como los atajos de OBS pero ya configurados.
    private var sceneHotkeys: some View {
        ZStack {
            ForEach(1...9, id: \.self) { number in
                Button("Escena \(number)") { model.selectSceneNumber(number) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: - Fuentes (al estilo OBS: botones rápidos + lista ordenable de frente a fondo)

    private var sourcesDock: some View {
        let selected = model.selectedSourceLayer
        let selectedMediaID = selected?.mediaID
        return SidebarDock {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    DockTitle(title: "Fuentes", icon: "square.3.layers.3d")
                    Text(model.activeSceneName)
                        .font(.system(size: 10))
                        .foregroundStyle(FrescoColor.muted.opacity(0.8))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    layoutHeaderMenu
                }
                // Botones fáciles y directos para agregar imagen o video al lado de tu cara.
                HStack(spacing: 5) {
                    quickAddButton(title: "+ Imagen", icon: "photo.badge.plus", tint: FrescoColor.accent) {
                        model.addImageSource()
                    }
                    .help("Agrega una imagen (PNG, JPG, HEIC) al lado de tu cara. Luego la puedes mover, agrandar u ordenar.")

                    quickAddButton(title: "+ Video", icon: "film.fill", tint: Color(red: 0.96, green: 0.58, blue: 0.22)) {
                        model.addVideoSource()
                    }
                    .help("Agrega un video (MP4 o MOV) al lado de tu cara. Luego lo puedes mover, agrandar u ordenar.")
                }
            }
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    orderedSourcesList
                    sceneExtraSources
                    audioSources
                }
                .padding(3)
            }
            .frame(maxHeight: .infinity)
        } toolbar: {
            addSourceMenu
            DockToolButton(
                symbol: "minus",
                help: "Eliminar la imagen o video seleccionado",
                disabled: selectedMediaID == nil
            ) {
                if let id = selectedMediaID {
                    model.removeMediaSource(id)
                }
            }
            DockToolButton(
                symbol: "gearshape",
                help: selected == nil ? "Propiedades de la escena" : "Propiedades de la fuente seleccionada"
            ) {
                openPropertiesForSelected()
            }
            DockToolButton(symbol: "arrow.up.and.down.and.arrow.left.and.right",
                           help: "Mover y cambiar tamaño de imágenes, videos, logo, hashtag y EN VIVO sobre la previa",
                           active: model.editingGraphics) {
                model.editingGraphics.toggle()
            }
            Spacer(minLength: 0)
            DockToolButton(
                symbol: "chevron.up",
                help: "Subir fuente (más al frente / primer plano)",
                disabled: selected.map { !model.canMoveSourceLayer($0, by: -1) } ?? true
            ) {
                if let selected { model.moveSourceLayer(selected, by: -1) }
            }
            DockToolButton(
                symbol: "chevron.down",
                help: "Bajar fuente (más atrás / hacia el fondo)",
                disabled: selected.map { !model.canMoveSourceLayer($0, by: 1) } ?? true
            ) {
                if let selected { model.moveSourceLayer(selected, by: 1) }
            }
            sourcesMoreMenu
        }
        .frame(maxHeight: .infinity)
    }

    private var layoutHeaderMenu: some View {
        let layout = model.activeScene?.layout ?? model.cameraConfig.sceneLayout
        return Menu {
            ForEach(SceneLayoutKind.allCases) { kind in
                Button(action: { model.updateActiveSceneLayout(kind) }) {
                    if kind == layout { Label(kind.rawValue, systemImage: "checkmark") } else { Text(kind.rawValue) }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: layout.icon)
                    .font(.system(size: 8))
                Text("Diseño")
                    .font(.system(size: 9, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7))
            }
            .foregroundStyle(FrescoColor.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.06))
            .clipShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Diseño de esta escena: \(layout.rawValue)")
    }

    private func quickAddButton(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(FrescoColor.text)
            }
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(tint.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(tint.opacity(0.35), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var sourcesMoreMenu: some View {
        Menu {
            Button("Copiar visibilidad a todas las escenas") { model.copyLayersToAllScenes() }
            Button("Restablecer orden original de fuentes") { model.resetSourceOrder() }
            Divider()
            Button("Ajustes de cintillo y colores…") { model.openSettings(.tvGraphics) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(FrescoColor.muted)
                .frame(width: 20, height: 22)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Más opciones de fuentes")
    }

    private func openPropertiesForSelected() {
        switch model.selectedSourceLayer {
        case .media(let id):
            local.mediaPopoverID = id
        case .camera:
            local.cameraAdjust = true
        case .chat:
            model.showChatPanel = true
        case .nowPlaying:
            model.openSettings(.media)
        case .banner, .logo, .hashtag, .liveBadge, .none:
            model.openSettings(.tvGraphics)
        }
    }

    private var addSourceMenu: some View {
        Menu {
            Button(action: { model.addImageSource() }) {
                Label("Imagen…", systemImage: "photo.badge.plus")
            }
            Button(action: { model.addVideoSource() }) {
                Label("Video (MP4 / MOV)…", systemImage: "film.fill")
            }
            Divider()
            Button(action: { model.openSettings(.guests) }) {
                Label("Invitado por enlace", systemImage: "person.badge.plus")
            }
            Button(action: { model.pickMusic() }) {
                Label("Música de fondo…", systemImage: "music.quarternote.3")
            }
            Button(action: { model.openSettings(.tvGraphics) }) {
                Label("Logo y cintillo", systemImage: "seal.fill")
            }
            Divider()
            Button(action: { Task { await model.reloadSources() } }) {
                Label("Buscar cámaras y pantallas", systemImage: "arrow.clockwise")
            }
            .disabled(model.running)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(FrescoColor.text)
        .frame(width: 24, height: 22)
        .help("Agregar una fuente (imagen, video, invitado, música)")
    }

    // MARK: Lista ordenable estilo OBS (arriba = primer plano, abajo = fondo)

    @ViewBuilder
    private var orderedSourcesList: some View {
        let order = model.activeSourceOrder
        SourceGroupHeader(title: "Capas en pantalla", note: "arriba = al frente")
        ForEach(order) { layer in
            orderedLayerEntry(layer)
                .onDrag {
                    local.draggingLayer = layer
                    model.selectedSourceLayer = layer
                    return NSItemProvider(object: layer.rawKey as NSString)
                }
                .onDrop(of: [.plainText], delegate: SourceOrderDropDelegate(target: layer, local: local, model: model))
        }
    }

    @ViewBuilder
    private func orderedLayerEntry(_ layer: SceneLayerID) -> some View {
        let isSelected = model.selectedSourceLayer == layer
        switch layer {
        case .media(let id):
            if let media = model.mediaSource(id: id) {
                mediaLayerRow(media, selected: isSelected)
            }
        case .camera:
            cameraLayerRow(selected: isSelected)
        case .banner:
            let config = model.cameraConfig
            let bannerOn = model.sceneLayer(\.banner)
            layerRow(
                \.banner,
                layerID: .banner,
                icon: "rectangle.bottomthird.inset.filled",
                title: "Cintillo",
                subtitle: config.turnoHeadline,
                selected: isSelected,
                doubleClick: { model.openSettings(.tvGraphics) }
            )
            SourceRow(
                icon: "text.alignleft",
                title: "Huincha",
                subtitle: tickerSummary,
                status: .none,
                indent: true,
                dimmed: !bannerOn,
                action: { model.showChatPanel = false }
            )
            subLayerRow(\.clock, icon: "clock.fill", title: "Reloj", indent: true, dimmed: !bannerOn)
        case .logo:
            let config = model.cameraConfig
            layerRow(
                \.logo,
                layerID: .logo,
                icon: "seal.fill",
                title: "Logo",
                subtitle: config.logoPath.isEmpty ? "Logo del programa" : URL(fileURLWithPath: config.logoPath).deletingPathExtension().lastPathComponent,
                selected: isSelected,
                doubleClick: { model.editingGraphics = true }
            )
        case .hashtag:
            layerRow(
                \.hashtag,
                layerID: .hashtag,
                icon: "number",
                title: "Hashtag",
                subtitle: model.cameraConfig.turnoHashtag.replacingOccurrences(of: "\n", with: " "),
                selected: isSelected,
                doubleClick: { model.editingGraphics = true }
            )
        case .liveBadge:
            layerRow(
                \.liveBadge,
                layerID: .liveBadge,
                icon: "dot.radiowaves.left.and.right",
                title: "EN VIVO",
                subtitle: nil,
                selected: isSelected,
                doubleClick: { model.editingGraphics = true }
            )
        case .chat:
            layerRow(
                \.chat,
                layerID: .chat,
                icon: "bubble.left.and.bubble.right.fill",
                title: "Chat en pantalla",
                subtitle: model.cameraConfig.chatStyle.frame.rawValue,
                selected: isSelected,
                doubleClick: { model.showChatPanel = true }
            )
        case .nowPlaying:
            let title = model.cameraConfig.nowPlayingTitle
            layerRow(
                \.nowPlaying,
                layerID: .nowPlaying,
                icon: "music.note",
                title: "Ahora suena",
                subtitle: title.isEmpty ? "Sin canción" : title,
                selected: isSelected,
                doubleClick: { model.openSettings(.media) }
            )
        }
    }

    private func mediaLayerRow(_ media: SceneMediaSource, selected: Bool) -> some View {
        let layerID = SceneLayerID.media(media.id)
        let missing = media.path.isEmpty || !FileManager.default.fileExists(atPath: media.path)
        let belowCamera = !SceneSourceStack.isAboveCamera(layerID, in: model.activeSourceOrder)
        let layout = model.activeScene?.layout ?? model.cameraConfig.sceneLayout
        let subtitle: String = {
            if missing { return "Archivo no encontrado" }
            if !media.visible { return "Oculto en esta escena" }
            if media.kind == .video && media.paused { return "En pausa · \(media.placement.shortLabel)" }
            if belowCamera && media.placement != .background && layout == .soloHost {
                return "Detrás de cámara (sube ▲ o elige Fondo)"
            }
            return media.placement.shortLabel
        }()
        let iconTint = media.kind == .image ? FrescoColor.accent : Color(red: 0.96, green: 0.58, blue: 0.22)

        return SourceRow(
            icon: media.kind == .image ? "photo.fill" : "film.fill",
            iconTint: iconTint,
            title: media.name,
            subtitle: subtitle,
            status: missing ? .warning : (media.visible ? .ok : .idle),
            dimmed: !media.visible,
            selected: selected,
            reorderable: true,
            action: { model.selectedSourceLayer = layerID },
            doubleClick: {
                model.selectedSourceLayer = layerID
                local.mediaPopoverID = media.id
            }
        ) {
            if media.kind == .video && media.visible && !missing {
                Button(action: { model.toggleMediaPause(media.id) }) {
                    Image(systemName: media.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 9))
                        .frame(width: 18, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selected ? Color.white : FrescoColor.muted)
                .help(media.paused ? "Reanudar video" : "Pausar video")
            }
            Button(action: {
                model.selectedSourceLayer = layerID
                local.mediaPopoverID = media.id
            }) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(selected ? Color.white.opacity(0.9) : FrescoColor.muted)
            .help("Ubicación, tamaño y opciones")
            VisibilityToggle(
                on: media.visible,
                symbols: ("eye.fill", "eye.slash"),
                help: media.visible ? "Ocultar en esta escena" : "Mostrar en esta escena",
                inverted: selected
            ) {
                model.toggleMediaVisibility(media.id)
            }
        }
        .popover(
            isPresented: Binding(
                get: { local.mediaPopoverID == media.id },
                set: { if !$0 && local.mediaPopoverID == media.id { local.mediaPopoverID = nil } }
            ),
            arrowEdge: .trailing
        ) {
            MediaSourcePopover(model: model, mediaID: media.id) {
                local.mediaPopoverID = nil
            }
        }
        .contextMenu {
            Button("Ubicación y propiedades…") { local.mediaPopoverID = media.id }
            Button("Mover y agrandar en el monitor") {
                model.selectedSourceLayer = layerID
                model.editingGraphics = true
            }
            Divider()
            Menu("Ubicar rápido") {
                Button("Al lado izquierdo de mi cara") { model.setMediaPlacement(media.id, .besideLeft) }
                Button("Al lado derecho de mi cara") { model.setMediaPlacement(media.id, .besideRight) }
                Button("Primer plano (pantalla completa)") { model.setMediaPlacement(media.id, .fullScreen) }
                Button("Fondo (detrás de mí)") { model.setMediaPlacement(media.id, .background) }
            }
            if media.kind == .video {
                Button(media.paused ? "Reproducir video" : "Pausar video") { model.toggleMediaPause(media.id) }
                Button("Reiniciar video desde el inicio") { model.restartMediaVideo(media.id) }
            }
            Divider()
            layerOrderContextItems(layerID)
            Divider()
            Button("Cambiar archivo…") { model.replaceMediaFile(media.id) }
            Button("Copiar a todas las escenas") { model.copyMediaSourceToAllScenes(media.id) }
            Button("Eliminar fuente", role: .destructive) { model.removeMediaSource(media.id) }
        }
    }

    private func cameraLayerRow(selected: Bool) -> some View {
        let cameraOn = model.sceneLayer(\.camera)
        return SourceRow(
            icon: "video.fill",
            title: "Cámara",
            subtitle: cameraOn
                ? (model.selectedSource?.title ?? (model.sources.isEmpty ? "Buscando…" : "Sin cámara elegida"))
                : "Tapada en esta escena",
            status: model.selectedSource == nil ? .warning : .ok,
            dimmed: !cameraOn,
            selected: selected,
            reorderable: true,
            action: { model.selectedSourceLayer = .camera },
            doubleClick: {
                model.selectedSourceLayer = .camera
                local.cameraAdjust = true
            }
        ) {
            sourcePicker(
                selected: model.sourceID,
                options: model.sources,
                choose: { model.userChoseSource($0) }
            )
            .disabled(model.running)
            .help(model.running ? "La cámara se elige antes de salir al aire" : "Elegir la cámara")
            VisibilityToggle(
                on: cameraOn,
                symbols: ("eye.fill", "eye.slash"),
                help: cameraOn ? "Tapar la cámara en esta escena (los gráficos siguen)" : "Mostrar la cámara en esta escena",
                inverted: selected
            ) {
                model.setSceneLayer(\.camera, !cameraOn)
            }
        }
        .popover(isPresented: $local.cameraAdjust, arrowEdge: .trailing) {
            CameraAdjustView(model: model)
        }
        .help("Clic: seleccionar para ordenar · Doble clic: luz, contraste y color de la cámara")
        .contextMenu {
            Button("Ajustar imagen…") { local.cameraAdjust = true }
            Divider()
            layerOrderContextItems(.camera)
            Divider()
            Button("Mostrar la cámara en todas las escenas") { model.setSceneLayerEverywhere(\.camera, true) }
            Button("Tapar la cámara en todas las escenas") { model.setSceneLayerEverywhere(\.camera, false) }
        }
    }

    @ViewBuilder
    private func layerOrderContextItems(_ layerID: SceneLayerID) -> some View {
        Button("Traer al frente (primer lugar)") { model.moveSourceLayerToFront(layerID) }
            .disabled(!model.canMoveSourceLayer(layerID, by: -1))
        Button("Subir capa") { model.moveSourceLayer(layerID, by: -1) }
            .disabled(!model.canMoveSourceLayer(layerID, by: -1))
        Button("Bajar capa") { model.moveSourceLayer(layerID, by: 1) }
            .disabled(!model.canMoveSourceLayer(layerID, by: 1))
        if layerID != .camera {
            if SceneSourceStack.isAboveCamera(layerID, in: model.activeSourceOrder) {
                Button("Enviar detrás de mi cámara") { model.moveSourceLayerBelowCamera(layerID) }
            } else {
                Button("Traer delante de mi cámara") { model.moveSourceLayerAboveCamera(layerID) }
            }
        }
    }

    // Invitados, pantalla de juego, navegador, portada y fondo clásico (si el usuario tenía uno configurado).
    @ViewBuilder
    private var sceneExtraSources: some View {
        let layout = model.activeScene?.layout ?? model.cameraConfig.sceneLayout
        let hasBackdrop = !model.backdropTitle.isEmpty
        let needsExtra = layout.guestIsScreen || layout.supportsStageScreen || layout.guestSlots > 0 || layout == .intro || hasBackdrop

        if needsExtra {
            if layout == .radioPanel {
                let count = max(1, min(4, model.cameraConfig.radioCameraCount))
                HStack(spacing: 4) {
                    Text("ESCENA · MESA RADIO (\(count))")
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(FrescoColor.muted.opacity(0.85))
                    Spacer(minLength: 4)
                    Button(action: { model.removeRadioWindow() }) {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(count <= 1 ? FrescoColor.muted.opacity(0.35) : FrescoColor.muted)
                    .disabled(count <= 1)
                    .help("Quitar una ventana de Mesa Radio")
                    Button(action: { model.addRadioWindow() }) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(count >= 4 ? FrescoColor.muted.opacity(0.35) : FrescoColor.accent)
                    .disabled(count >= 4)
                    .help("Sumar una ventana a Mesa Radio (hasta 4)")
                }
                .padding(.horizontal, 6)
                .padding(.top, 5)
                .padding(.bottom, 1)
            } else {
                SourceGroupHeader(title: "Escena", note: layout.rawValue)
            }

            if layout.guestIsScreen {
                SourceRow(
                    icon: "gamecontroller.fill",
                    title: "Pantalla / juego",
                    subtitle: model.sources.first { $0.id == model.guestSourceID }?.title ?? "Sin pantalla",
                    status: model.guestSourceID.isEmpty ? .warning : .ok
                ) {
                    sourcePicker(
                        selected: model.guestSourceID,
                        options: model.sources.filter { !$0.isCamera },
                        choose: { model.userChoseGuestSource($0) }
                    )
                }
            }

            if layout.supportsStageScreen {
                let pickedID = model.seats.first?.sourceID ?? ""
                let pickedTitle = model.sources.first { $0.id == pickedID }?.title
                SourceRow(
                    icon: "macwindow",
                    iconTint: FrescoColor.accent,
                    title: "Navegador / ventana",
                    subtitle: pickedTitle ?? "Opcional (o usa + Imagen / + Video)",
                    status: pickedTitle != nil ? .ok : .idle
                ) {
                    Menu {
                        Button("Ninguno (usar imagen o video)") { model.userChoseGuestSource("") }
                        Divider()
                        ForEach(model.sources.filter { !$0.isCamera }) { src in
                            Button(src.title) { model.userChoseGuestSource(src.id) }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .modifier(RowMenuStyle())
                    .help("Elegir ventana de navegador o pantalla para mostrar al lado")
                }
            }

            if layout == .radioPanel {
                let camCount = max(1, min(4, model.cameraConfig.radioCameraCount))
                let guestCams = max(0, camCount - 1)
                ForEach(0..<guestCams, id: \.self) { slot in
                    radioSeatRow(slot: slot, isPhoneSlot: false)
                }
                if model.cameraConfig.radioShowPhone {
                    if camCount <= 3 {
                        radioSeatRow(slot: 2, isPhoneSlot: true)
                    } else {
                        SourceRow(
                            icon: "iphone",
                            title: "Teléfono central",
                            subtitle: "Muestra chat en vivo / portada",
                            status: .ok
                        )
                    }
                }
            } else {
                ForEach(0..<layout.guestSlots, id: \.self) { slot in
                    radioSeatRow(slot: slot, isPhoneSlot: false)
                }
            }

            if layout.guestSlots > 0 && (layout != .radioPanel || model.cameraConfig.radioCameraCount > 1) {
                SourceRow(
                    icon: "link",
                    title: "Invitar por enlace",
                    subtitle: model.seats.filter(\.linked).isEmpty ? "Nadie conectado" : "\(model.seats.filter(\.linked).count) en línea",
                    status: .none,
                    action: { model.openSettings(.guests) }
                )
            }
            if layout == .intro {
                SourceRow(
                    icon: "sparkles.tv.fill",
                    title: "Portada",
                    subtitle: model.cameraConfig.introTitle,
                    status: .none,
                    action: { model.openSettings(.tvGraphics) }
                )
            }
            if hasBackdrop {
                let backdropOn = model.sceneLayer(\.backdrop)
                SourceRow(
                    icon: "photo.on.rectangle.angled",
                    title: "Fondo global",
                    subtitle: backdropOn ? model.backdropTitle : "Apagado en esta escena",
                    status: .none,
                    dimmed: !backdropOn,
                    action: { model.openSettings(.media) }
                ) {
                    VisibilityToggle(
                        on: backdropOn,
                        symbols: ("eye.fill", "eye.slash"),
                        help: backdropOn ? "Quitar el fondo en esta escena" : "Poner el fondo en esta escena"
                    ) {
                        model.setSceneLayer(\.backdrop, !backdropOn)
                    }
                }
                .contextMenu {
                    Button("Poner el fondo en todas las escenas") { model.setSceneLayerEverywhere(\.backdrop, true) }
                    Button("Quitar el fondo en todas las escenas") { model.setSceneLayerEverywhere(\.backdrop, false) }
                    Divider()
                    Button("Quitar archivo de fondo", role: .destructive) { model.clearBackdropFile() }
                }
            }
        }
    }

    private func radioSeatRow(slot: Int, isPhoneSlot: Bool) -> some View {
        let seat = model.seats.indices.contains(slot) ? model.seats[slot] : nil
        let rawName = seat?.name ?? ""
        let title = isPhoneSlot && (rawName.isEmpty || rawName == "Invitado 3")
            ? "Teléfono / Pantalla"
            : (rawName.isEmpty ? "Ventana \(slot + 2)" : rawName)
        let emptySubtitle = isPhoneSlot ? "Sin fuente (muestra chat o logo)" : "Esperando cámara o ventana"
        return SourceRow(
            icon: isPhoneSlot ? "iphone" : "person.fill",
            title: title,
            subtitle: seat.map { seat in
                seat.linked ? "Conectado por enlace"
                    : (model.sources.first { $0.id == seat.sourceID }?.title ?? emptySubtitle)
            } ?? emptySubtitle,
            status: (seat?.linked ?? false) || !(seat?.sourceID.isEmpty ?? true) ? .ok : .idle
        ) {
            sourcePicker(
                selected: seat?.sourceID ?? "",
                options: model.sources.filter { $0.id != model.sourceID },
                choose: { model.userChoseSeat(slot, sourceID: $0) }
            )
        }
    }

    private var tickerSummary: String {
        let count = model.sceneTickerMessages.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        switch count {
        case 0: return "Sin mensajes"
        case 1: return "1 mensaje"
        default: return "\(count) mensajes"
        }
    }

    private func layerRow(
        _ key: WritableKeyPath<SceneLayers, Bool>,
        layerID: SceneLayerID,
        icon: String,
        title: String,
        subtitle: String?,
        selected: Bool,
        doubleClick: (() -> Void)? = nil
    ) -> some View {
        let on = model.sceneLayer(key)
        return SourceRow(
            icon: icon,
            title: title,
            subtitle: subtitle,
            status: .none,
            dimmed: !on,
            selected: selected,
            reorderable: true,
            action: { model.selectedSourceLayer = layerID },
            doubleClick: doubleClick
        ) {
            VisibilityToggle(
                on: on,
                symbols: ("eye.fill", "eye.slash"),
                help: on ? "Ocultar en esta escena" : "Mostrar en esta escena",
                inverted: selected
            ) {
                model.setSceneLayer(key, !on)
            }
        }
        .contextMenu {
            layerOrderContextItems(layerID)
            Divider()
            Button("Mostrar en todas las escenas") { model.setSceneLayerEverywhere(key, true) }
            Button("Ocultar en todas las escenas") { model.setSceneLayerEverywhere(key, false) }
        }
    }

    private func subLayerRow(
        _ key: WritableKeyPath<SceneLayers, Bool>,
        icon: String,
        title: String,
        indent: Bool = false,
        dimmed: Bool = false
    ) -> some View {
        let on = model.sceneLayer(key)
        return SourceRow(
            icon: icon,
            title: title,
            subtitle: nil,
            status: .none,
            indent: indent,
            dimmed: dimmed || !on
        ) {
            VisibilityToggle(
                on: on,
                symbols: ("eye.fill", "eye.slash"),
                help: on ? "Ocultar en esta escena" : "Mostrar en esta escena"
            ) {
                model.setSceneLayer(key, !on)
            }
        }
        .contextMenu {
            Button("Mostrar en todas las escenas") { model.setSceneLayerEverywhere(key, true) }
            Button("Ocultar en todas las escenas") { model.setSceneLayerEverywhere(key, false) }
        }
    }

    // Audio: es el mismo en todas las escenas.
    @ViewBuilder
    private var audioSources: some View {
        SourceGroupHeader(title: "Audio", note: "todas las escenas")
        audioRow(icon: "macbook", title: "Audio del Mac", isOn: $model.systemAudio)
        audioRow(icon: "cable.connector",
                 title: model.audioConfig.um2Mode ? "Behringer UM2" : "Mic de la cámara",
                 isOn: $model.cameraMic)
        audioRow(icon: "mic.fill", title: "Micrófono del Mac", isOn: $model.macMic)
        let bedOn = !model.audioConfig.bedMuted
        SourceRow(
            icon: "music.quarternote.3",
            title: "Música de fondo",
            subtitle: model.musicTitle.isEmpty ? "Sin música" : model.musicTitle,
            status: .none,
            dimmed: !bedOn || model.musicTitle.isEmpty,
            action: { model.openSettings(.media) }
        ) {
            VisibilityToggle(
                on: bedOn,
                symbols: ("speaker.wave.2.fill", "speaker.slash.fill"),
                help: bedOn ? "Silenciar la música" : "Activar la música"
            ) {
                model.audioConfig.bedMuted.toggle()
            }
        }
    }

    private func audioRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        SourceRow(icon: icon, title: title, subtitle: nil, status: .none, dimmed: !isOn.wrappedValue) {
            VisibilityToggle(
                on: isOn.wrappedValue,
                symbols: ("speaker.wave.2.fill", "speaker.slash.fill"),
                help: model.running ? "Las entradas se eligen antes de salir al aire; para callarla usa el mezclador" : (isOn.wrappedValue ? "Apagar esta entrada" : "Encender esta entrada")
            ) {
                isOn.wrappedValue.toggle()
            }
            .disabled(model.running)
        }
    }

    private func sourcePicker(selected: String, options: [CaptureSource], choose: @escaping (String) -> Void) -> some View {
        Menu {
            if options.isEmpty {
                Button("No hay fuentes disponibles") {}.disabled(true)
            }
            ForEach(options) { option in
                Button(action: { choose(option.id) }) {
                    if option.id == selected { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
                }
            }
            Divider()
            Button("Buscar de nuevo") { Task { await model.reloadSources() } }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
        }
        .modifier(RowMenuStyle())
    }

    // MARK: - Transición

    private var transitionBar: some View {
        HStack(spacing: 6) {
            Image(systemName: model.cameraConfig.transitionKind.icon)
                .font(.system(size: 10))
                .foregroundStyle(Color(red: 0.98, green: 0.82, blue: 0.30))
            Picker("Transición", selection: $model.cameraConfig.transitionKind) {
                ForEach(SceneTransitionKind.allCases) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            Menu {
                ForEach([150, 250, 320, 450, 600, 800], id: \.self) { ms in
                    Button("\(ms) ms") { model.cameraConfig.transitionDurationMs = ms }
                }
            } label: {
                Text("\(model.cameraConfig.transitionDurationMs) ms")
                    .font(.system(size: 10, design: .monospaced))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Duración de la transición")
            Button(action: { model.triggerTestTransition() }) {
                Image(systemName: "play.fill")
                    .font(.system(size: 8))
                    .frame(width: 20, height: 20)
                    .background(FrescoColor.accent.opacity(0.18))
                    .foregroundStyle(FrescoColor.accent)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Probar la transición")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(SidebarDock<EmptyView, EmptyView, EmptyView>.well)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(FrescoColor.line.opacity(0.6), lineWidth: 1))
    }
}

// MARK: - Piezas del panel

/// Estado local del panel. La app no usa @State (la macro no está en este toolchain).
private final class SidebarLocalState: ObservableObject {
    @Published var sceneToDelete: StudioSceneItem?
    @Published var cameraAdjust = false
    @Published var mediaPopoverID: UUID? = nil
    @Published var draggingLayer: SceneLayerID? = nil
}

/// Reordenamiento en vivo al arrastrar una fuente sobre otra, igual que en OBS.
private struct SourceOrderDropDelegate: DropDelegate {
    let target: SceneLayerID
    let local: SidebarLocalState
    let model: StudioModel

    func dropEntered(info: DropInfo) {
        guard let dragged = local.draggingLayer, dragged != target else { return }
        model.moveSourceLayer(dragged, toPositionOf: target)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        local.draggingLayer = nil
        return true
    }
}

/// Si el mouse está encima de una fila o botón.
private final class HoverFlag: ObservableObject {
    @Published var on = false
}

/// Un dock como los de OBS: título, contenido y barra de herramientas abajo.
private struct SidebarDock<Header: View, Content: View, Toolbar: View>: View {
    static var well: Color { Color(red: 12.0 / 255, green: 28.0 / 255, blue: 54.0 / 255) }

    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @ViewBuilder var toolbar: Toolbar

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) { header }
                .padding(.horizontal, 8)
                .padding(.top, 7)
                .padding(.bottom, 5)
            content
            Rectangle().fill(FrescoColor.line.opacity(0.45)).frame(height: 1)
            HStack(spacing: 2) { toolbar }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
        }
        .background(Self.well)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(FrescoColor.line.opacity(0.6), lineWidth: 1))
    }
}

private struct DockTitle: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(FrescoColor.accent)
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(FrescoColor.muted)
        }
        .fixedSize()
    }
}

private struct DockToolButton: View {
    let symbol: String
    let help: String
    var disabled = false
    var active = false
    let action: () -> Void
    @StateObject private var hover = HoverFlag()

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(active ? FrescoColor.accent.opacity(0.3) : Color.white.opacity(hover.on && !disabled ? 0.08 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? FrescoColor.accent : FrescoColor.text.opacity(disabled ? 0.3 : 0.85))
        .disabled(disabled)
        .onHover { hover.on = $0 }
        .help(help)
    }
}

/// Una escena: clic la pone al aire, doble clic le cambia el nombre.
private struct SceneRow: View {
    let scene: StudioSceneItem
    let number: Int
    let selected: Bool
    let onAir: Bool
    let select: () -> Void
    let rename: () -> Void
    @StateObject private var hover = HoverFlag()

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: scene.layout.icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(selected ? Color.white.opacity(0.92) : FrescoColor.muted)
                .frame(width: 16)
            Text(SceneNaming.shortName(scene.name))
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if onAir {
                Text("AL AIRE")
                    .font(.system(size: 8, weight: .heavy))
                    .tracking(0.5)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.22))
                    .clipShape(Capsule())
            }
            if number <= 9 {
                Text("⌘\(number)")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(selected ? Color.white.opacity(0.7) : FrescoColor.muted.opacity(hover.on ? 0.9 : 0.55))
            }
        }
        .foregroundStyle(selected ? Color.white : FrescoColor.text)
        .padding(.horizontal, 7)
        .frame(height: 25)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(selected ? (onAir ? Color(red: 0.80, green: 0.16, blue: 0.20) : FrescoColor.accent)
                      : Color.white.opacity(hover.on ? 0.06 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture {
            // Sin esperar al doble clic: el primer clic cambia la escena al tiro.
            if NSApp.currentEvent?.clickCount == 2 { rename() } else { select() }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(SceneNaming.shortName(scene.name))
        .help(number <= 9 ? "\(SceneNaming.shortName(scene.name)) · ⌘\(number) · doble clic para cambiar el nombre" : SceneNaming.shortName(scene.name))
    }
}

private struct SourceGroupHeader: View {
    let title: String
    var note: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 8, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(FrescoColor.muted)
            if let note {
                Text("· \(note)")
                    .font(.system(size: 8))
                    .foregroundStyle(FrescoColor.muted.opacity(0.6))
            }
            Spacer()
        }
        .padding(.horizontal, 6)
        .padding(.top, 7)
        .padding(.bottom, 2)
    }
}

enum SourceStatus {
    case none, ok, idle, warning
}

/// Una fuente: ícono, nombre, de qué se trata y su control a la derecha (ojo, parlante o selector).
private struct SourceRow<Trailing: View>: View {
    let icon: String
    var iconTint: Color? = nil
    let title: String
    let subtitle: String?
    let status: SourceStatus
    var indent = false
    var dimmed = false
    var selected = false
    var reorderable = false
    var action: (() -> Void)? = nil
    var doubleClick: (() -> Void)? = nil
    @ViewBuilder var trailing: Trailing
    @StateObject private var hover = HoverFlag()

    var body: some View {
        HStack(spacing: 5) {
            if indent {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 8))
                    .foregroundStyle(FrescoColor.muted.opacity(0.5))
                    .frame(width: 10)
            } else if reorderable {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 8))
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : FrescoColor.muted.opacity(hover.on ? 0.85 : 0.42))
                    .frame(width: 9)
            }
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(selected ? Color.white : (iconTint ?? FrescoColor.muted))
                    .frame(width: 16)
                statusDot.offset(x: 2, y: 2)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(selected ? Color.white.opacity(0.78) : (status == .warning ? Color.orange : FrescoColor.muted))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 4)
            trailing
        }
        .foregroundStyle(selected ? Color.white : FrescoColor.text)
        .opacity(dimmed && !selected ? 0.42 : 1)
        .padding(.horizontal, 6)
        .frame(minHeight: subtitle?.isEmpty == false ? 30 : 24)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(selected ? FrescoColor.accent.opacity(0.85) : Color.white.opacity(hover.on && (action != nil || doubleClick != nil) ? 0.06 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hover.on = $0 }
        .onTapGesture {
            if NSApp.currentEvent?.clickCount == 2, let doubleClick {
                doubleClick()
            } else {
                action?()
            }
        }
    }

    @ViewBuilder
    private var statusDot: some View {
        switch status {
        case .none:
            EmptyView()
        case .ok:
            Circle().fill(Color(red: 0.30, green: 0.85, blue: 0.45)).frame(width: 5, height: 5)
        case .idle:
            Circle().fill(Color.white.opacity(0.3)).frame(width: 5, height: 5)
        case .warning:
            Circle().fill(Color.orange).frame(width: 5, height: 5)
        }
    }
}

extension SourceRow where Trailing == EmptyView {
    init(icon: String, iconTint: Color? = nil, title: String, subtitle: String?, status: SourceStatus,
         indent: Bool = false, dimmed: Bool = false, selected: Bool = false, reorderable: Bool = false,
         action: (() -> Void)? = nil, doubleClick: (() -> Void)? = nil) {
        self.init(icon: icon, iconTint: iconTint, title: title, subtitle: subtitle, status: status,
                  indent: indent, dimmed: dimmed, selected: selected, reorderable: reorderable,
                  action: action, doubleClick: doubleClick, trailing: { EmptyView() })
    }
}

/// El ojo de OBS (o el parlante, para el audio).
private struct VisibilityToggle: View {
    let on: Bool
    let symbols: (on: String, off: String)
    let help: String
    var inverted = false
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: on ? symbols.on : symbols.off)
                .font(.system(size: 11))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(inverted ? Color.white.opacity(on ? 1 : 0.6) : (on ? FrescoColor.accent : FrescoColor.muted.opacity(0.55)))
        .help(help)
    }
}

private struct RowMenuStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(FrescoColor.muted)
            .font(.system(size: 9, weight: .semibold))
            .frame(width: 22, height: 20)
    }
}
