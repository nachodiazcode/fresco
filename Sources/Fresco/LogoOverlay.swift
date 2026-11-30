import AppKit
import FrescoCore
import SwiftUI

/// Marcos de la previa. No se queman en el programa: solo aparecen con Editar.
struct LogoDragOverlay: NSViewRepresentable {
    @ObservedObject var model: StudioModel

    func makeNSView(context: Context) -> LogoDragView {
        let view = LogoDragView()
        view.model = model
        return view
    }

    func updateNSView(_ nsView: LogoDragView, context: Context) {
        nsView.model = model
        nsView.syncSelectionFromModel()
        nsView.needsDisplay = true
    }
}

struct EditGraphicsButton: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        Button(action: { model.editingGraphics.toggle() }) {
            HStack(spacing: 4) {
                Image(systemName: model.editingGraphics ? "checkmark" : "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.system(size: 9))
                Text(model.editingGraphics ? "Listo" : "Editar")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(model.editingGraphics ? FrescoColor.accent : FrescoColor.panel)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(model.editingGraphics ? 0 : 0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(model.editingGraphics
            ? "Los marcos no salen al aire. Listo los oculta."
            : "Mueve y cambia el tamaño de imágenes, videos, logo, hashtag y EN VIVO. Imán al centro y márgenes, flechas para ajustar, ⌘Z deshace. El marco no sale al aire.")
    }
}

/// Editor sobre la previa: imágenes, videos, logo, hashtag y EN VIVO.
/// Arrastrar mueve, la esquina cambia el tamaño, hay imán a centro y márgenes seguros,
/// las flechas ajustan (⇧ ×10), ⌥ suelta el imán, ⌘Z deshace y Esc termina.
final class LogoDragView: NSView {
    var model: StudioModel?
    private enum Drag { case none, move, resize }
    private enum Mark: Equatable { case logo, hashtag, badge, media(UUID) }
    private enum DragPayload: Equatable {
        case logo(LogoPlacement)
        case media(CGRect)
    }
    private struct Hit {
        var mark: Mark
        var rect: CGRect
        var payload: DragPayload
        var label: String
        var aspectRatio: CGFloat
        var fitMode: MediaFitMode
    }
    private var drag: Drag = .none
    private var mark: Mark = .logo
    private var selected: Mark?
    private var hovering: Mark?
    private var grab = CGPoint.zero
    private var resizeStart = 0.0
    private var resizeAnchor = CGPoint.zero
    private var resizeRect = CGRect.zero
    private var before: DragPayload?
    private var guideX: CGFloat?
    private var guideY: CGFloat?
    private var pending: DragPayload?
    private var lastWrite: CFAbsoluteTime = 0
    private var tracking: NSTrackingArea?
    private let snapDistance: CGFloat = 7
    /// Margen seguro de TV: 3,5 % por lado.
    private let safeMargin: CGFloat = 0.035
    private let accent = NSColor(calibratedRed: 0.35, green: 0.86, blue: 0.96, alpha: 1)

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { model?.editingGraphics == true }

    func syncSelectionFromModel() {
        guard drag == .none, let model, model.editingGraphics else { return }
        let mapped = markForLayer(model.selectedSourceLayer)
        if let mapped, hits().contains(where: { $0.mark == mapped }) {
            selected = mapped
        }
    }

    private func markForLayer(_ layer: SceneLayerID?) -> Mark? {
        guard let layer else { return nil }
        switch layer {
        case .logo: return .logo
        case .hashtag: return .hashtag
        case .liveBadge: return .badge
        case .media(let id): return .media(id)
        case .camera, .banner, .chat, .nowPlaying: return nil
        }
    }

    private func layerForMark(_ mark: Mark) -> SceneLayerID {
        switch mark {
        case .logo: return .logo
        case .hashtag: return .hashtag
        case .badge: return .liveBadge
        case .media(let id): return .media(id)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return hit(at: local) == nil ? nil : self
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) {
        guard model?.editingGraphics == true, drag == .none else { return }
        let point = convert(event.locationInWindow, from: nil)
        let found = hit(at: point)
        if found?.mark != hovering {
            hovering = found?.mark
            needsDisplay = true
        }
        if let found {
            (knobZone(found.rect).contains(point) ? resizeCursor : NSCursor.openHand).set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hovering != nil {
            hovering = nil
            needsDisplay = true
        }
        if drag == .none { NSCursor.arrow.set() }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let chosen = hit(at: point) else { return }
        window?.makeFirstResponder(self)
        mark = chosen.mark
        selected = chosen.mark
        model?.selectedSourceLayer = layerForMark(chosen.mark)
        before = chosen.payload
        if knobZone(chosen.rect).contains(point) {
            drag = .resize
            if case .logo(let placement) = chosen.payload {
                resizeStart = placement.height
            } else {
                resizeStart = 0
            }
            resizeAnchor = point
            resizeRect = chosen.rect
            resizeCursor.set()
        } else {
            drag = .move
            grab = CGPoint(x: point.x - chosen.rect.minX, y: point.y - chosen.rect.minY)
            NSCursor.closedHand.set()
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let model, bounds.width > 8, bounds.height > 8 else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let current = hits().first(where: { $0.mark == mark }) else { return }
        let magnet = !event.modifierFlags.contains(.option)

        switch current.payload {
        case .logo(var next):
            switch drag {
            case .move:
                let w = current.rect.width
                let h = current.rect.height
                var x = point.x - grab.x
                var y = point.y - grab.y
                guideX = nil
                guideY = nil
                if magnet {
                    (x, guideX) = snap(x, size: w, span: bounds.width)
                    (y, guideY) = snap(y, size: h, span: bounds.height)
                }
                x = min(max(0, x), max(0, bounds.width - w))
                y = min(max(0, y), max(0, bounds.height - h))
                next.x = Double(x / bounds.width)
                next.y = Double(y / bounds.height)
            case .resize:
                // Arrastre en diagonal: cuenta el eje que más se movió, en proporción al recuadro.
                let dx = (point.x - resizeAnchor.x) / max(resizeRect.width, 1) * resizeRect.height
                let dy = point.y - resizeAnchor.y
                let delta = abs(dx) > abs(dy) ? dx : dy
                next.height = max(0.02, resizeStart + Double(delta / bounds.height))
            case .none:
                return
            }
            queueWrite(.logo(next), model: model)

        case .media:
            let nextRect: CGRect
            switch drag {
            case .move:
                let w = current.rect.width
                let h = current.rect.height
                var x = point.x - grab.x
                var y = point.y - grab.y
                guideX = nil
                guideY = nil
                if magnet {
                    (x, guideX) = snap(x, size: w, span: bounds.width)
                    (y, guideY) = snap(y, size: h, span: bounds.height)
                }
                x = min(max(0, x), max(0, bounds.width - w))
                y = min(max(0, y), max(0, bounds.height - h))
                nextRect = CGRect(
                    x: x / bounds.width,
                    y: y / bounds.height,
                    width: w / bounds.width,
                    height: h / bounds.height
                )
            case .resize:
                let dx = point.x - resizeAnchor.x
                let dy = point.y - resizeAnchor.y
                let maxW = max(bounds.width * 0.08, bounds.width - resizeRect.minX)
                let maxH = max(bounds.height * 0.08, bounds.height - resizeRect.minY)
                if current.fitMode == .fit {
                    let aspect = max(0.15, current.aspectRatio)
                    let sx = (resizeRect.width + dx) / max(resizeRect.width, 1)
                    let sy = (resizeRect.height + dy) / max(resizeRect.height, 1)
                    let scale = max(0.08, abs(dx) >= abs(dy) ? sx : sy)
                    var newW = max(bounds.width * 0.08, resizeRect.width * scale)
                    var newH = newW / aspect
                    if newW > maxW {
                        newW = maxW
                        newH = newW / aspect
                    }
                    if newH > maxH {
                        newH = maxH
                        newW = newH * aspect
                    }
                    nextRect = CGRect(
                        x: resizeRect.minX / bounds.width,
                        y: resizeRect.minY / bounds.height,
                        width: newW / bounds.width,
                        height: newH / bounds.height
                    )
                } else {
                    let newW = min(max(bounds.width * 0.08, resizeRect.width + dx), maxW)
                    let newH = min(max(bounds.height * 0.08, resizeRect.height + dy), maxH)
                    nextRect = CGRect(
                        x: resizeRect.minX / bounds.width,
                        y: resizeRect.minY / bounds.height,
                        width: newW / bounds.width,
                        height: newH / bounds.height
                    )
                }
            case .none:
                return
            }
            queueWrite(.media(nextRect), model: model)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let model {
            flushWrite(model)
            if let before, let after = hits().first(where: { $0.mark == mark })?.payload {
                registerUndo(mark: mark, from: before, to: after)
            }
        }
        before = nil
        drag = .none
        guideX = nil
        guideY = nil
        let point = convert(event.locationInWindow, from: nil)
        if let found = hit(at: point) {
            (knobZone(found.rect).contains(point) ? resizeCursor : NSCursor.openHand).set()
        } else {
            NSCursor.arrow.set()
        }
        needsDisplay = true
    }

    // MARK: Teclado

    override func keyDown(with event: NSEvent) {
        guard let model, model.editingGraphics else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 { // Esc
            selected = nil
            model.editingGraphics = false
            needsDisplay = true
            return
        }
        guard let target = selected, let current = hits().first(where: { $0.mark == target }) else {
            super.keyDown(with: event)
            return
        }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        switch event.keyCode {
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = step
        case 126: dy = -step
        default:
            super.keyDown(with: event)
            return
        }
        let x = min(max(0, current.rect.minX + dx), max(0, bounds.width - current.rect.width))
        let y = min(max(0, current.rect.minY + dy), max(0, bounds.height - current.rect.height))
        let nextPayload: DragPayload
        switch current.payload {
        case .logo(var next):
            next.x = Double(x / bounds.width)
            next.y = Double(y / bounds.height)
            nextPayload = .logo(next)
        case .media:
            let nextRect = CGRect(
                x: x / bounds.width,
                y: y / bounds.height,
                width: current.rect.width / bounds.width,
                height: current.rect.height / bounds.height
            )
            nextPayload = .media(nextRect)
        }
        mark = target
        write(nextPayload, mark: target, model: model)
        if let after = hits().first(where: { $0.mark == target })?.payload {
            registerUndo(mark: target, from: current.payload, to: after)
        }
        needsDisplay = true
    }

    // MARK: Escritura

    /// Un arrastre manda decenas de eventos por segundo. Con 30 escrituras por segundo basta para ver
    /// el elemento moverse en el video, y la app no se redibuja entera en cada evento.
    private func queueWrite(_ payload: DragPayload, model: StudioModel) {
        pending = payload
        if CFAbsoluteTimeGetCurrent() - lastWrite >= 1.0 / 30.0 {
            flushWrite(model)
        }
    }

    private func flushWrite(_ model: StudioModel) {
        guard let pending else { return }
        self.pending = nil
        lastWrite = CFAbsoluteTimeGetCurrent()
        write(pending, mark: mark, model: model)
    }

    private func write(_ payload: DragPayload, mark: Mark, model: StudioModel) {
        switch (mark, payload) {
        case (.logo, .logo(let placement)):
            model.writeLogoPlacement(placement)
        case (.hashtag, .logo(let placement)):
            model.writeHashtagPlacement(placement)
        case (.badge, .logo(let placement)):
            model.writeLiveBadgePlacement(placement)
        case (.media(let id), .media(let rect)):
            model.writeMediaRect(id, rect: rect)
        default:
            break
        }
    }

    private func registerUndo(mark: Mark, from old: DragPayload, to new: DragPayload) {
        guard old != new, let undo = window?.undoManager else { return }
        undo.registerUndo(withTarget: self) { view in
            guard let model = view.model else { return }
            view.write(old, mark: mark, model: model)
            view.selected = mark
            view.needsDisplay = true
            view.registerUndo(mark: mark, from: new, to: old)
        }
        undo.setActionName("Mover \(label(mark).lowercased())")
    }

    /// Imán al margen seguro y al centro. Devuelve la posición corregida y dónde dibujar la guía.
    private func snap(_ origin: CGFloat, size: CGFloat, span: CGFloat) -> (CGFloat, CGFloat?) {
        let margin = span * safeMargin
        let options: [(edge: CGFloat, target: CGFloat)] = [
            (origin + size / 2, span / 2),
            (origin, margin),
            (origin + size, span - margin),
        ]
        for option in options where abs(option.edge - option.target) <= snapDistance {
            return (origin + option.target - option.edge, option.target)
        }
        return (origin, nil)
    }

    // MARK: Dibujo

    override func draw(_ dirtyRect: NSRect) {
        guard let model, model.editingGraphics else { return }
        let safe = bounds.insetBy(dx: bounds.width * safeMargin, dy: bounds.height * safeMargin)
        let safePath = NSBezierPath(rect: safe)
        safePath.lineWidth = 1
        safePath.setLineDash([4, 4], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(0.22).setStroke()
        safePath.stroke()

        NSColor.systemPink.setStroke()
        if let guideX {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: guideX, y: 0))
            line.line(to: NSPoint(x: guideX, y: bounds.height))
            line.lineWidth = 1
            line.stroke()
        }
        if let guideY {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 0, y: guideY))
            line.line(to: NSPoint(x: bounds.width, y: guideY))
            line.lineWidth = 1
            line.stroke()
        }

        for item in hits() {
            let isSelected = item.mark == selected
            let isHot = item.mark == hovering || (drag != .none && item.mark == mark)
            let color = isSelected ? accent : NSColor.white
            let frame = NSBezierPath(roundedRect: item.rect, xRadius: 4, yRadius: 4)
            if isSelected || isHot {
                color.withAlphaComponent(0.10).setFill()
                frame.fill()
            }
            color.withAlphaComponent(isSelected || isHot ? 1 : 0.6).setStroke()
            frame.lineWidth = isSelected ? 2 : 1
            frame.stroke()

            let knob = resizeKnob(in: item.rect)
            let knobPath = NSBezierPath(roundedRect: knob, xRadius: 3, yRadius: 3)
            NSColor.white.setFill()
            knobPath.fill()
            color.setStroke()
            knobPath.lineWidth = 1.5
            knobPath.stroke()

            drawPill(item.label, at: NSPoint(x: item.rect.minX, y: item.rect.minY), above: true, color: isSelected ? accent : NSColor(white: 0.1, alpha: 0.85), text: isSelected ? .black : .white)
            if drag != .none && item.mark == mark {
                let text: String
                switch item.payload {
                case .logo(let p):
                    text = String(format: "x %.0f%%  ·  y %.0f%%  ·  tamaño %.0f%%", p.x * 100, p.y * 100, p.height * 100)
                case .media(let r):
                    text = String(format: "x %.0f%%  ·  y %.0f%%  ·  ancho %.0f%%", r.minX * 100, r.minY * 100, r.width * 100)
                }
                drawPill(text, at: NSPoint(x: item.rect.minX, y: item.rect.maxY + 4), above: false, color: NSColor(white: 0.1, alpha: 0.85), text: .white)
            }
        }

        let hint = selected == nil
            ? "Arrastra una imagen, video o marca · la esquina cambia el tamaño · Esc termina"
            : "Flechas ajustan (⇧ ×10) · ⌥ sin imán · ⌘Z deshace · Esc termina"
        drawPill(hint, at: NSPoint(x: 8, y: 8), above: false, color: NSColor(white: 0.05, alpha: 0.78), text: NSColor.white.withAlphaComponent(0.9))
    }

    private func drawPill(_ text: String, at origin: NSPoint, above: Bool, color: NSColor, text textColor: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: textColor,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var box = NSRect(x: origin.x, y: origin.y, width: size.width + 12, height: size.height + 4)
        if above {
            box.origin.y = origin.y - box.height - 3
            if box.minY < 0 { box.origin.y = origin.y + 3 }
        }
        box.origin.x = min(max(0, box.origin.x), max(0, bounds.width - box.width))
        box.origin.y = min(max(0, box.origin.y), max(0, bounds.height - box.height))
        color.setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: box.minX + 6, y: box.minY + 2), withAttributes: attrs)
    }

    // MARK: Geometría

    private var resizeCursor: NSCursor {
        if #available(macOS 15.0, *) {
            return NSCursor.frameResize(position: .bottomRight, directions: .all)
        }
        return NSCursor.crosshair
    }

