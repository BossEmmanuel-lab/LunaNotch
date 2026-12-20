import AppKit
import Metal
import MetalKit
import SwiftUI

/// Native Apple Silicon Metal fragment shader replicating Apple Music's animated lyrics background:
/// 3 overlapping, domain-warped, counter-rotating silk-ribbon layers sampled from the pre-blurred
/// album art texture with smooth 1.0s crossfades between tracks.
struct AppleMusicMetalBackdrop: NSViewRepresentable {
    let image: NSImage?
    let trackID: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = MTLCreateSystemDefaultDevice()
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.framebufferOnly = true
        mtkView.preferredFramesPerSecond = 20
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
        mtkView.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        mtkView.layer?.isOpaque = false

        context.coordinator.setup(mtkView: mtkView)
        context.coordinator.observeDisplaySleep(for: mtkView)
        context.coordinator.updateTexture(image: image, trackID: trackID)
        mtkView.delegate = context.coordinator
        return mtkView
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.updateTexture(image: image, trackID: trackID)
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        private var device: MTLDevice?
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private var samplerState: MTLSamplerState?

        private var currentTexture: MTLTexture?
        private var previousTexture: MTLTexture?
        private var fallbackTexture: MTLTexture?

        private var lastTrackID: String = ""
        private var transitionStart: CFTimeInterval = 0
        private var startTime: CFTimeInterval = CACurrentMediaTime()
        private weak var attachedView: MTKView?

        deinit {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
        }

        func observeDisplaySleep(for view: MTKView) {
            attachedView = view
            let nc = NSWorkspace.shared.notificationCenter
            nc.removeObserver(self)
            nc.addObserver(
                self,
                selector: #selector(handleScreensDidSleep),
                name: NSWorkspace.screensDidSleepNotification,
                object: nil
            )
            nc.addObserver(
                self,
                selector: #selector(handleScreensDidWake),
                name: NSWorkspace.screensDidWakeNotification,
                object: nil
            )
        }

        @objc private func handleScreensDidSleep() {
            attachedView?.isPaused = true
        }

        @objc private func handleScreensDidWake() {
            attachedView?.isPaused = false
        }

        private struct Uniforms {
            var time: Float
            var blend: Float
            var aspect: Float
            var hasArt: Float
        }

        private static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct VertexOut {
            float4 position [[position]];
            float2 uv;
        };

        struct Uniforms {
            float time;
            float blend;
            float aspect;
            float hasArt;
        };

        vertex VertexOut ambient_vertex(uint vid [[vertex_id]]) {
            float2 pos[3] = {
                float2(-1.0, -1.0),
                float2( 3.0, -1.0),
                float2(-1.0,  3.0)
            };
            VertexOut out;
            out.position = float4(pos[vid], 0.0, 1.0);
            out.uv = pos[vid] * 0.5 + 0.5;
            return out;
        }

        float2 rot2d(float2 p, float a) {
            float c = cos(a);
            float s = sin(a);
            return float2(p.x * c - p.y * s, p.x * s + p.y * c);
        }

        // Smooth 2-octave curl-like domain warp that bends straight artwork edges into
        // Apple Music's signature sweeping silk ribbons, crescents, and smoke folds.
        float2 fluidWarp(float2 p, float t) {
            float2 q = float2(
                sin(p.y * 2.1 + t * 0.34) + cos(p.x * 1.7 - t * 0.26),
                cos(p.x * 2.0 + t * 0.29) - sin(p.y * 1.8 + t * 0.31)
            );
            float2 r = float2(
                sin((p.y + q.y * 0.35) * 3.1 - t * 0.22),
                cos((p.x + q.x * 0.35) * 2.9 + t * 0.25)
            );
            return p + q * 0.16 + r * 0.08;
        }

        float3 softLight(float3 base, float3 blend) {
            return mix(
                2.0 * base * blend + base * base * (1.0 - 2.0 * blend),
                sqrt(max(base, float3(0.0001))) * (2.0 * blend - 1.0) + 2.0 * base * (1.0 - blend),
                step(0.5, blend)
            );
        }

        float3 sampleAppleMusicFluid(texture2d<float> tex, sampler s, float2 uv, float t, float aspect) {
            // Aspect-corrected centered coordinates
            float2 p = uv - 0.5;
            p.x *= aspect;

            // Layer 1: Broad slowly rotating base wash with silk-fold domain warp
            float2 p1 = rot2d(p * 0.72, t * 0.075);
            p1 = fluidWarp(p1, t * 0.85);
            float2 uv1 = clamp(p1 * 0.68 + 0.5, 0.02, 0.98);
            float3 col1 = tex.sample(s, uv1).rgb;

            // Layer 2: Counter-rotating anisotropic ribbon layer (creates independent gliding dark/light streaks)
            float2 p2 = rot2d(p * float2(0.88, 0.58), -t * 0.105 + 1.1);
            p2 = fluidWarp(p2 + float2(0.18, -0.14), t * 1.05 + 2.3);
            float2 uv2 = clamp(p2 * 0.64 + 0.5, 0.02, 0.98);
            float3 col2 = tex.sample(s, uv2).rgb;

            // Layer 3: Deep swirling shadow/highlight lobe layer
            float2 p3 = rot2d(p * 0.58, t * 0.055 - 2.0);
            p3 = fluidWarp(p3 + float2(-0.15, 0.20), -t * 0.75 + 4.1);
            float2 uv3 = clamp(p3 * 0.70 + 0.5, 0.02, 0.98);
            float3 col3 = tex.sample(s, uv3).rgb;

            // Smooth multi-layer tonal blending preserving dark ribbons & glowing clouds
            float3 mixed = mix(col1, col2, 0.46);
            mixed = mix(mixed, softLight(mixed, col3), 0.52);

            // Apple Music contrast S-curve + rich saturation
            float luma = dot(mixed, float3(0.2126, 0.7152, 0.0722));
            mixed = mix(float3(luma), mixed, 1.24);
            mixed = clamp((mixed - 0.5) * 1.18 + 0.5, 0.0, 1.0);

            // Restrained moody brightness cap so pure white lyrics always pop
            mixed *= 0.76;

            return mixed;
        }

