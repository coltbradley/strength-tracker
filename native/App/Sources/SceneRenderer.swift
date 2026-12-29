// Draws the 3D view of a run, on the screen or into a film's pictures. What is
// drawn is decided in StrengthPresentation (Terrain/); the shaders are written
// in native/shaders/scene.wgsl and shipped as Metal's own source, compiled the
// first time they are needed.

import CoreGraphics
import CoreText
import Foundation
import Metal
import StrengthPresentation

enum SceneFailure: Error { case noMetal, noShaders, noMemory, stopped }

/// What every scene shares: the graphics chip, the compiled shaders, the grain.
/// Nothing in it changes once it is made, but for the pictures of a summer's day,
/// which have the lock: any thread may use it.
final class SceneShop: @unchecked Sendable {
    static let solid = MTLPixelFormat.rgba16Float, near = MTLPixelFormat.rg16Float, depth = MTLPixelFormat.depth32Float
    static let shown = MTLPixelFormat.bgra8Unorm_srgb
    /// Clear of the slot the shaders read the uniforms from.
    static let vertices = 20

    private static let lock = NSLock()
    private static var made: SceneShop?

    /// Compiles the shaders the first time, so never on the main thread.
    static func open() throws -> SceneShop {
        lock.lock()
        defer { lock.unlock() }
        if let made { return made }
        let shop = try SceneShop()
        made = shop
        return shop
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let grain: MTLTexture
    let held: MTLSamplerState
    let tiled: MTLSamplerState
    let writes: MTLDepthStencilState
    let reads: MTLDepthStencilState
    let ignores: MTLDepthStencilState
    /// Only what something nearer hides.
    let hidden: MTLDepthStencilState
    /// The clouds of a summer's day and the crowns of its trees, for every map.
    /// Drawn when they are first asked for.
    private var drawnOnce: (clouds: MTLTexture, crowns: MTLTexture)?
    private let pipelines: [String: MTLRenderPipelineState]

    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw SceneFailure.noMetal }
        guard let file = Bundle.main.url(forResource: "scene", withExtension: "metal", subdirectory: "Shaders") else { throw SceneFailure.noShaders }
        let library = try device.makeLibrary(source: String(contentsOf: file, encoding: .utf8), options: nil)
        self.device = device
        self.queue = queue