    private func hit(at point: CGPoint) -> Hit? {
        let all = hits()
        if let selected,
           let sel = all.first(where: { $0.mark == selected }),
           knobZone(sel.rect).contains(point) {
            return sel
        }
        if let knob = all.reversed().first(where: { knobZone($0.rect).contains(point) }) {
            return knob
        }
        return all.reversed().first { $0.rect.insetBy(dx: -6, dy: -6).contains(point) }
    }

    private func hits() -> [Hit] {
        guard let model, model.editingGraphics, bounds.width > 8, bounds.height > 8 else { return [] }
        let program = CGSize(width: CGFloat(model.preset.width), height: CGFloat(model.preset.height))
        let frameAspect = program.width / max(program.height, 1)
        let config = model.cameraConfig
        let backToFront = Array(model.activeSourceOrder.reversed())
        var list: [Hit] = []
        for layer in backToFront {
            switch layer {
            case .logo:
                if StationLogo.shouldDraw(config) {
                    let placement = StationLogo.activePlacement(config, width: program.width, height: program.height)
                    let aspect = StationLogo.aspectRatio(path: config.logoPath)
                    list.append(Hit(
                        mark: .logo,
                        rect: placement.viewRect(in: bounds.size, pixelAspect: aspect),
                        payload: .logo(placement),
                        label: "LOGO",
                        aspectRatio: aspect,
                        fitMode: .fit
                    ))
                }
            case .hashtag:
                if let block = OnAirMarks.hashtagBlock(config: config, width: program.width, height: program.height),
                   let rect = viewRect(from: block.rect, program: program) {
                    list.append(Hit(
                        mark: .hashtag,
                        rect: rect,
                        payload: .logo(OnAirMarks.activeHashtag(config, width: program.width, height: program.height)),
                        label: "HASHTAG",
                        aspectRatio: max(0.1, rect.width / max(rect.height, 1)),
                        fitMode: .fit
                    ))
                }
            case .liveBadge:
                if let block = OnAirMarks.liveBadgeBlock(config: config, width: program.width, height: program.height),
                   let rect = viewRect(from: block, program: program) {
                    list.append(Hit(
                        mark: .badge,
                        rect: rect,
                        payload: .logo(OnAirMarks.activeBadge(config, width: program.width, height: program.height)),
                        label: "EN VIVO",
                        aspectRatio: max(0.1, rect.width / max(rect.height, 1)),
                        fitMode: .fit
                    ))
                }
            case .media(let id):
                if let media = config.mediaSources.first(where: { $0.id == id && $0.visible }) {
                    let norm = MediaStageLayout.resolvedRect(
                        for: media,
                        layout: config.sceneLayout,
                        bannerOn: config.showTurnoOverlay,
                        frameAspect: frameAspect,
                        hostOnRight: config.mediaBesideHostRight
                    )
                    let viewRect = CGRect(
                        x: norm.minX * bounds.width,
                        y: norm.minY * bounds.height,
                        width: norm.width * bounds.width,
                        height: norm.height * bounds.height
                    )
                    let prefix = media.kind == .video ? "VIDEO" : "IMAGEN"
                    let cleanName = media.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let pill = cleanName.isEmpty ? prefix : "\(prefix) · \(cleanName)"
                    list.append(Hit(
                        mark: .media(id),
                        rect: viewRect,
                        payload: .media(norm),
                        label: pill,
                        aspectRatio: max(0.1, CGFloat(media.aspectRatio)),
                        fitMode: media.fitMode
                    ))
                }
            case .camera, .banner, .chat, .nowPlaying:
                break
            }
        }
        return list
    }

