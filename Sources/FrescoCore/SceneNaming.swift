import Foundation

/// Nombres de escena para mostrar. El número lo da la posición (⌘1, ⌘2…), así que "Escena 11 · Solo Pantalla"
/// se muestra como "Solo Pantalla". El nombre guardado no cambia hasta que lo renombras.
public enum SceneNaming {
    public static func shortName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^escena\s*\d+\s*[·•\-–—:.|]\s*"#
        guard let range = trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else {
            return trimmed
        }
        let rest = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? trimmed : rest
    }
}

/// Mensajes de ejemplo para probar el chat y el comentario destacado sin canal conectado.
/// Se borran solos al salir al aire o al conectar el canal.
public enum DemoChat {
    public static let idPrefix = "demo-"

    public static func isDemo(_ line: ChatOverlayLine) -> Bool {
        line.id.hasPrefix(idPrefix)
    }

    public static let lines: [ChatOverlayLine] = [
        ChatOverlayLine(id: idPrefix + "1", author: "Camila R.", text: "¡Hola desde Valparaíso! Se escucha perfecto 🎸", role: .viewer),
        ChatOverlayLine(id: idPrefix + "2", author: "Don Pato", text: "¿Qué cuerdas usa la guitarra?", role: .member),
        ChatOverlayLine(id: idPrefix + "3", author: "Moderación", text: "Recuerden: buena onda en el chat 🙌", role: .moderator),
        ChatOverlayLine(id: idPrefix + "4", author: "Seba", text: "Toca una de Los Bunkers porfa", role: .superChat, superAmount: "$2.000"),
        ChatOverlayLine(id: idPrefix + "5", author: "Fran", text: "Primera vez por acá, me quedo 👀", role: .viewer),
        ChatOverlayLine(id: idPrefix + "6", author: "Nico M.", text: "Saludos a todos los que están viendo desde el trabajo jaja", role: .viewer),
    ]
}