        let n = SceneGround.grainSide, shape = MTLTextureDescriptor()
        shape.textureType = .type3D
        shape.pixelFormat = .rg8Unorm
        shape.width = n
        shape.height = n
        shape.depth = n
        shape.usage = .shaderRead
        guard let grain = device.makeTexture(descriptor: shape) else { throw SceneFailure.noMemory }
        SceneGround.grain().withUnsafeBytes { bytes in
            grain.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: bytes.baseAddress!,
                          bytesPerRow: n * 2, bytesPerImage: n * n * 2)
        }
        self.grain = grain

        func sampler(_ edge: MTLSamplerAddressMode) throws -> MTLSamplerState {
            let d = MTLSamplerDescriptor()
            d.minFilter = .linear
            d.magFilter = .linear
            d.mipFilter = .linear
            d.maxAnisotropy = edge == .clampToEdge ? 8 : 1
            d.sAddressMode = edge
            d.tAddressMode = edge
            d.rAddressMode = edge
            guard let s = device.makeSamplerState(descriptor: d) else { throw SceneFailure.noMemory }
            return s
        }
        held = try sampler(.clampToEdge)
        tiled = try sampler(.repeat)

        func depth(_ compare: MTLCompareFunction, _ writes: Bool) throws -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare
            d.isDepthWriteEnabled = writes
            guard let s = device.makeDepthStencilState(descriptor: d) else { throw SceneFailure.noMemory }
            return s
        }
        writes = try depth(.lessEqual, true)
        reads = try depth(.lessEqual, false)
        ignores = try depth(.always, false)
        hidden = try depth(.greater, false)

        /// `floats` is how many numbers each of a corner's parts has.
        func pipeline(_ vertex: String, _ fragment: String, _ floats: [Int] = [], each: MTLVertexStepFunction = .perVertex, solid: Bool = false,
                      far: Bool = true, over: Bool = false, cover: Bool = false, to formats: [MTLPixelFormat] = [SceneShop.solid]) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            guard let v = library.makeFunction(name: vertex), let f = library.makeFunction(name: fragment) else { throw SceneFailure.noShaders }
            d.vertexFunction = v
            d.fragmentFunction = f
            if !floats.isEmpty {
                let layout = MTLVertexDescriptor(), kinds: [MTLVertexFormat] = [.float, .float2, .float3, .float4]
                var at = 0
                for (i, count) in floats.enumerated() {
                    layout.attributes[i].format = kinds[count - 1]
                    layout.attributes[i].offset = at
                    layout.attributes[i].bufferIndex = SceneShop.vertices
                    at += count * 4
                }
                layout.layouts[SceneShop.vertices].stride = at
                layout.layouts[SceneShop.vertices].stepFunction = each
                d.vertexDescriptor = layout
            }
            let formats = solid ? [SceneShop.solid, SceneShop.near] : formats
            for (i, format) in formats.enumerated() {
                let c: MTLRenderPipelineColorAttachmentDescriptor = d.colorAttachments[i]
                c.pixelFormat = format
                c.isBlendingEnabled = !cover && (solid || over)
                c.sourceRGBBlendFactor = .sourceAlpha
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.sourceAlphaBlendFactor = .one
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                if i == 1, !far { c.writeMask = [] }
            }
            if solid {
                d.rasterSampleCount = 4
                // Edges as samples of a pixel: many see-through things need no order.
                d.isAlphaToCoverageEnabled = cover
                d.depthAttachmentPixelFormat = SceneShop.depth
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        let strip = [4, 4], band = [4, 4, 4, 4]
        pipelines = [
            "bake": try pipeline("whole_v", "bake_f", to: [.rgba8Unorm_srgb, .rg8Unorm]),
            // Paper keeps the height of the ground beside its colour.
            "cut": try pipeline("whole_v", "bake_f", to: [.rgba8Unorm_srgb, .rg16Unorm]),
            "plantFoot": try pipeline("plant_foot_v", "foot_f", strip, each: .perInstance, over: true, to: [.r8Unorm]),
            "blockFoot": try pipeline("block_foot_v", "foot_f", [4], over: true, to: [.r8Unorm]),
            "solidFoot": try pipeline("lift_foot_v", "foot_f", [3, 3, 3], over: true, to: [.r8Unorm]),
            "sky": try pipeline("whole_v", "sky_f", solid: true),
            "ground": try pipeline("ground_v", "ground_f", [3], solid: true),
            "tree": try pipeline("tree_v", "tree_f", strip, each: .perInstance, solid: true),
            "lift": try pipeline("lift_v", "lift_f", [3, 3, 3], solid: true),
            "trailEdge": try pipeline("trail_edge_v", "trail_edge_f", strip, solid: true),
            "trail": try pipeline("trail_v", "trail_f", strip, solid: true),
            "street": try pipeline("street_v", "street_f", strip, solid: true),
            // The cut sides of a model, made from their number alone.
            "side": try pipeline("side_v", "side_f", solid: true),
            "block": try pipeline("block_v", "block_f", [4], solid: true),
            "touch": try pipeline("touch_v", "touch_f", strip, solid: true),
            "letter": try pipeline("letter_v", "letter_f", [4, 2], solid: true),
            // Seen through a hill the line is no nearer than the hill is.
            "lineEdge": try pipeline("line_edge_v", "line_edge_f", band, solid: true),
            "line": try pipeline("line_v", "line_f", band, solid: true),
            "sign": try pipeline("sign_v", "sign_f", band, solid: true),
            "spark": try pipeline("spark_v", "spark_f", solid: true),
            // A painting: the ground's own picture in strokes, then the strokes and
            // the run on it.
            "coat": try pipeline("whole_v", "coat_f", to: [.rgba8Unorm_srgb, .rgba8Unorm]),
            "thin": try pipeline("whole_v", "thin_f", to: [.rgba8Unorm_srgb]),
            "daub": try pipeline("daub_v", "daub_f", over: true, to: [.rgba8Unorm_srgb]),
            "dab": try pipeline("dab_v", "dab_f", [4], each: .perInstance, solid: true),
            "leaf": try pipeline("leaf_v", "leaf_f", strip, each: .perInstance, solid: true, cover: true),
            "hut": try pipeline("hut_v", "block_f", [4], solid: true),
            "wipe": try pipeline("wipe_v", "wipe_f", band, solid: true),
            "pull": try pipeline("pull_v", "pull_f", band, solid: true),
            "ghost": try pipeline("ghost_v", "ghost_f", band, solid: true, far: false),
            // A summer's day: its clouds, its trees and its ground are pictures.
            "clouds": try pipeline("whole_v", "clouds_f", to: [.rgba8Unorm]),
            "crowns": try pipeline("whole_v", "crowns_f", to: [.rgba8Unorm]),
            "survey": try pipeline("whole_v", "survey_f", to: [.rgba8Unorm, .rgba8Unorm]),
            "field": try pipeline("whole_v", "field_f", to: [.rgba8Unorm_srgb]),
            "crownFoot": try pipeline("crown_foot_v", "crown_foot_f", strip, each: .perInstance, solid: true),
            "daySky": try pipeline("whole_v", "day_sky_f", solid: true),
            "dayGround": try pipeline("ground_v", "day_ground_f", [3], solid: true),
            "daySide": try pipeline("side_v", "day_side_f", solid: true),
            "crown": try pipeline("crown_v", "crown_f", strip, each: .perInstance, solid: true, cover: true),
            "cottage": try pipeline("block_v", "cottage_f", [4], solid: true),
            "dayLift": try pipeline("lift_v", "day_lift_f", [3, 3, 3], solid: true),
            "ribbonEdge": try pipeline("ribbon_edge_v", "line_edge_f", band, solid: true),
            "ribbon": try pipeline("ribbon_v", "ribbon_f", band, solid: true),
            "dashes": try pipeline("ribbon_v", "dashes_f", band, solid: true),
            "daySign": try pipeline("sign_v", "day_sign_f", band, solid: true),
            "dayPrint": try pipeline("whole_v", "day_print_f", to: [SceneShop.shown]),
            "air": try pipeline("whole_v", "air_f"),
            "soft": try pipeline("whole_v", "soft_f"),
            "rays": try pipeline("whole_v", "rays_f"),
            "last": try pipeline("whole_v", "last_f", to: [SceneShop.shown]),
            "print": try pipeline("whole_v", "print_f", to: [SceneShop.shown]),
            "flake": try pipeline("flake_v", "flake_f", over: true, to: [SceneShop.shown]),
            "card": try pipeline("card_v", "card_f", [4, 4, 2], over: true, to: [SceneShop.shown]),
        ]
    }

    func pipeline(_ name: String) -> MTLRenderPipelineState { pipelines[name]! }

    /// What `clouds_f` and `crowns_f` draw. The first map of a summer's day draws
    /// them, the others have them.
    func summer() throws -> (clouds: MTLTexture, crowns: MTLTexture) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if let drawnOnce { return drawnOnce }
        guard let commands = queue.makeCommandBuffer() else { throw SceneFailure.noMemory }
        func picture(_ name: String, _ size: SIMD2<Int>) throws -> MTLTexture {
            let t = try texture(.rgba8Unorm, size.x, size.y, usage: [.shaderRead, .renderTarget], mips: true, storage: .private)
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = t
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { throw SceneFailure.noMemory }
            var numbers = SceneFrame.plain(width: size.x, height: size.y)
            e.setFragmentBytes(&numbers, length: numbers.count * 16, index: 0)
            e.setRenderPipelineState(pipeline(name))
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            guard let blit = commands.makeBlitCommandEncoder() else { throw SceneFailure.noMemory }
            blit.generateMipmaps(for: t)
            blit.endEncoding()
            return t
        }
        let made = (clouds: try picture("clouds", SceneFrame.cloudsSize), crowns: try picture("crowns", SceneFrame.crownsSize))
        // Refused, as when the app has just left the screen: the next map draws them again.
        commands.addCompletedHandler { [weak self] done in
            guard done.error != nil else { return }
            Self.lock.lock()
            self?.drawnOnce = nil
            Self.lock.unlock()
        }
        commands.commit()
        drawnOnce = made
        return made
    }

    func buffer<T>(_ values: [T]) throws -> MTLBuffer {
        guard !values.isEmpty else {
            guard let none = device.makeBuffer(length: 16, options: .storageModeShared) else { throw SceneFailure.noMemory }
            return none
        }
        let made = values.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        guard let made else { throw SceneFailure.noMemory }
        return made
    }

    func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int, usage: MTLTextureUsage = .shaderRead, mips: Bool = false,
                 samples: Int = 1, storage: MTLStorageMode = .shared) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mips)
        d.usage = usage
        #if os(macOS)
        // Memory both chips share is Apple silicon's; an Intel Mac keeps two copies.
        d.storageMode = storage == .shared && !device.supportsFamily(.apple1) ? .managed : storage
        #else
        d.storageMode = storage
        #endif
        if samples > 1 {
            d.textureType = .type2DMultisample
            d.sampleCount = samples
        }
        guard let t = device.makeTexture(descriptor: d) else { throw SceneFailure.noMemory }
        return t
    }

    func picture<T>(_ values: [T], _ format: MTLPixelFormat, _ width: Int, _ height: Int, mips: Bool = false) throws -> MTLTexture {
        let t = try texture(format, width, height, usage: mips ? [.shaderRead, .renderTarget] : .shaderRead, mips: mips)
        values.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: $0.count / height) }
        return t
    }
}

