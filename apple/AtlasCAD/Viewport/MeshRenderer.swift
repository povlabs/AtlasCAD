import CoreGraphics
import Foundation
import Metal
import simd

enum RenderError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let what): return "The 3D view could not start: \(what)."
        }
    }
}

// Layouts match Shaders.metal.
private struct SurfaceVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var face: UInt32
}

private struct EdgeSegment {
    var start: SIMD3<Float>
    var end: SIMD3<Float>
}

private struct SceneUniforms {
    var clipFromModel: simd_float4x4
    var viewFromModel: simd_float4x4
    var viewport: SIMD2<Float>
    var edgeWidth: Float
    var edgeBias: Float
    var highlighted: UInt32
}

/// Vertical gradient behind the part, in linear colours because the render
/// target is sRGB.
struct ViewportBackground {
    fileprivate let top: SIMD4<Float>
    fileprivate let bottom: SIMD4<Float>

    static let light = ViewportBackground(top: linear(0xd9dce2), bottom: linear(0xfefefe))
    static let dark = ViewportBackground(top: linear(0x27323f), bottom: linear(0x4d5967))

    private static func linear(_ hex: UInt32) -> SIMD4<Float> {
        func channel(_ shift: UInt32) -> Float {
            let value = Float((hex >> shift) & 0xff) / 255
            return value <= 0.04045 ? value / 12.92 : powf((value + 0.055) / 1.055, 2.4)
        }
        return SIMD4(channel(16), channel(8), channel(0), 1)
    }
}

/// Pipelines and draw calls, independent of any view so tests can render
/// offscreen.
final class MeshRenderer {
    /// Immutable GPU copy of one snapshot. Command buffers retain what they use,
    /// so replacing it during a frame is safe.
    struct Scene {
        let center: SIMD3<Double>
        fileprivate let vertices: MTLBuffer
        fileprivate let indices: MTLBuffer
        fileprivate let indexCount: Int
        fileprivate let edges: MTLBuffer?
        fileprivate let edgeCount: Int
    }

    static let colorFormat = MTLPixelFormat.bgra8Unorm_srgb
    static let depthFormat = MTLPixelFormat.depth32Float
    /// Linear value of a light drafting grey.
    static let background = MTLClearColor(red: 0.82, green: 0.85, blue: 0.88, alpha: 1)

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let backdrop: MTLRenderPipelineState
    private let surface: MTLRenderPipelineState
    private let edge: MTLRenderPipelineState
    private let backdropDepth: MTLDepthStencilState
    private let surfaceDepth: MTLDepthStencilState
    private let edgeDepth: MTLDepthStencilState

