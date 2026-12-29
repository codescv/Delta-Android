// Copyright 2026 Google LLC

import Metal
import MetalKit
import QuartzCore
import SwiftUI
import UIKit

final class MetalFrameRenderer: NSObject, MTKViewDelegate {
  private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 position [[position]]; float2 uv; };
    struct Uniforms { float2 texSize; float2 outSize; int mode; int pad; };

    vertex VOut lr_vertex(uint vid [[vertex_id]]) {
      const float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
      VOut o;
      o.position = float4(corners[vid], 0, 1);
      o.uv = float2((corners[vid].x + 1) * 0.5, 1 - (corners[vid].y + 1) * 0.5);
      return o;
    }

    fragment float4 lr_fragment(VOut in [[stage_in]],
                                texture2d<float> tex [[texture(0)]],
                                constant Uniforms& u [[buffer(0)]]) {
      constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
      float2 uv = in.uv;
      if (u.mode == 3) {
        return float4(tex.sample(linearSampler, uv).rgb, 1);
      }
      float2 texel = uv * u.texSize;
      float2 scale = max(floor(u.outSize / u.texSize), float2(1.0));
      float2 base = floor(texel);
      float2 centerDist = fract(texel) - 0.5;
      float2 region = 0.5 - 0.5 / scale;
      float2 f = (centerDist - clamp(centerDist, -region, region)) * scale + 0.5;
      float3 color = tex.sample(linearSampler, (base + f) / u.texSize).rgb;
      float2 cell = fract(texel);
      if (u.mode == 1) {
        float gx = smoothstep(0.0, 0.14, cell.x) * smoothstep(1.0, 0.86, cell.x);
        float gy = smoothstep(0.0, 0.14, cell.y) * smoothstep(1.0, 0.86, cell.y);
        color *= mix(0.62, 1.0, gx * gy);
        float sub = cell.x * 3.0;
        float3 mask = sub < 1.0 ? float3(1.0, 0.78, 0.78)
                    : (sub < 2.0 ? float3(0.78, 1.0, 0.78) : float3(0.78, 0.78, 1.0));
        color *= mix(float3(1.0), mask, 0.45) * 1.12;
      } else if (u.mode == 2) {
        float d = cell.y - 0.5;
        float scan = exp(-d * d * 10.0);
        color *= mix(0.45, 1.15, scan);
        int column = int(in.position.x) % 3;
        float3 mask = column == 0 ? float3(1.0, 0.82, 0.82)
                    : (column == 1 ? float3(0.82, 1.0, 0.82) : float3(0.82, 0.82, 1.0));
        color *= mask * 1.08;
      }
      return float4(saturate(color), 1);
    }
    """

  struct Uniforms {
    var texSize: SIMD2<Float>
    var outSize: SIMD2<Float>
    var mode: Int32
    var pad: Int32 = 0
  }

  let device: MTLDevice
  private let queue: MTLCommandQueue
  private let pipeline: MTLRenderPipelineState
  private var texture: MTLTexture?
  private var staging: UnsafeMutableRawPointer?
  private var stagingCapacity = 0
  private var lastSerial: UInt64 = .max
  private var frameSize = (width: 0, height: 0)

  var core: LREmulatorCore?
  var filter: VideoFilter = .sharpPixels

  init?(view: MTKView) {
    guard let device = view.device ?? MTLCreateSystemDefaultDevice(),
      let queue = device.makeCommandQueue(),
      let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
      let vertex = library.makeFunction(name: "lr_vertex"),
      let fragment = library.makeFunction(name: "lr_fragment")
    else { return nil }
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = vertex
    descriptor.fragmentFunction = fragment
    descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
    guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else {
      return nil
    }
    self.device = device
    self.queue = queue
    self.pipeline = pipeline
    super.init()
  }

  deinit {
    staging?.deallocate()
  }

  private func uploadIfNeeded() {
    guard let core else { return }
    let serial = core.videoSerial
    guard serial != lastSerial else { return }
    let needed = max(Int(core.baseWidth), 1) * max(Int(core.baseHeight), 1) * 4
    if stagingCapacity < max(needed, 256 * 256 * 4) {
      staging?.deallocate()
      stagingCapacity = max(needed, 256 * 256 * 4) * 2
      staging = UnsafeMutableRawPointer.allocate(byteCount: stagingCapacity, alignment: 16)
    }
    guard let staging else { return }
    var width = 0
    var height = 0
    var newSerial: UInt64 = 0
    if !core.readFrame(
      into: staging, capacity: stagingCapacity, width: &width, height: &height,
      serial: &newSerial)
    {
      if core.videoSerial > 0 {
        stagingCapacity *= 2
        self.staging?.deallocate()
        self.staging = UnsafeMutableRawPointer.allocate(byteCount: stagingCapacity, alignment: 16)
      }
      return
    }
    let w = Int(width)
    let h = Int(height)
    if texture == nil || frameSize.width != w || frameSize.height != h {
      let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
      desc.usage = .shaderRead
      texture = device.makeTexture(descriptor: desc)
      frameSize = (w, h)
    }
    texture?.replace(
      region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: staging,
      bytesPerRow: w * 4)
    lastSerial = newSerial
  }

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

  func draw(in view: MTKView) {
    uploadIfNeeded()
    guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
      let buffer = queue.makeCommandBuffer()
    else { return }
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
    pass.colorAttachments[0].loadAction = .clear
    guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
    if let texture {
      var uniforms = Uniforms(
        texSize: SIMD2(Float(texture.width), Float(texture.height)),
        outSize: SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height)),
        mode: filter.shaderMode)
      encoder.setRenderPipelineState(pipeline)
      encoder.setFragmentTexture(texture, index: 0)
      encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
      encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
    encoder.endEncoding()
    buffer.present(drawable)
    buffer.commit()
  }
}

final class CGFrameView: UIView {
  var core: LREmulatorCore?
  private var link: CADisplayLink?
  private var lastSerial: UInt64 = .max

  override init(frame: CGRect) {
    super.init(frame: frame)
    layer.magnificationFilter = .nearest
    layer.minificationFilter = .nearest
    backgroundColor = .black
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    link?.invalidate()
    link = nil
    if window != nil {
      let link = CADisplayLink(target: self, selector: #selector(tick))
      link.add(to: .main, forMode: .common)
      self.link = link
    }
  }

  @objc private func tick() {
    guard let core, core.videoSerial != lastSerial else { return }
    lastSerial = core.videoSerial
    layer.contents = FrameImage.latest(from: core)
  }
}

struct GameScreenView: UIViewRepresentable {
  let core: LREmulatorCore
  let filter: VideoFilter

  final class Coordinator {
    var renderer: MetalFrameRenderer?
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> UIView {
    let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    view.colorPixelFormat = .bgra8Unorm
    view.framebufferOnly = true
    view.preferredFramesPerSecond = 60
    view.isPaused = false
    view.enableSetNeedsDisplay = false
    view.isUserInteractionEnabled = false
    view.backgroundColor = .black
    if view.device != nil, let renderer = MetalFrameRenderer(view: view) {
      renderer.core = core
      renderer.filter = filter
      view.delegate = renderer
      context.coordinator.renderer = renderer
      return view
    }
    let fallback = CGFrameView(frame: .zero)
    fallback.core = core
    fallback.isUserInteractionEnabled = false
    return fallback
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    context.coordinator.renderer?.filter = filter
    context.coordinator.renderer?.core = core
  }
}