/// The ground of a run in one look. The view and its film share it, so a film
/// that is started from the open view has this part already.
final class SceneBase: @unchecked Sendable {
    let scene: RunScene
    let look: SceneLook
    /// Whether streets and buildings are part of it.
    let hasCity: Bool
    fileprivate let ground: MTLBuffer
    fileprivate let triangles: MTLBuffer
    fileprivate let count: Int
    fileprivate let shade: MTLTexture
    fileprivate let open: MTLTexture
    fileprivate let cover: MTLTexture
    fileprivate let more: MTLTexture
    fileprivate let tint: MTLTexture
    fileprivate let colour: MTLTexture
    fileprivate let light: MTLTexture
    /// A painting's first coat, half as large: strokes made anew take their
    /// colour from it, not from other strokes.
    fileprivate let coat: MTLTexture?
    fileprivate let summer: (clouds: MTLTexture, crowns: MTLTexture)?

    /// `other` is the same ground in another look, or with other parts turned off.
    init(_ shop: SceneShop, _ scene: RunScene, _ look: SceneLook, off: Set<MapPart> = [], sharing other: SceneBase? = nil) throws {
        self.scene = scene
        self.look = look
        let shown = scene.dressed(for: off), model = scene.model
        hasCity = shown.hasCity
        let isSame = other?.hasCity == hasCity
        ground = try other?.ground ?? shop.buffer(model.ground.positions)
        triangles = try other?.triangles ?? shop.buffer(model.ground.triangles)
        count = model.ground.triangles.count
        // Shadows are thrown by the same sun in every look, but by other woods in another land.
        let isShaded = isSame && other?.look.sharesShade(with: look) == true
        shade = try (isShaded ? other?.shade : nil) ?? shop.picture(SceneGround.shade(model, shown.cover, look), .rgba16Float, model.columns, model.rows)
        open = try other?.open ?? shop.picture(SceneGround.open(model), .r8Unorm, model.columns, model.rows)
        cover = try other?.cover ?? shop.picture(scene.cover.pixels, .rgba8Unorm, scene.cover.columns, scene.cover.rows)
        more = try (isSame ? other?.more : nil) ?? shop.picture(shown.cover.more, .rgba8Unorm, scene.cover.columns, scene.cover.rows)
        tint = try other?.tint ?? shop.picture(scene.cover.tintPixels, .rgba8Unorm, scene.cover.tintColumns, scene.cover.tintRows)
        // The ground's colours, its rock, its grain and the sun on it are drawn
        // once, not in every picture.
        let (width, height) = Self.size(model)
        colour = try shop.texture(.rgba8Unorm_srgb, width, height, usage: [.shaderRead, .renderTarget], mips: true, storage: .private)
        light = try shop.texture(look.isPainted || look.isSummer ? .rgba8Unorm : look.isPaper ? .rg16Unorm : .rg8Unorm, width, height, usage: [.shaderRead, .renderTarget], mips: true, storage: .private)
        coat = look.isPainted ? try shop.texture(.rgba8Unorm_srgb, max(1, width / 2), max(1, height / 2), mips: true, storage: .private) : nil
        if look.isPainted {
            summer = nil
            try paint(shop, width, height)
            return
        }
        if look.isSummer {
            summer = try shop.summer()
            try survey(shop, width, height)
            return
        }
        summer = nil
        let pass = MTLRenderPassDescriptor()
        for (i, target) in [colour, light].enumerated() {
            pass.colorAttachments[i].texture = target
            pass.colorAttachments[i].loadAction = .dontCare
            pass.colorAttachments[i].storeAction = .store
        }
        guard let commands = shop.queue.makeCommandBuffer(), let e = commands.makeRenderCommandEncoder(descriptor: pass) else { throw SceneFailure.noMemory }
        let still = SceneFrame.baking(width: width, height: height)
        var numbers = still.numbers(model, look)
        e.setRenderPipelineState(shop.pipeline(look.isPaper ? "cut" : "bake"))
        e.setFragmentBytes(&numbers, length: numbers.count * 16, index: 0)
        e.setFragmentTexture(shade, index: 1)
        e.setFragmentTexture(cover, index: 3)
        e.setFragmentTexture(more, index: 11)
        e.setFragmentTexture(tint, index: 14)
        e.setFragmentTexture(open, index: 15)
        e.setFragmentSamplerState(shop.held, index: 12)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        if let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: colour)
            blit.generateMipmaps(for: light)
            blit.endEncoding()
        }
        commands.commit()
    }

    /// For a pass over the whole ground, into one level of each of these pictures.
    private func encoder(_ shop: SceneShop, _ commands: MTLCommandBuffer, _ targets: [MTLTexture], _ level: Int, _ frame: SceneFrame) throws -> MTLRenderCommandEncoder {
        let pass = MTLRenderPassDescriptor()
        for (i, target) in targets.enumerated() {
            pass.colorAttachments[i].texture = target
            pass.colorAttachments[i].level = level
            pass.colorAttachments[i].loadAction = .dontCare
            pass.colorAttachments[i].storeAction = .store
        }
        guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { throw SceneFailure.noMemory }
        var numbers = frame.numbers(scene.model, look)
        e.setVertexBytes(&numbers, length: numbers.count * 16, index: 0)
        e.setFragmentBytes(&numbers, length: numbers.count * 16, index: 0)
        for (i, texture) in [(1, shade), (2, shop.grain), (3, cover), (11, more), (14, tint), (15, open)] {
            e.setVertexTexture(texture, index: i)
            e.setFragmentTexture(texture, index: i)
        }
        for (i, sampler) in [(12, shop.held), (13, shop.tiled)] {
            e.setVertexSamplerState(sampler, index: i)
            e.setFragmentSamplerState(sampler, index: i)
        }
        return e
    }

    /// A summer's day: what grows where and how the light falls, then every level
    /// of the picture painted by itself, in washes as wide on the screen as another's.
    private func survey(_ shop: SceneShop, _ width: Int, _ height: Int) throws {
        let under = try shop.texture(.rgba8Unorm, width, height, usage: [.shaderRead, .renderTarget], mips: true, storage: .private)
        guard let commands = shop.queue.makeCommandBuffer() else { throw SceneFailure.noMemory }
        let first = try encoder(shop, commands, [under, light], 0, SceneFrame.baking(width: width, height: height))
        first.setRenderPipelineState(shop.pipeline("survey"))
        first.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        first.endEncoding()
        guard let blit = commands.makeBlitCommandEncoder() else { throw SceneFailure.noMemory }
        blit.generateMipmaps(for: under)
        blit.generateMipmaps(for: light)
        blit.endEncoding()
        for level in 0..<colour.mipmapLevelCount {
            let e = try encoder(shop, commands, [colour], level, SceneFrame.baking(width: max(1, width >> level), height: max(1, height >> level)))
            e.setFragmentTexture(under, index: 4)
            e.setFragmentTexture(light, index: 5)
            e.setRenderPipelineState(shop.pipeline("field"))
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        commands.commit()
    }

    /// A first coat, then strokes over it in every level of the picture, each as
    /// long on the screen as another's: painted once, they cost a picture nothing.
    private func paint(_ shop: SceneShop, _ width: Int, _ height: Int) throws {
        let under = try shop.texture(.rgba8Unorm_srgb, width, height, usage: [.shaderRead, .renderTarget], mips: true, storage: .private)
        guard let commands = shop.queue.makeCommandBuffer() else { throw SceneFailure.noMemory }
        func encoder(_ targets: [MTLTexture], level: Int, _ frame: SceneFrame) throws -> MTLRenderCommandEncoder {
            try self.encoder(shop, commands, targets, level, frame)
        }
        let first = try encoder([under, light], level: 0, SceneFrame.baking(width: width, height: height))
        first.setRenderPipelineState(shop.pipeline("coat"))
        first.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        first.endEncoding()
        guard let blit = commands.makeBlitCommandEncoder() else { throw SceneFailure.noMemory }
        blit.generateMipmaps(for: under)
        blit.generateMipmaps(for: light)
        if let coat {
            for level in 0..<min(coat.mipmapLevelCount, under.mipmapLevelCount - 1) {
                blit.copy(from: under, sourceSlice: 0, sourceLevel: level + 1, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                          sourceSize: MTLSize(width: max(1, coat.width >> level), height: max(1, coat.height >> level), depth: 1),
                          to: coat, destinationSlice: 0, destinationLevel: level, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            }
        }
        blit.endEncoding()
        for level in 0..<colour.mipmapLevelCount {
            let wide = max(1, width >> level), high = max(1, height >> level), count = ScenePaint.count(width: wide, height: high)
            let e = try encoder([colour], level: level, SceneFrame.painting(width: wide, height: high))
            for (i, texture) in [(4, under), (5, light)] {
                e.setVertexTexture(texture, index: i)
                e.setFragmentTexture(texture, index: i)
            }
            e.setRenderPipelineState(shop.pipeline("thin"))
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if count > 0 {
                e.setRenderPipelineState(shop.pipeline("daub"))
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: count)
            }
            e.endEncoding()
        }
        commands.commit()
    }
}