    init(sampleCount: Int) throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RenderError.unavailable("Metal is not available")
        }
        guard let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else {
            throw RenderError.unavailable("shaders are missing")
        }

        func pipeline(_ name: String) throws -> MTLRenderPipelineState {
            guard let vertex = library.makeFunction(name: name + "Vertex"),
                  let fragment = library.makeFunction(name: name + "Fragment") else {
                throw RenderError.unavailable("shader \(name) is missing")
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = name
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.rasterSampleCount = sampleCount
            descriptor.colorAttachments[0].pixelFormat = MeshRenderer.colorFormat
            descriptor.depthAttachmentPixelFormat = MeshRenderer.depthFormat
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        func depthState(_ compare: MTLCompareFunction, writes: Bool) throws -> MTLDepthStencilState {
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.depthCompareFunction = compare
            descriptor.isDepthWriteEnabled = writes
            guard let state = device.makeDepthStencilState(descriptor: descriptor) else {
                throw RenderError.unavailable("depth testing is not available")
            }
            return state
        }

        self.device = device
        self.queue = queue
        backdrop = try pipeline("backdrop")
        surface = try pipeline("surface")
        edge = try pipeline("edge")
        backdropDepth = try depthState(.always, writes: false)
        surfaceDepth = try depthState(.less, writes: true)
        edgeDepth = try depthState(.lessEqual, writes: false)
    }

    /// Copies a snapshot to the GPU. Coordinates are centred in double precision
    /// before narrowing to float.
    func makeScene(_ mesh: MeshSnapshot) throws -> Scene {
        let center = mesh.center
        var vertices = zip(mesh.positions, mesh.normals).map {
            SurfaceVertex(position: SIMD3<Float>($0 - center), normal: $1, face: 0)
        }
        // Vertices belong to one face only.
        for (corner, vertex) in mesh.indices.enumerated() {
            vertices[Int(vertex)].face = mesh.faceIDs[corner / 3]
        }
        let edges = mesh.featureEdges().map {
            EdgeSegment(start: SIMD3<Float>($0.start - center), end: SIMD3<Float>($0.end - center))
        }
        return Scene(center: center,
                     vertices: try buffer(vertices, "vertices"),
                     indices: try buffer(mesh.indices, "indices"),
                     indexCount: mesh.indices.count,
                     edges: edges.isEmpty ? nil : try buffer(edges, "edges"),
                     edgeCount: edges.count)
    }

    /// Fills the target. Call it before `draw`, in the same encoder.
    func drawBackground(_ background: ViewportBackground, into encoder: MTLRenderCommandEncoder) {
        let colors = [background.top, background.bottom]
        encoder.setRenderPipelineState(backdrop)
        encoder.setDepthStencilState(backdropDepth)
        encoder.setCullMode(.none)
        encoder.setFragmentBytes(colors, length: colors.count * MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// `viewport` is the render target size in pixels.
    func draw(_ scene: Scene, camera: OrbitCamera, viewport: CGSize, edgeWidth: Double,
              highlighted: UInt32 = 0, into encoder: MTLRenderCommandEncoder) {
        guard var clip = camera.clipFromModel(viewport: viewport),
              let extent = camera.halfExtent(viewport) else { return }
        clip.columns.3 = clip * SIMD4(scene.center - camera.target, 1)

        // Edge quads extend sideways over sloping faces. Pull them forward by a
        // few line widths of depth so those faces do not swallow them.
        let millimetresPerPixel = 2 * extent.y / Double(viewport.height)
        let bias = max(2 * edgeWidth * millimetresPerPixel / camera.depthSpan, 1e-5)
        let rotation = camera.rotation
        var uniforms = SceneUniforms(
            clipFromModel: simd_float4x4(
                SIMD4<Float>(clip.columns.0), SIMD4<Float>(clip.columns.1),
                SIMD4<Float>(clip.columns.2), SIMD4<Float>(clip.columns.3)),
            viewFromModel: simd_float4x4(
                SIMD4<Float>(SIMD3<Float>(rotation.columns.0), 0),
                SIMD4<Float>(SIMD3<Float>(rotation.columns.1), 0),
                SIMD4<Float>(SIMD3<Float>(rotation.columns.2), 0),
                SIMD4<Float>(0, 0, 0, 1)),
            viewport: SIMD2(Float(viewport.width), Float(viewport.height)),
            edgeWidth: Float(edgeWidth),
            edgeBias: Float(bias),
            highlighted: highlighted)

        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.setFrontFacing(.counterClockwise)

        encoder.setRenderPipelineState(surface)
        encoder.setDepthStencilState(surfaceDepth)
        encoder.setCullMode(.back)
        encoder.setVertexBuffer(scene.vertices, offset: 0, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: scene.indexCount,
                                      indexType: .uint32, indexBuffer: scene.indices,
                                      indexBufferOffset: 0)

        guard let edges = scene.edges else { return }
        encoder.setRenderPipelineState(edge)
        encoder.setDepthStencilState(edgeDepth)
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(edges, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                               instanceCount: scene.edgeCount)
    }

    private func buffer<Element>(_ values: [Element], _ label: String) throws -> MTLBuffer {
        let copy = values.withUnsafeBytes { bytes in
            bytes.baseAddress.flatMap {
                device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared)
            }
        }
        guard let buffer = copy else {
            throw RenderError.unavailable("not enough graphics memory")
        }
        buffer.label = label
        return buffer
    }
}