    private func viewRect(from programRect: NSRect, program: CGSize) -> CGRect? {
        guard program.width > 1, program.height > 1 else { return nil }
        let sx = bounds.width / program.width
        let sy = bounds.height / program.height
        return CGRect(
            x: programRect.minX * sx,
            y: (program.height - programRect.maxY) * sy,
            width: programRect.width * sx,
            height: programRect.height * sy
        )
    }

    private func label(_ mark: Mark) -> String {
        switch mark {
        case .logo: return "LOGO"
        case .hashtag: return "HASHTAG"
        case .badge: return "EN VIVO"
        case .media(let id):
            if let media = model?.mediaSource(id: id) {
                return media.name.isEmpty ? (media.kind == .video ? "Video" : "Imagen") : media.name
            }
            return "MEDIO"
        }
    }

    /// Tirador de 14 pt en la esquina, siempre dentro de los bordes del monitor.
    private func resizeKnob(in rect: CGRect) -> CGRect {
        let kx = min(max(2, rect.maxX - 9), max(2, bounds.width - 16))
        let ky = min(max(2, rect.maxY - 9), max(2, bounds.height - 16))
        return CGRect(x: kx, y: ky, width: 14, height: 14)
    }

    private func knobZone(_ rect: CGRect) -> CGRect {
        resizeKnob(in: rect).insetBy(dx: -5, dy: -5)
    }
}

