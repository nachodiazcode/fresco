# Fresco

App nativa de macOS para transmitir a 60 fps desde un Apple M1 sin pasar el video por el CPU. Un solo encode H.264 del media engine, y ese mismo flujo sale a YouTube, Twitch, Kick y cualquier otro RTMP que pegues.

No es un port de OBS ni de Restream. No hay escenas, navegador, chat ni un encode por destino.

## Destinos al mismo tiempo

El M1 comprime una vez. Cada destino es otra conexión RTMP que escribe los mismos tags. Tres destinos a 1080p60 (6 Mb/s de video) son unos 18 Mb/s de subida. El límite es el enlace, no el calor.

- YouTube: `rtmp://a.rtmp.youtube.com/live2` y la clave del estudio.
- Twitch: el servidor que muestre el panel. El de ahora suele ser `rtmp://ingest.global-contribute.live-video.net/app`. `rtmp://live.twitch.tv/app` sigue sirviendo si el panel lo dice.
- Kick: RTMPS, y el host es de tu cuenta. En el panel, Canal → URL y clave. No existe un ingest único. Fresco no inventa uno: si el campo queda vacío, no arranca.
- Otro: servidor y clave, o la URL completa.

La clave se guarda en este Mac, igual que en OBS.

## Imagen

La fuente por defecto es el iPhone por Continuity Camera, a tamaño del directo (1080p60 o 720p60), en NV12. No pide 4K para después achicarlo. La previa va a 30 Hz por Metal, sobre el mismo buffer. El encode sigue a 60.

Está pensado para un iPhone 15 Pro Max con cable directo al Mac. Un hub se calienta y se queda con parte de la señal. El nombre del teléfono lo pone el sistema: la interfaz no lo tiene escrito.

La cámara del Mac y una capturadora externa siguen en la lista. Una sola fuente a la vez: pantalla o cámara, no las dos compuestas.

Center Stage se apaga mientras el directo está prendido. Luz de estudio y retrato se controlan desde el Centro de Control; si están prendidos, Fresco avisa y no los puede cortar.

El audio del Mac usa ScreenCaptureKit y pide permiso de Grabación de pantalla aunque la imagen sea el iPhone.

## Qué no hace

Navegador embebido, escenas, transiciones, plugins, chat, Desk View, AV1, HEVC, un encode por destino, ni pantalla y cámara al mismo tiempo.

## Compilar

Hace falta Command Line Tools, no Xcode completo.

```sh
cd fresco
swift run FrescoCheck
swift build -c release
.build/release/Fresco --self-check
scripts/empaquetar.sh
open Fresco.app
```

`FrescoCheck` revisa AMF, chunks, FLV, el parser de destinos y la elección de formato. En esta máquina solo están las Command Line Tools, así que no hay XCTest.

`--self-check` mide solo el encoder, dos segundos, sin permiso de pantalla y sin red. El número de CPU que imprime es de esa corrida. No lo copies de este archivo.

Los permisos de cámara y de captura se los pide el `.app`. El binario suelto de `.build` no los recibe bien.

## Máquina

Apple M1, 8 GB. El encoder tiene que ser de hardware. Si el sistema no lo ofrece, Fresco se detiene: el reemplazo por software es lo que calienta esta máquina.