extension SceneBase {
    /// Of a picture that covers the whole ground.
    fileprivate static func size(_ model: TerrainModel) -> (width: Int, height: Int) {
        let long = 2_048, wide = model.columns >= model.rows
        return (wide ? long : long * model.columns / model.rows, wide ? long * model.rows / model.columns : long)
    }
}

/// Everything that stands and lies on the ground, on the graphics chip.
final class SceneSet: @unchecked Sendable {
    let base: SceneBase
    let dressing: SceneDressing
    let words: SceneWords
    let showsNames: Bool
    let showsContours: Bool
    let showsHills: Bool
    let showsFlakes: Bool
    fileprivate let wordsPicture: MTLTexture
    fileprivate let plants: MTLBuffer
    fileprivate let plantCount: Int
    fileprivate let plantCorners: Int
    fileprivate let trails: Shape
    fileprivate let solids: Shape?
    fileprivate let streets: Shape?
    fileprivate let blocks: Shape?
    fileprivate let touch: Shape
    /// How much light reaches the ground past the foot of all that stands on it.
    fileprivate let feet: MTLTexture

    struct Shape {
        let corners: MTLBuffer
        let triangles: MTLBuffer
        let count: Int
    }

    /// `items` are the words needed besides the names on the ground.
    init(_ shop: SceneShop, _ base: SceneBase, _ dressing: SceneDressing, items: [WordItem], off: Set<MapPart> = []) throws {
        self.base = base
        showsNames = !off.contains(.names)
        showsContours = !off.contains(.contours)
        showsHills = !off.contains(.hills)
        showsFlakes = !off.contains(.flakes)
        self.dressing = dressing
        words = SceneWords(dressing.letters + items, advance: SceneType.advance)
        wordsPicture = try SceneType.picture(words, shop)
        plants = try shop.buffer(dressing.plants)
        plantCount = dressing.plants.count / 8
        plantCorners = dressing.plantCorners
        trails = try Self.shape(shop, dressing.trails)
        solids = dressing.solids.triangles.isEmpty ? nil : try Self.shape(shop, dressing.solids)
        streets = dressing.streets.triangles.isEmpty ? nil : try Self.shape(shop, dressing.streets)
        blocks = dressing.blocks.triangles.isEmpty ? nil : try Self.shape(shop, dressing.blocks)
        touch = try Self.shape(shop, dressing.line.touch(on: base.scene.model))

        // Drawn once: the ground reads one picture more, and nothing is drawn more.
        let (width, height) = SceneBase.size(base.scene.model)
        feet = try shop.texture(.r8Unorm, width, height, usage: [.shaderRead, .renderTarget], mips: true, storage: .private)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = feet
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let commands = shop.queue.makeCommandBuffer(), let e = commands.makeRenderCommandEncoder(descriptor: pass) else { throw SceneFailure.noMemory }
        var numbers = SceneFrame.baking(width: width, height: height).numbers(base.scene.model, base.look)
        e.setVertexBytes(&numbers, length: numbers.count * 16, index: 0)
        e.setVertexTexture(base.shade, index: 1)
        e.setVertexSamplerState(shop.held, index: 12)
        // A summer's trees are as large as the camera is far: their shade is not drawn here.
        if plantCount > 0, !base.look.isSummer {
            e.setRenderPipelineState(shop.pipeline("plantFoot"))
            e.setVertexBuffer(plants, offset: 0, index: SceneShop.vertices)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: plantCount)
        }
        for (name, shape) in [("blockFoot", blocks), ("solidFoot", solids)] {
            guard let shape else { continue }
            e.setRenderPipelineState(shop.pipeline(name))
            e.setVertexBuffer(shape.corners, offset: 0, index: SceneShop.vertices)
            e.drawIndexedPrimitives(type: .triangle, indexCount: shape.count, indexType: .uint32, indexBuffer: shape.triangles, indexBufferOffset: 0)
        }
        e.endEncoding()
        if let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: feet)
            blit.endEncoding()
        }
        commands.commit()
    }

    static func shape(_ shop: SceneShop, _ s: (corners: [Float], triangles: [UInt32])) throws -> Shape {
        Shape(corners: try shop.buffer(s.corners), triangles: try shop.buffer(s.triangles), count: s.triangles.count)
    }
}