struct LogoEditor: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            EditGraphicsButton(model: model)
            Text("El marco no sale al aire.")
                .font(.system(size: 10))
                .foregroundStyle(FrescoColor.muted)
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Logo en esta escena", isOn: sceneVisible)
                Toggle("Hashtag", isOn: $model.cameraConfig.showHashtag)
                Toggle("EN VIVO", isOn: $model.cameraConfig.bannerShowLiveBadge)
            }
            .font(.system(size: 11, weight: .semibold))
            .toggleStyle(.switch)
            HStack(spacing: 6) {
                Button("Elegir imagen") { model.chooseLogoFile() }
                Button("Logo del Sendero") { model.useBundledLogo() }
            }
            .font(.system(size: 10, weight: .semibold))
            .buttonStyle(.bordered)
            if !model.cameraConfig.logoPath.isEmpty {
                Text((model.cameraConfig.logoPath as NSString).lastPathComponent)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(FrescoColor.muted)
                    .lineLimit(1)
            }
            Text("Tamaño")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(FrescoColor.muted)
            Slider(value: sizeBinding, in: 0.06...0.55)
            HStack(spacing: 6) {
                Button("Restablecer logo") { model.resetLogoPlacement() }
                    .help("Vuelve el logo de esta escena a su lugar")
                Button("Restablecer marcas") { model.resetMarkPlacements() }
                    .help("Vuelve el hashtag y EN VIVO a su lugar")
            }
            .font(.system(size: 10, weight: .semibold))
            .buttonStyle(.bordered)
        }
    }

    private var sceneVisible: Binding<Bool> {
        Binding(
            get: { !model.cameraConfig.logoHiddenLayouts.contains(model.cameraConfig.sceneLayout.rawValue) },
            set: { shown in
                var next = model.cameraConfig
                let key = next.sceneLayout.rawValue
                if shown {
                    next.logoHiddenLayouts.removeAll { $0 == key }
                } else if !next.logoHiddenLayouts.contains(key) {
                    next.logoHiddenLayouts.append(key)
                }
                model.cameraConfig = next
            }
        )
    }

    private var sizeBinding: Binding<Double> {
        Binding(
            get: {
                let program = CGSize(width: CGFloat(model.preset.width), height: CGFloat(model.preset.height))
                return StationLogo.activePlacement(model.cameraConfig, width: program.width, height: program.height).height
            },
            set: { newValue in
                let program = CGSize(width: CGFloat(model.preset.width), height: CGFloat(model.preset.height))
                var placement = StationLogo.activePlacement(model.cameraConfig, width: program.width, height: program.height)
                placement.height = newValue
                model.writeLogoPlacement(placement)
            }
        )
    }
}
