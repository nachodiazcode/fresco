import CoreVideo
import FrescoCore
import Metal
import MetalKit
import SwiftUI

/// El hilo de captura solo deja el último buffer. Metal lo dibuja a 30 Hz, sin CGImage.
final class PreviewSink: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?
    var mirror = false

    func store(_ buffer: CVPixelBuffer) {
        lock.lock()
        self.buffer = buffer
        lock.unlock()
    }

    /// El último cuadro que se vio en el monitor.
    func latest() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }
}

private let previewShader = """
#include <metal_stdlib>
using namespace metal;

struct Vtx {
    float4 position [[position]];
    float2 uv;
};

vertex Vtx fresco_vertex(uint id [[vertex_id]], constant uint *mirror [[buffer(0)]]) {
    const float2 pos[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    float2 uv[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    if (mirror[0] != 0) {
        uv[0].x = 1.0;
        uv[1].x = 0.0;
        uv[2].x = 1.0;
        uv[3].x = 0.0;
    }
    Vtx out;
    out.position = float4(pos[id], 0.0, 1.0);
    out.uv = uv[id];
    return out;
}

fragment float4 fresco_fragment(
    Vtx in [[stage_in]],
    texture2d<float> yTex [[texture(0)]],
    texture2d<float> uvTex [[texture(1)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float y = (yTex.sample(s, in.uv).r - 0.062745) * 1.164384;
    float2 uv = uvTex.sample(s, in.uv).rg - float2(0.501961);
    float r = y + 1.792741 * uv.y;
    float g = y - 0.213249 * uv.x - 0.532909 * uv.y;
    float b = y + 2.112402 * uv.x;
    return float4(saturate(float3(r, g, b)), 1.0);
}
"""

struct PreviewView: NSViewRepresentable {
    var sink: PreviewSink

    func makeCoordinator() -> Coordinator {
        Coordinator(sink: sink)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 16.0 / 255, green: 40.0 / 255, blue: 72.0 / 255, alpha: 1)
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 30
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.delegate = context.coordinator
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {}

    final class Coordinator: NSObject, MTKViewDelegate {
        let sink: PreviewSink
        private var queue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var cache: CVMetalTextureCache?
        private var mirrorFlag: MTLBuffer?
        private var ready = false
        private var drawCount: UInt = 0

        init(sink: PreviewSink) {
            self.sink = sink
        }

        func attach(_ view: MTKView) {
            guard let device = view.device else { return }
            queue = device.makeCommandQueue()
            mirrorFlag = device.makeBuffer(length: MemoryLayout<UInt32>.size, options: .storageModeShared)
            var cacheOut: CVMetalTextureCache?
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cacheOut)
            cache = cacheOut
            do {
                let library = try device.makeLibrary(source: previewShader, options: nil)
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: "fresco_vertex")
                descriptor.fragmentFunction = library.makeFunction(name: "fresco_fragment")
                descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
                pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
                ready = pipeline != nil
            } catch {
                ready = false
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable,
                  let pass = view.currentRenderPassDescriptor,
                  let queue,
                  let command = queue.makeCommandBuffer() else { return }
            guard ready, let pipeline, let cache, let mirrorFlag else {
                encodeClear(command: command, pass: pass, drawable: drawable)
                return
            }
            let pair = held()
            guard let buffer = pair.0 else {
                encodeClear(command: command, pass: pass, drawable: drawable)
                return
            }
            guard let y = texture(cache, buffer, plane: 0, format: .r8Unorm),
                  let uv = texture(cache, buffer, plane: 1, format: .rg8Unorm),
                  let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
                encodeClear(command: command, pass: pass, drawable: drawable)
                return
            }
            mirrorFlag.contents().bindMemory(to: UInt32.self, capacity: 1).pointee = pair.1 ? 1 : 0
            // Nunca se estira: si el espacio no es de la forma del cuadro, se centra con bordes.
            let fit = AspectFit.rect(
                content: CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)),
                in: view.drawableSize
            )
            encoder.setViewport(MTLViewport(originX: fit.minX, originY: fit.minY, width: fit.width, height: fit.height, znear: 0, zfar: 1))
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(mirrorFlag, offset: 0, index: 0)
            encoder.setFragmentTexture(y, index: 0)
            encoder.setFragmentTexture(uv, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
            command.present(drawable)
            command.commit()
            drawCount &+= 1
            if drawCount % 60 == 0 {
                CVMetalTextureCacheFlush(cache, 0)
            }
        }

        private func held() -> (CVPixelBuffer?, Bool) {
            sink.lockLatest()
        }

        private func texture(_ cache: CVMetalTextureCache, _ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> MTLTexture? {
            let width = CVPixelBufferGetWidthOfPlane(buffer, plane)
            let height = CVPixelBufferGetHeightOfPlane(buffer, plane)
            var image: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault,
                cache,
                buffer,
                nil,
                format,
                width,
                height,
                plane,
                &image
            )
            guard status == kCVReturnSuccess, let image else { return nil }
            return CVMetalTextureGetTexture(image)
        }

        private func encodeClear(command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable) {
            guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.endEncoding()
            command.present(drawable)
            command.commit()
        }
    }
}

extension PreviewSink {
    fileprivate func lockLatest() -> (CVPixelBuffer?, Bool) {
        lock.lock()
        let buffer = self.buffer
        let mirror = self.mirror
        lock.unlock()
        return (buffer, mirror)
    }
}