/// The pictures one frame is made in, on its way to the screen or a film.
final class SceneTargets {
    let width: Int
    let height: Int
    fileprivate let solidMany: MTLTexture
    fileprivate let nearMany: MTLTexture
    fileprivate let depth: MTLTexture
    fileprivate let solid: MTLTexture
    fileprivate let near: MTLTexture
    fileprivate let air: MTLTexture
    fileprivate let soft: MTLTexture
    fileprivate let rays: MTLTexture

    init(_ shop: SceneShop, width: Int, height: Int) throws {
        self.width = width
        self.height = height
        // Never leaves the chip's own tiles, so it costs no memory.
        #if targetEnvironment(simulator)
        let passing = MTLStorageMode.private
        #elseif os(macOS)
        let passing = shop.device.supportsFamily(.apple1) ? MTLStorageMode.memoryless : .private
        #else
        let passing = MTLStorageMode.memoryless
        #endif
        func many(_ f: MTLPixelFormat) throws -> MTLTexture { try shop.texture(f, width, height, usage: .renderTarget, samples: 4, storage: passing) }
        func one(_ f: MTLPixelFormat, _ part: Int) throws -> MTLTexture {
            try shop.texture(f, (width + part - 1) / part, (height + part - 1) / part, usage: [.renderTarget, .shaderRead], storage: .private)
        }
        solidMany = try many(SceneShop.solid)
        nearMany = try many(SceneShop.near)
        depth = try many(SceneShop.depth)
        solid = try one(SceneShop.solid, 1)
        near = try one(SceneShop.near, 1)
        air = try one(SceneShop.solid, 2)
        soft = try one(SceneShop.solid, 2)
        rays = try one(SceneShop.solid, 2)
    }
}

