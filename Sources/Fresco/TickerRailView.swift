import FrescoCore
import SwiftUI

struct TickerRailView: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $model.showChatPanel) {
                Text("Al aire").tag(false)
                Text("Chat").tag(true)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 8)

            if model.showChatPanel {
                ChatDockView(model: model)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            } else {
                ScrollView {
                    rail
                }
            }
        }
        .frame(width: 248)
        .background(FrescoColor.panel)
        .overlay(alignment: .leading) { Rectangle().fill(FrescoColor.line).frame(width: 1) }
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 12) {
            railCard("Diseño") {
                let current = model.currentLook
                let gridLooks: [ProgramLook] = [.noticiero, .estadio, .inclinado, .radio]
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 8) {
                    ForEach(gridLooks) { look in
                        lookTile(look, current: current, wide: false)
                    }
                }
                lookTile(.navegando, current: current, wide: true)
                Text("Solo en la escena «\(model.activeSceneName)»: cada escena guarda su diseño y su cintillo.")
                    .font(.system(size: 9))
                    .foregroundStyle(FrescoColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            railCard("Título") {
                TextField("U de Chile lucha por O'Higgins", text: $model.headlineDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, weight: .bold))
                    .onSubmit { model.applyHeadline(model.headlineDraft) }
                Button("Poner título") { model.applyHeadline(model.headlineDraft) }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.12, green: 0.38, blue: 0.86))
                shortcutList(model.headlineShortcuts) { model.applyHeadline($0) }
                rotationEditor
            }
            if model.activeScene?.layout == .chatStage {
                railCard("Letrero · Yo al centro") {
                    Text("El nombre del programa a la izquierda, con los colores de la U. Un renglón por línea; las palabras cortas (como «DEL») van en una etiqueta roja.")
                        .font(.system(size: 10))
                        .foregroundStyle(FrescoColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("EL SENDERO\nDEL\nCHUNCHO", text: $model.cameraConfig.stageTitle, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(2...4)
                }
            }
            if model.activeScene?.layout == .radioPanel {
                let count = max(1, min(4, model.cameraConfig.radioCameraCount))
                railCard("Mesa Radio · \(count) \(count == 1 ? "ventana" : "ventanas")") {
                    HStack(spacing: 4) {
                        Text("Ventanas")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(FrescoColor.muted)
                        Spacer()
                        ForEach(1...4, id: \.self) { n in
                            Button("\(n)") { model.setRadioCameraCount(n) }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 22, height: 20)
                                .background(count == n ? FrescoColor.accent : Color.white.opacity(0.08))
                                .foregroundStyle(count == n ? Color.black : FrescoColor.text)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                    HStack(spacing: 6) {
                        Button(action: { model.removeRadioWindow() }) {
                            Label("Quitar", systemImage: "minus")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(count <= 1)

                        Button(action: { model.addRadioWindow() }) {
                            Label("Sumar ventana", systemImage: "plus")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(FrescoColor.accent)
                        .controlSize(.mini)
                        .disabled(count >= 4)
                    }
                    Toggle("Mostrar teléfono (chat / pantalla)", isOn: Binding(
                        get: { model.cameraConfig.radioShowPhone },
                        set: { model.setRadioShowPhone($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 10, weight: .semibold))

                    Divider().opacity(0.35)
                    Text("Encabezados arriba")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(FrescoColor.muted)
                    HStack(spacing: 6) {
                        TextField("SENDERO", text: $model.cameraConfig.radioLeftTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, weight: .bold))
                        TextField("RADIO", text: $model.cameraConfig.radioRightTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, weight: .bold))
                    }
                    Text("Nombres en las pastillas")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(FrescoColor.muted)
                    TextField("Ventana 1 · Tu nombre", text: $model.cameraConfig.hostName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, weight: .semibold))
                    if count >= 2 {
                        TextField("Ventana 2 · Invitado 1", text: seatNameBinding(0))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }
                    if count >= 3 {
                        TextField("Ventana 3 · Invitado 2", text: seatNameBinding(1))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }
                    if count >= 4 {
                        TextField("Ventana 4 · Invitado 3", text: seatNameBinding(2))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }
                    Text("Elige la cámara o ventana de cada invitado en Fuentes › Escena.")
                        .font(.system(size: 9))
                        .foregroundStyle(FrescoColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.activeScene?.layout == .mediaBeside {
                railCard("Navegando · Contenido al lado") {
                    Text("Muestra tu navegador, una foto o un video en grande mientras tu cara sale al costado.")
                        .font(.system(size: 10))
                        .foregroundStyle(FrescoColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button(action: { model.addImageSource() }) {
                            Label("+ Imagen", systemImage: "photo.badge.plus")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(FrescoColor.accent)
                        .controlSize(.small)

                        Button(action: { model.addVideoSource() }) {
                            Label("+ Video", systemImage: "film.stack")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Navegador / ventana en vivo")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(FrescoColor.muted)
                        let windowOptions = model.sources.filter { !$0.isCamera }
                        Picker("Navegador", selection: Binding(
                            get: { model.seats.first?.sourceID ?? "" },
                            set: { model.userChoseGuestSource($0) }
                        )) {
                            Text("Ninguno (usar imagen o video)").tag("")
                            ForEach(windowOptions) { src in
                                Text(src.title).tag(src.id)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }
                    Toggle("Mi cámara a la derecha", isOn: Binding(
                        get: { model.cameraConfig.mediaBesideHostRight },
                        set: { model.setMediaBesideHostRight($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 10, weight: .semibold))

                    TextField("Tu nombre", text: $model.cameraConfig.hostName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            railCard("Huincha · \(model.activeSceneName)") {
                Text("Cada escena tiene sus propios mensajes. Sin mensajes, la huincha va sin texto.")
                    .font(.system(size: 10))
                    .foregroundStyle(FrescoColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
                let messages = model.sceneTickerMessages
                if messages.isEmpty {
                    Text("Esta escena no tiene mensajes.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(FrescoColor.muted)
                        .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(messages.enumerated()), id: \.element) { index, message in
                            HStack(alignment: .top, spacing: 4) {
                                Text(message)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(FrescoColor.text)
                                    .lineLimit(3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if index > 0 {
                                    Button(action: { model.moveTickerUp(message) }) {
                                        Image(systemName: "arrow.up")
                                    }
                                    .buttonStyle(.plain)
                                    .help("Subir: sale antes en la huincha")
                                }
                                Button(action: { model.removeTicker(message) }) {
                                    Image(systemName: "xmark.circle.fill")
                                }
                                .buttonStyle(.plain)
                                .help("Quitar de esta escena")
                            }
                            .font(.system(size: 10))
                            .foregroundStyle(FrescoColor.muted)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(FrescoColor.accent.opacity(0.18))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
                TextField("Mensaje nuevo para esta escena…", text: $model.tickerDraft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .lineLimit(2...4)
                    .onSubmit { model.applyTicker(model.tickerDraft) }
                HStack(spacing: 6) {
                    Button("Agregar a esta escena") { model.applyTicker(model.tickerDraft) }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(FrescoColor.accent)
                        .disabled(model.tickerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !messages.isEmpty {
                        Button("Copiar a todas") { model.copyTickerToAllScenes() }
                            .font(.system(size: 10))
                            .buttonStyle(.link)
                            .help("Pone estos mismos mensajes en todas las escenas")
                    }
                }
                if !model.tickerPhrases.isEmpty {
                    Text("Frases guardadas · toca para agregar")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(FrescoColor.muted)
                    shortcutList(model.tickerPhrases.filter { !messages.contains($0) }) { model.applyTicker($0) }
                }
            }
            railCard("Pantalla de pausa") {
                Text("Sale al apretar Pausar: tapa la cámara, calla los micrófonos y la huincha sigue.")
                    .font(.system(size: 10))
                    .foregroundStyle(FrescoColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("VOLVEMOS EN UN MOMENTO", text: $model.cameraConfig.pauseTitle)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, weight: .bold))
                TextField("No te vayas: el chat sigue abierto", text: $model.cameraConfig.pauseSubtitle)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
            }
            railCard("Logo") {
                LogoEditor(model: model)
            }
        }
        .padding(10)
        .frame(width: 236)
    }

    private func seatNameBinding(_ slot: Int) -> Binding<String> {
        Binding(
            get: { model.seats.indices.contains(slot) ? model.seats[slot].name : "" },
            set: { model.renameSeat(slot, name: $0) }
        )
    }

    private func lookTile(_ look: ProgramLook, current: ProgramLook, wide: Bool) -> some View {
        Button(action: { model.applyLook(look) }) {
            VStack(spacing: 3) {
                LookThumbnail(look: look)
                    .frame(height: wide ? 46 : 44)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(current == look ? FrescoColor.accent : Color.white.opacity(0.15), lineWidth: current == look ? 2 : 1)
                    )
                if wide {
                    HStack(spacing: 5) {
                        Text(look.title)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(current == look ? FrescoColor.text : FrescoColor.muted)
                        Text("·  \(look.inspiration)")
                            .font(.system(size: 8.5))
                            .foregroundStyle(FrescoColor.muted.opacity(0.85))
                    }
                } else {
                    Text(look.title)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(current == look ? FrescoColor.text : FrescoColor.muted)
                    Text(look.inspiration)
                        .font(.system(size: 8))
                        .foregroundStyle(FrescoColor.muted.opacity(0.8))
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(lookHelp(look))
    }

    private func lookHelp(_ look: ProgramLook) -> String {
        switch look {
        case .noticiero: return "Cintillo recto con letra de noticiero"
        case .estadio: return "Tú al centro, el chat de YouTube al lado y el letrero del programa"
        case .inclinado: return "Cintillo inclinado con el nombre del programa y tu hashtag"
        case .radio: return "Mesa Radio dinámica: elige de 1 a 4 ventanas con nombres editables y teléfono opcional"
        case .navegando: return "Tu navegador, una foto o un video en grande a un lado y tu cámara reaccionando al otro"
        }
    }

    /// Títulos que rotan en el cintillo, como en Turno.
    @ViewBuilder
    private var rotationEditor: some View {
        let rotation = model.cameraConfig.headlineRotation
        Divider().opacity(0.4)
        HStack {
            Text("Rotan en el cintillo")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(FrescoColor.muted)
            Spacer()
            Picker("", selection: $model.cameraConfig.headlineSeconds) {
                Text("No rotan").tag(0)
                ForEach([6, 8, 12, 20], id: \.self) { Text("cada \($0) s").tag($0) }
            }
            .labelsHidden()
            .controlSize(.mini)
            .frame(width: 96)
            .disabled(rotation.isEmpty)
        }
        if rotation.isEmpty {
            Text("Agrega frases como «¡Hazte miembro!» o «Síguenos en…»: entran una tras otra con las letras de lado.")
                .font(.system(size: 9))
                .foregroundStyle(FrescoColor.muted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(rotation, id: \.self) { title in
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 8))
                            .foregroundStyle(FrescoColor.accent)
                        Text(title)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(FrescoColor.text)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Button(action: { model.cameraConfig.headlineRotation.removeAll { $0 == title } }) {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(FrescoColor.muted)
                        .help("Sacar de la rotación")
                    }
                }
            }
        }
        Button(action: addDraftToRotation) {
            Label("Agregar a la rotación", systemImage: "plus")
                .font(.system(size: 10, weight: .semibold))
        }
        .buttonStyle(.link)
        .disabled(model.headlineDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .help("Agrega lo que escribiste arriba a los títulos que rotan")
    }

    private func addDraftToRotation() {
        let text = model.headlineDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var config = model.cameraConfig
        if !config.headlineRotation.contains(where: { $0.caseInsensitiveCompare(text) == .orderedSame }),
           config.turnoHeadline.caseInsensitiveCompare(text) != .orderedSame {
            config.headlineRotation.append(text)
        }
        if config.headlineSeconds == 0 { config.headlineSeconds = 8 }
        model.cameraConfig = config
    }

    private func railCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(FrescoColor.muted)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func shortcutList(_ items: [String], tap: @escaping (String) -> Void) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items, id: \.self) { item in
                    Button(action: { tap(item) }) {
                        Text(item)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(FrescoColor.text)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxHeight: 108)
    }
}

/// Dibujito de cada diseño para el panel. Son formas simples: no cuesta nada dibujarlas.
private struct LookThumbnail: View {
    let look: ProgramLook

    private let navy = Color(red: 0.04, green: 0.07, blue: 0.13)
    private let blue = Color(red: 0.05, green: 0.20, blue: 0.62)
    private let red = Color(red: 0.86, green: 0.10, blue: 0.16)

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(navy))
            switch look {
            case .noticiero:
                // Persona al centro, barra azul del título y huincha blanca.
                context.fill(Path(ellipseIn: CGRect(x: w * 0.42, y: h * 0.12, width: w * 0.16, height: h * 0.28)), with: .color(.white.opacity(0.35)))
                context.fill(Path(roundedRect: CGRect(x: w * 0.30, y: h * 0.40, width: w * 0.40, height: h * 0.30), cornerRadius: 3), with: .color(.white.opacity(0.25)))
                context.fill(Path(CGRect(x: 0, y: h * 0.68, width: w, height: h * 0.20)), with: .color(blue))
                context.fill(Path(CGRect(x: w * 0.22, y: h * 0.74, width: w * 0.56, height: h * 0.08)), with: .color(.white))
                context.fill(Path(CGRect(x: 0, y: h * 0.88, width: w, height: h * 0.12)), with: .color(.white.opacity(0.9)))
            case .estadio:
                // Cancha abajo, tú al centro en celeste, el chat a la derecha en rojo y el letrero a la izquierda.
                context.fill(Path(CGRect(x: 0, y: h * 0.70, width: w, height: h * 0.30)), with: .color(Color(red: 0.08, green: 0.36, blue: 0.14)))
                context.stroke(Path(roundedRect: CGRect(x: w * 0.36, y: h * 0.08, width: w * 0.28, height: h * 0.62), cornerRadius: 2), with: .color(Color(red: 0.25, green: 0.95, blue: 1)), lineWidth: 1.5)
                context.stroke(Path(roundedRect: CGRect(x: w * 0.69, y: h * 0.14, width: w * 0.27, height: h * 0.70), cornerRadius: 2), with: .color(red), lineWidth: 1.5)
                for i in 0..<3 {
                    context.fill(Path(CGRect(x: w * 0.73, y: h * (0.50 + Double(i) * 0.10), width: w * 0.18, height: h * 0.04)), with: .color(.white.opacity(0.7)))
                }
                context.fill(Path(CGRect(x: w * 0.05, y: h * 0.42, width: w * 0.26, height: h * 0.09)), with: .color(.white))
                context.fill(Path(CGRect(x: w * 0.05, y: h * 0.54, width: w * 0.08, height: h * 0.06)), with: .color(red))
                context.fill(Path(CGRect(x: w * 0.05, y: h * 0.62, width: w * 0.22, height: h * 0.09)), with: .color(.white))
            case .inclinado:
                // Bloque azul, barra blanca inclinada y esquina roja.
                context.fill(Path(ellipseIn: CGRect(x: w * 0.42, y: h * 0.12, width: w * 0.16, height: h * 0.28)), with: .color(.white.opacity(0.35)))
                context.fill(Path(roundedRect: CGRect(x: w * 0.30, y: h * 0.40, width: w * 0.40, height: h * 0.28), cornerRadius: 3), with: .color(.white.opacity(0.25)))
                func slant(_ x: Double, _ width: Double, _ color: Color) {
                    var path = Path()
                    let top = h * 0.68
                    let bottom = h * 0.88
                    let skew = w * 0.04
                    path.move(to: CGPoint(x: x, y: bottom))
                    path.addLine(to: CGPoint(x: x + width - skew, y: bottom))
                    path.addLine(to: CGPoint(x: x + width, y: top))
                    path.addLine(to: CGPoint(x: x + skew, y: top))
                    path.closeSubpath()
                    context.fill(path, with: .color(color))
                }
                slant(w * 0.24, w * 0.56, .white)
                slant(w * 0.02, w * 0.26, blue)
                slant(w * 0.78, w * 0.20, red)
                context.fill(Path(CGRect(x: 0, y: h * 0.90, width: w, height: h * 0.10)), with: .color(Color(red: 0.02, green: 0.08, blue: 0.26)))
            case .radio:
                // Fondo nocturno con resplandor verde abajo, 3 cámaras verticales + teléfono central-derecho.
                context.fill(Path(CGRect(x: 0, y: h * 0.72, width: w, height: h * 0.28)), with: .color(Color(red: 0.10, green: 0.34, blue: 0.09)))
                let cards: [Double] = [0.03, 0.24, 0.77]
                for cx in cards {
                    let card = CGRect(x: w * cx, y: h * 0.10, width: w * 0.19, height: h * 0.68)
                    context.fill(Path(roundedRect: card, cornerRadius: 2.5), with: .color(.white.opacity(0.14)))
                    context.stroke(Path(roundedRect: card, cornerRadius: 2.5), with: .color(.white.opacity(0.9)), lineWidth: 1)
                    let pill = CGRect(x: card.minX + card.width * 0.08, y: h * 0.83, width: card.width * 0.84, height: h * 0.10)
                    context.fill(Path(roundedRect: pill, cornerRadius: 2.5), with: .color(.black.opacity(0.85)))
                    context.stroke(Path(roundedRect: pill, cornerRadius: 2.5), with: .color(.white.opacity(0.9)), lineWidth: 0.8)
                }
                let phone = CGRect(x: w * 0.46, y: h * 0.04, width: w * 0.28, height: h * 0.92)
                context.fill(Path(roundedRect: phone, cornerRadius: 4), with: .color(Color(red: 0.05, green: 0.10, blue: 0.22)))
                context.stroke(Path(roundedRect: phone, cornerRadius: 4), with: .color(.white.opacity(0.7)), lineWidth: 1.5)
            case .navegando:
                // Escenario grande a la izquierda (navegador / imagen / video) + tu cámara a la derecha.
                let stage = CGRect(x: w * 0.04, y: h * 0.10, width: w * 0.60, height: h * 0.78)
                context.fill(Path(roundedRect: stage, cornerRadius: 3), with: .color(Color(red: 0.11, green: 0.22, blue: 0.42)))
                context.stroke(Path(roundedRect: stage, cornerRadius: 3), with: .color(.white.opacity(0.55)), lineWidth: 1)
                // Barra tipo navegador + bloque de imagen
                context.fill(Path(roundedRect: CGRect(x: stage.minX + 3, y: stage.minY + 3, width: stage.width - 6, height: 5), cornerRadius: 1.5), with: .color(.white.opacity(0.25)))
                context.fill(Path(roundedRect: CGRect(x: stage.minX + 5, y: stage.minY + 12, width: stage.width * 0.48, height: stage.height * 0.45), cornerRadius: 2), with: .color(Color(red: 0.25, green: 0.78, blue: 0.98).opacity(0.55)))
                context.fill(Path(roundedRect: CGRect(x: stage.minX + stage.width * 0.57, y: stage.minY + 14, width: stage.width * 0.34, height: 3), cornerRadius: 1), with: .color(.white.opacity(0.65)))
                context.fill(Path(roundedRect: CGRect(x: stage.minX + stage.width * 0.57, y: stage.minY + 21, width: stage.width * 0.26, height: 3), cornerRadius: 1), with: .color(.white.opacity(0.4)))

                let host = CGRect(x: w * 0.68, y: h * 0.10, width: w * 0.28, height: h * 0.78)
                context.fill(Path(roundedRect: host, cornerRadius: 3), with: .color(.white.opacity(0.14)))
                context.stroke(Path(roundedRect: host, cornerRadius: 3), with: .color(Color(red: 0.25, green: 0.95, blue: 1)), lineWidth: 1.4)
                context.fill(Path(ellipseIn: CGRect(x: host.midX - 5, y: host.minY + 6, width: 10, height: 10)), with: .color(.white.opacity(0.45)))
                context.fill(Path(roundedRect: CGRect(x: host.minX + 5, y: host.minY + 18, width: host.width - 10, height: 12), cornerRadius: 3), with: .color(.white.opacity(0.3)))
            }
        }
    }
}
