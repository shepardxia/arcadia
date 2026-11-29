import AppKit
import Metal
import QuartzCore

/// Renders the vertical overlay over its own base before blending the two Spaces.
@MainActor
final class LayeredBackdrop {
  struct Endpoint: Equatable {
    let theme: SpaceThemeBackdrop
    let dark: Bool
  }

  let layer = CAMetalLayer()
  private let queue: MTLCommandQueue
  private let pipeline: MTLRenderPipelineState
  private var endpoints: [Endpoint] = []
  private var underlays = SIMD4<Float>()
  private var stops: MTLBuffer?
  private var counts = SIMD4<UInt32>()
  private var fraction: Float = 0
  private var needsRender = true

  private static let resources: (MTLCommandQueue, MTLRenderPipelineState)? = {
    guard let device = MTLCreateSystemDefaultDevice(),
          let queue = device.makeCommandQueue(),
          let library = try? device.makeLibrary(source: LayeredBackdrop.source, options: nil) else { return nil }
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: "backdropVertex")
    descriptor.fragmentFunction = library.makeFunction(name: "backdropFragment")
    descriptor.colorAttachments[0].pixelFormat = .rgba16Float
    guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
    return (queue, pipeline)
  }()

  init?() {
    guard let resources = Self.resources else { return nil }
    (queue, pipeline) = resources
    layer.device = queue.device
    layer.pixelFormat = .rgba16Float
    layer.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
    layer.isOpaque = false
    layer.allowsNextDrawableTimeout = true
  }

  func update(from: Endpoint, to: Endpoint, fraction progress: Float) {
    let next = from == to ? [from] : [from, to]
    if endpoints != next {
      endpoints = next
      var data: [SIMD4<Float>] = []
      counts = .zero
      for (i, endpoint) in next.enumerated() {
        let theme = endpoint.theme
        let alpha = theme.intensity.map { 0.20 + 0.55 * min(1, max(0, $0)) } ?? 1
        underlays[2 * i] = endpoint.dark ? 0 : 1
        underlays[2 * i + 1] = theme.intensity == nil ? 0 : Float(min(alpha, 0.5) * (endpoint.dark ? 0.35 : 1))
        var overlay = Array((theme.overlay ?? []).prefix(2))
        if overlay.count == 2, overlay[0] == .init(red: 0, green: 0, blue: 0, alpha: 0) {
          overlay[0] = overlay[1]
          overlay[0].alpha = 0
        }
        for (j, ramp) in [Array(theme.base.prefix(2)), overlay].enumerated() {
          counts[2 * i + j] = UInt32(ramp.count)
          for stop in ramp {
            let rgba = SpaceGradient.RGBA(r: stop.red, g: stop.green, b: stop.blue, a: stop.alpha * alpha)
            data.append(SpaceGradient.labComponents(rgba))
          }
        }
      }
      stops = data.withUnsafeBytes { bytes in
        guard let ptr = bytes.baseAddress, !bytes.isEmpty else { return nil }
        return queue.device.makeBuffer(bytes: ptr, length: bytes.count)
      }
      needsRender = true
    }
    if fraction != progress {
      fraction = progress
      needsRender = true
    }
  }

  /// Keep the Core Animation backdrop visible until a drawable is available.
  func draw(size: CGSize, scale: CGFloat, verticalLimit: Float = 1) -> Bool {
    guard size.width > 0, size.height > 0, stops != nil, counts.x > 0 else { return false }
    let pixels = CGSize(width: ceil(size.width * scale), height: ceil(size.height * scale))
    if layer.drawableSize != pixels {
      layer.drawableSize = pixels
      needsRender = true
    }
    guard needsRender else { return true }
    guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer(),
          encode(to: drawable.texture, buffer: buffer, size: size, verticalLimit: verticalLimit) else { return false }
    buffer.present(drawable)
    buffer.commit()
    needsRender = false
    return true
  }

  func encode(to texture: MTLTexture, buffer: MTLCommandBuffer, size: CGSize, verticalLimit: Float = 1) -> Bool {
    guard let stops, counts.x > 0, size.width > 0, size.height > 0 else { return false }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store
    guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
    var parameters = SIMD4(Float(Self.horizontalWeight(size)), fraction, verticalLimit, 0)
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBuffer(stops, offset: 0, index: 0)
    encoder.setFragmentBytes(&counts, length: MemoryLayout.size(ofValue: counts), index: 1)
    encoder.setFragmentBytes(&parameters, length: MemoryLayout.size(ofValue: parameters), index: 2)
    encoder.setFragmentBytes(&underlays, length: MemoryLayout.size(ofValue: underlays), index: 3)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    return true
  }

  static func horizontalWeight(_ size: CGSize) -> CGFloat {
    guard size.width > 0, size.height > 0 else { return 0.5 }
    let r = size.width / size.height
    let dx = min(1, r), dy = min(1, 1 / r)
    return min(1, max(0, 0.5 + 0.5 * (dx - dy) / (dx * dx + dy * dy)))
  }

  private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 position [[position]]; float2 uv; };
    vertex Vertex backdropVertex(uint id [[vertex_id]]) {
      float2 uv = float2((id << 1) & 2, id & 2);
      return {float4(uv * float2(2, -2) + float2(-1, 1), 0, 1), uv};
    }
    float4 ramp(const device float4 *colors, uint count, float t) {
      float index = saturate(t) * (count - 1);
      uint lo = uint(index);
      float4 v = mix(colors[lo], colors[min(lo + 1, count - 1)], fract(index));
      float3 roots = float3(dot(v.xyz, float3(1, .3963377774, .2158037573)),
                            dot(v.xyz, float3(1, -.1055613458, -.0638541728)),
                            dot(v.xyz, float3(1, -.0894841775, -1.2914855480)));
      float3 lms = roots * roots * roots;
      return float4(dot(lms, float3(4.0767416621, -3.3077115913, .2309699292)),
                    dot(lms, float3(-1.2684380046, 2.6097574011, -.3413193965)),
                    dot(lms, float3(-.0041960863, -.7034186147, 1.7076147010)), v.a);
    }
    float4 background(const device float4 *colors, uint2 counts, float2 uv, float2 underlay) {
      float4 base = ramp(colors, counts.x, counts.x == 2 ? uv.x * (4.0f/3.0f) : uv.x);
      if (counts.y > 0) {
        float4 over = ramp(colors + counts.x, counts.y, uv.y);
        float remainder = base.a * (1 - over.a);
        float alpha = over.a + remainder;
        base = float4(alpha > 0 ? (over.rgb * over.a + base.rgb * remainder) / alpha : float3(0), alpha);
      }
      float3 c = abs(base.rgb);
      base.rgb = sign(base.rgb) * select(1.055f * pow(c, float3(1.0f/2.4f)) - .055f,
                                        c * 12.92f, c <= .0031308f);
      float rest = underlay.y * (1 - base.a);
      float alpha = base.a + rest;
      return float4(base.rgb * base.a + underlay.x * rest, alpha);
    }
    fragment float4 backdropFragment(Vertex v [[stage_in]], const device float4 *colors [[buffer(0)]],
                                     constant uint4 &counts [[buffer(1)]], constant float4 &p [[buffer(2)]],
                                     constant float4 &underlays [[buffer(3)]]) {
      float y = min(v.uv.y, p.z);
      float2 uv = float2(mix(y, v.uv.x, p.x), y);
      float4 a = background(colors, counts.xy, uv, underlays.xy);
      if (counts.z > 0 && p.y > 0) {
        float4 b = background(colors + counts.x + counts.y, counts.zw, uv, underlays.zw);
        a = mix(a, b, p.y);
      }
      return a;
    }
    """
}