/// What changes from one picture to the next.
struct SceneMoment {
    var frame: SceneFrame
    var band: SceneSet.Shape
    var letters: MTLBuffer
    var letterCount: Int
    var signs: [Float]
    var cards: [Float] = []
    var hasSpark = false
}

enum SceneRenderer {
    /// Everything that is solid first, near and far; then the air over all of
    /// it, so clouds and fog lie over the line and the names too.
    static func draw(_ now: SceneMoment, _ set: SceneSet, in t: SceneTargets, to picture: MTLTexture, _ commands: MTLCommandBuffer, _ shop: SceneShop) throws {
        var numbers = now.frame.numbers(set.base.scene.model, set.base.look)
        let size = numbers.count * MemoryLayout<SIMD4<Float>>.stride

        func encoder(_ pass: MTLRenderPassDescriptor) throws -> MTLRenderCommandEncoder {
            guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { throw SceneFailure.noMemory }
            e.setVertexBytes(&numbers, length: size, index: 0)
            e.setFragmentBytes(&numbers, length: size, index: 0)
            for (i, texture) in [(1, set.base.shade), (2, shop.grain), (3, set.base.cover), (4, set.base.colour), (5, set.base.light), (6, set.wordsPicture), (11, set.base.more), (14, set.base.tint), (16, set.feet)] {
                e.setVertexTexture(texture, index: i)
                e.setFragmentTexture(texture, index: i)
            }
            for (i, sampler) in [(12, shop.held), (13, shop.tiled)] {
                e.setVertexSamplerState(sampler, index: i)
                e.setFragmentSamplerState(sampler, index: i)
            }
            return e
        }

        let pass = MTLRenderPassDescriptor()
        for (i, pair) in [(t.solidMany, t.solid), (t.nearMany, t.near)].enumerated() {
            pass.colorAttachments[i].texture = pair.0
            pass.colorAttachments[i].resolveTexture = pair.1
            pass.colorAttachments[i].loadAction = .clear
            pass.colorAttachments[i].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[i].storeAction = .multisampleResolve
        }
        pass.depthAttachment.texture = t.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        let e = try encoder(pass)
        e.setFrontFacing(.counterClockwise)

        func begin(_ name: String, _ depth: MTLDepthStencilState, cull: MTLCullMode = .none) {
            e.setRenderPipelineState(shop.pipeline(name))
            e.setDepthStencilState(depth)
            e.setCullMode(cull)
        }
        func fill(_ shape: SceneSet.Shape, times: Int = 1) {
            guard shape.count > 0 else { return }
            e.setVertexBuffer(shape.corners, offset: 0, index: SceneShop.vertices)
            e.drawIndexedPrimitives(type: .triangle, indexCount: shape.count, indexType: .uint32, indexBuffer: shape.triangles, indexBufferOffset: 0, instanceCount: times)
        }
        let isSummer = set.base.look.isSummer
        if let summer = set.base.summer {
            e.setFragmentTexture(summer.clouds, index: 17)
            e.setFragmentTexture(summer.crowns, index: 18)
        }
        begin(isSummer ? "daySky" : "sky", shop.ignores)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        begin(isSummer ? "dayGround" : "ground", shop.writes, cull: .back)
        fill(SceneSet.Shape(corners: set.base.ground, triangles: set.base.triangles, count: set.base.count))
        if set.base.look.hasSides {
            begin(isSummer ? "daySide" : "side", shop.writes)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: SceneLook.sideCorners)
        }
        if set.base.look.isPainted {
            try paint(now, set, e, shop, { begin($0, $1, cull: $2) }, { fill($0) })
        } else if isSummer {
            summer(now, set, e, shop, { begin($0, $1) }, { fill($0, times: $1) })
        } else {
            // Streets lie under all that stands; blocks hide them and each other.
            if let streets = set.streets {
                begin("street", shop.reads)
                fill(streets)
            }
            if let blocks = set.blocks {
                begin("block", shop.writes)
                fill(blocks)
            }
            if set.plantCount > 0 {
                begin("tree", shop.writes, cull: .back)
                e.setVertexBuffer(set.plants, offset: 0, index: SceneShop.vertices)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: set.plantCorners, instanceCount: set.plantCount)
            }
            if let solids = set.solids {
                begin("lift", shop.writes)
                fill(solids)
            }
            begin("trailEdge", shop.reads)
            fill(set.trails)
            begin("trail", shop.reads)
            fill(set.trails)
            begin("touch", shop.reads)
            fill(set.touch)
            if now.letterCount > 0 {
                begin("letter", shop.reads)
                e.setVertexBuffer(now.letters, offset: 0, index: SceneShop.vertices)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: now.letterCount)
            }
            begin("lineEdge", shop.reads)
            fill(now.band, times: 2)
            begin("line", shop.writes)
            fill(now.band)
        }
        if !now.signs.isEmpty {
            begin(isSummer ? "daySign" : "sign", shop.ignores)
            e.setVertexBuffer(try shop.buffer(now.signs), offset: 0, index: SceneShop.vertices)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: now.signs.count / 16)
        }
        if now.hasSpark {
            begin("spark", shop.ignores)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        e.endEncoding()

        func whole(_ name: String, to target: MTLTexture, _ reads: [(Int, MTLTexture)], then more: (MTLRenderCommandEncoder) throws -> Void = { _ in }) throws {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            let e = try encoder(pass)
            for (i, texture) in reads { e.setFragmentTexture(texture, index: i) }
            e.setRenderPipelineState(shop.pipeline(name))
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            try more(e)
            e.endEncoding()
        }
        func cards(_ e: MTLRenderCommandEncoder) throws {
            guard !now.cards.isEmpty else { return }
            e.setRenderPipelineState(shop.pipeline("card"))
            e.setVertexBuffer(try shop.buffer(now.cards), offset: 0, index: SceneShop.vertices)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: now.cards.count / 10)
        }
        // The others have no air.
        guard set.base.look.isLight else {
            try whole(isSummer ? "dayPrint" : "print", to: picture, [(7, t.solid), (8, t.near)], then: cards)
            return
        }
        try whole("air", to: t.air, [(8, t.near)])
        try whole("soft", to: t.soft, [(9, t.air)])
        try whole("rays", to: t.rays, [(8, t.near), (9, t.soft)])
        try whole("last", to: picture, [(7, t.solid), (8, t.near), (9, t.soft), (10, t.rays)]) { e in
            if now.frame.flakes, set.base.look.flakes.much > 0 {
                e.setRenderPipelineState(shop.pipeline("flake"))
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: set.base.look.flakes.count)
            }
            try cards(e)
        }
    }
}