        fragment float4 ambient_fragment(
            VertexOut in [[stage_in]],
            constant Uniforms &u [[buffer(0)]],
            texture2d<float> currTex [[texture(0)]],
            texture2d<float> prevTex [[texture(1)]],
            sampler samp [[sampler(0)]]
        ) {
            float3 color;
            if (u.hasArt > 0.5) {
                float3 curr = sampleAppleMusicFluid(currTex, samp, in.uv, u.time, u.aspect);
                if (u.blend < 0.999) {
                    float3 prev = sampleAppleMusicFluid(prevTex, samp, in.uv, u.time, u.aspect);
                    color = mix(prev, curr, smoothstep(0.0, 1.0, u.blend));
                } else {
                    color = curr;
                }
            } else {
                // Calm obsidian-indigo fluid ambience when idle
                float2 p = in.uv - 0.5;
                p.x *= u.aspect;
                float2 w = fluidWarp(p, u.time * 0.6);
                float g = 0.5 + 0.5 * sin(w.x * 2.5 + w.y * 2.0);
                color = mix(float3(0.03, 0.035, 0.06), float3(0.11, 0.13, 0.22), g * 0.75);
            }

            // Gentle edge vignette + top/bottom legibility gradient
            float2 d = in.uv - 0.5;
            float vig = 1.0 - dot(d, d) * 0.58;
            color *= clamp(vig, 0.55, 1.0);
            color *= mix(0.84, 1.0, smoothstep(0.0, 0.25, in.uv.y) * smoothstep(1.0, 0.72, in.uv.y));

            return float4(color, 1.0);
        }
        """

        func setup(mtkView: MTKView) {
            guard let device = mtkView.device else { return }
            self.device = device
            self.commandQueue = device.makeCommandQueue()

            do {
                let library = try device.makeLibrary(source: Self.shaderSource, options: nil)
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = library.makeFunction(name: "ambient_vertex")
                desc.fragmentFunction = library.makeFunction(name: "ambient_fragment")
                desc.colorAttachments[0].pixelFormat = mtkView.colorPixelFormat
                self.pipelineState = try device.makeRenderPipelineState(descriptor: desc)
            } catch {
                fputs("LunaNotch Metal shader compile error: \(error)\n", stderr)
            }

            let sampDesc = MTLSamplerDescriptor()
            sampDesc.minFilter = .linear
            sampDesc.magFilter = .linear
            sampDesc.sAddressMode = .mirrorRepeat
            sampDesc.tAddressMode = .mirrorRepeat
            self.samplerState = device.makeSamplerState(descriptor: sampDesc)

            // 1x1 dark fallback texture
            let texDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
            if let fallback = device.makeTexture(descriptor: texDesc) {
                var pixel: [UInt8] = [10, 11, 18, 255]
                fallback.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
                self.fallbackTexture = fallback
            }
        }

        func updateTexture(image: NSImage?, trackID: String) {
            guard let device else { return }
            guard let image else {
                if currentTexture != nil {
                    previousTexture = currentTexture
                    currentTexture = nil
                    lastTrackID = ""
                }
                return
            }

            let key = "\(trackID)_\(ObjectIdentifier(image).hashValue)"
            guard key != lastTrackID else { return }
            lastTrackID = key

            guard let newTex = makeTexture(from: image, device: device) else { return }
            previousTexture = currentTexture ?? newTex
            currentTexture = newTex
            transitionStart = CACurrentMediaTime()
        }

        private func makeTexture(from image: NSImage, device: MTLDevice) -> MTLTexture? {
            guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            let width = cgImage.width
            let height = cgImage.height
            guard width > 0, height > 0 else { return nil }

            let bytesPerRow = width * 4
            var rawData = [UInt8](repeating: 0, count: height * bytesPerRow)
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            guard let ctx = CGContext(
                data: &rawData,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return nil }

            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: desc) else { return nil }
            texture.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: rawData,
                bytesPerRow: bytesPerRow
            )
            return texture
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let pipelineState,
                  let commandQueue,
                  let samplerState,
                  let renderPassDesc = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let fallback = fallbackTexture else { return }

            let now = CACurrentMediaTime()
            let elapsed = Float(now - startTime)
            let blend = min(max(Float(now - transitionStart) / 1.0, 0.0), 1.0)
            let aspect = view.drawableSize.height > 0
                ? Float(view.drawableSize.width / view.drawableSize.height)
                : 1.6

            var uniforms = Uniforms(
                time: elapsed,
                blend: blend,
                aspect: aspect,
                hasArt: currentTexture != nil ? 1.0 : 0.0
            )

            guard let cmdBuffer = commandQueue.makeCommandBuffer(),
                  let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: renderPassDesc) else { return }

            encoder.setRenderPipelineState(pipelineState)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(currentTexture ?? fallback, index: 0)
            encoder.setFragmentTexture(previousTexture ?? currentTexture ?? fallback, index: 1)
            encoder.setFragmentSamplerState(samplerState, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()

            cmdBuffer.present(drawable)
            cmdBuffer.commit()
        }
    }
}