extension SceneRenderer {
    /// A painting's own order: the run lies on the ground, and what stands before
    /// it is painted over it, only lower there.
    private static func paint(_ now: SceneMoment, _ set: SceneSet, _ e: MTLRenderCommandEncoder, _ shop: SceneShop,
                              _ begin: (String, MTLDepthStencilState, MTLCullMode) -> Void, _ fill: (SceneSet.Shape) -> Void) throws {
        let strokes = now.frame.strokes, tiles = ScenePaint.tiles(now.frame, set.base.scene.model)
        if !tiles.isEmpty, strokes > 0 {
            begin("dab", shop.reads, .none)
            e.setVertexTexture(set.base.coat, index: 4)
            e.setVertexBuffer(try shop.buffer(tiles), offset: 0, index: SceneShop.vertices)
            let coats = min(ScenePaint.coats, Int((strokes * Float(ScenePaint.coats)).rounded(.up)))
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: ScenePaint.cornersOfTile * coats, instanceCount: tiles.count / 4)
        }
        if let streets = set.streets {
            begin("street", shop.reads, .none)
            fill(streets)
        }
        for (name, shape) in [("trailEdge", set.trails), ("trail", set.trails), ("touch", set.touch)] {
            begin(name, shop.reads, .none)
            fill(shape)
        }
        // Houses before the run, so that they hide the run and its edge alike.
        if let blocks = set.blocks {
            begin("hut", shop.writes, .none)
            fill(blocks)
        }
        begin("wipe", shop.reads, .none)
        fill(now.band)
        begin("pull", shop.writes, .none)
        fill(now.band)
        if set.blocks != nil {
            begin("ghost", shop.hidden, .none)
            fill(now.band)
        }
        if set.plantCount > 0 {
            begin("tree", shop.writes, .back)
            e.setVertexBuffer(set.plants, offset: 0, index: SceneShop.vertices)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: set.plantCorners, instanceCount: set.plantCount)
            begin("leaf", shop.writes, .none)
            e.setVertexBuffer(set.plants, offset: 0, index: SceneShop.vertices)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: ScenePaint.cornersOfLeaves(strokes), instanceCount: set.plantCount)
        }
        if let solids = set.solids {
            begin("lift", shop.writes, .none)
            fill(solids)
        }
        if now.letterCount > 0 {
            begin("letter", shop.reads, .none)
            e.setVertexBuffer(now.letters, offset: 0, index: SceneShop.vertices)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: now.letterCount)
        }
    }
}

extension SceneRenderer {
    /// A summer's day: the run lies where it is, and where something stands before
    /// it there are quiet dashes over that.
    private static func summer(_ now: SceneMoment, _ set: SceneSet, _ e: MTLRenderCommandEncoder, _ shop: SceneShop,
                               _ begin: (String, MTLDepthStencilState) -> Void, _ fill: (SceneSet.Shape, Int) -> Void) {
        if let streets = set.streets {
            begin("street", shop.reads)
            fill(streets, 1)
        }
        for (name, shape) in [("trailEdge", set.trails), ("trail", set.trails), ("touch", set.touch)] {
            begin(name, shop.reads)
            fill(shape, 1)
        }
        func trees(_ name: String, _ depth: MTLDepthStencilState) {
            guard set.plantCount > 0 else { return }
            begin(name, depth)
            e.setVertexBuffer(set.plants, offset: 0, index: SceneShop.vertices)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: set.plantCount)
        }
        trees("crownFoot", shop.reads)
        for (name, shape) in [("cottage", set.blocks), ("dayLift", set.solids)] {
            guard let shape else { continue }
            begin(name, shop.writes)
            fill(shape, 1)
        }
        trees("crown", shop.writes)
        // Before the run itself, which covers those of its own far side.
        begin("dashes", shop.hidden)
        fill(now.band, 1)
        if now.letterCount > 0 {
            begin("letter", shop.reads)
            e.setVertexBuffer(now.letters, offset: 0, index: SceneShop.vertices)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: now.letterCount)
        }
        begin("ribbonEdge", shop.reads)
        fill(now.band, 2)
        begin("ribbon", shop.writes)
        fill(now.band, 1)
    }
}

/// The app's own type, drawn once into the picture the scene's words are read from.
enum SceneType {
    private static func font(_ item: WordItem) -> CTFont {
        let axis = 0x7767_6874 // 'wght'
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontNameAttribute: "Chivo-Medium",
            kCTFontVariationAttribute: [axis: item.weight],
        ] as [CFString: Any] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, CGFloat(item.size), nil)
    }

    private static func line(_ item: WordItem) -> CTLine {
        let text = NSAttributedString(string: item.text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(item)])
        return CTLineCreateWithAttributedString(text)
    }

    static func advance(_ item: WordItem) -> Float { Float(CTLineGetTypographicBounds(line(item), nil, nil, nil)) }

    /// Letters as shapes, so their dark edge is drawn from the very same ones.
    static func path(_ item: WordItem, at origin: CGPoint) -> CGPath {
        let out = CGMutablePath()
        guard let runs = CTLineGetGlyphRuns(line(item)) as? [CTRun] else { return out }
        for run in runs {
            let count = CTRunGetGlyphCount(run), attributes = CTRunGetAttributes(run) as NSDictionary
            guard count > 0, let used = attributes[kCTFontAttributeName as String] else { continue }
            let font = used as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &places)
            for (glyph, place) in zip(glyphs, places) {
                guard let shape = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
                // The picture's rows run down, a letter's points up.
                out.addPath(shape, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: origin.x + place.x, ty: origin.y - place.y))
            }
        }
        return out
    }

    /// Two bytes a pixel: the letters, and the dark behind them.
    fileprivate static func picture(_ words: SceneWords, _ shop: SceneShop) throws -> MTLTexture {
        let width = SceneWords.width, height = words.height
        func drawn(_ draw: (CGContext, WordItem, SceneWords.Place, CGPath) -> Void) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * height)
            try bytes.withUnsafeMutableBytes { raw in
                guard let c = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw SceneFailure.noMemory }
                c.translateBy(x: 0, y: CGFloat(height))
                c.scaleBy(x: 1, y: -1)
                c.setFillColor(gray: 1, alpha: 1)
                c.setStrokeColor(gray: 1, alpha: 1)
                c.setLineJoin(.round)
                for (item, place) in words.places {
                    c.saveGState()
                    c.clip(to: CGRect(x: CGFloat(place.x), y: CGFloat(place.y), width: CGFloat(place.width), height: CGFloat(place.height)))
                    draw(c, item, place, path(item, at: CGPoint(x: CGFloat(place.x + item.pad), y: CGFloat(place.y + item.baseline))))
                    c.restoreGState()
                }
            }
            return bytes
        }
        let letters = try drawn { c, _, _, path in
            c.addPath(path)
            c.fillPath()
        }
        let dark = try drawn { c, item, place, path in
            if item.plate {
                let box = CGRect(x: CGFloat(place.x) + 2, y: CGFloat(place.y) + 2, width: CGFloat(place.width) - 4, height: CGFloat(place.height) - 4)
                let round = min(box.width, box.height) / 2
                c.addPath(CGPath(roundedRect: box, cornerWidth: round, cornerHeight: round, transform: nil))
                c.fillPath()
                return
            }
            if item.soft { c.setShadow(offset: .zero, blur: CGFloat(item.edge) * 1.5, color: CGColor(gray: 1, alpha: 1)) }
            c.setLineWidth(CGFloat(item.edge) * (item.soft ? 1 : 2))
            for _ in 0..<(item.soft ? 2 : 1) {
                c.addPath(path)
                c.strokePath()
            }
        }
        var both = [UInt8](repeating: 0, count: width * height * 2)
        for i in letters.indices {
            both[i * 2] = letters[i]
            both[i * 2 + 1] = dark[i]
        }
        let texture = try shop.picture(both, .rg8Unorm, width, height, mips: true)
        if let commands = shop.queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            commands.commit()
        }
        return texture
    }
}
