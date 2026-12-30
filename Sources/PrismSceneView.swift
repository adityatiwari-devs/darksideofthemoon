import Cocoa
import SceneKit

// MARK: - Native GLB Loader for pyramid_clean.glb (Dark Side of the Moon Restyle)

enum PyramidGLBLoader {
    struct LoadedScene {
        let rootNode: SCNNode
        let spectrumMaterials: [SCNMaterial] // 7 flat saturated bands (Red -> Violet)
        let whiteBeamMaterial: SCNMaterial?
        let glassNode: SCNNode?
    }

    static func load(from url: URL) -> LoadedScene? {
        guard let data = try? Data(contentsOf: url), data.count >= 28 else { return nil }
        guard String(data: data.subdata(in: 0..<4), encoding: .ascii) == "glTF" else { return nil }

        let jsonLen = Int(readUInt32(data, offset: 12))
        let jsonStart = 20
        let jsonEnd = jsonStart + jsonLen
        guard jsonEnd <= data.count else { return nil }

        guard let gltf = try? JSONSerialization.jsonObject(with: data.subdata(in: jsonStart..<jsonEnd)) as? [String: Any],
              let meshes = gltf["meshes"] as? [[String: Any]],
              let accessors = gltf["accessors"] as? [[String: Any]],
              let bufferViews = gltf["bufferViews"] as? [[String: Any]] else {
            return nil
        }

        let binHeaderStart = jsonEnd
        guard binHeaderStart + 8 <= data.count else { return nil }
        let binLen = Int(readUInt32(data, offset: binHeaderStart))
        let binStart = binHeaderStart + 8
        guard binStart + binLen <= data.count else { return nil }
        let binData = data.subdata(in: binStart..<(binStart + binLen))

        let root = SCNNode()
        var glassNode: SCNNode?

        for (meshIdx, mesh) in meshes.enumerated() {
            let meshName = (mesh["name"] as? String) ?? "mesh_\(meshIdx)"
            let lower = meshName.lowercased()

            // Keep ONLY Glass_Pyramid and Pyramid_Edges from the GLB;
            // skip Floor (replaced by curved cratered moon), Fresnel (stray vertical line),
            // and the thick/additive GLB beam ribbons (replaced below using the exact same Snell's law ray paths
            // with crisp thin white line & flat non-additive widening spectrum bands reaching the screen edge).
            guard lower.contains("glass_pyramid") || lower.contains("edges") else {
                continue
            }

            guard let primitives = mesh["primitives"] as? [[String: Any]] else { continue }

            for prim in primitives {
                guard let attrs = prim["attributes"] as? [String: Int],
                      let posAccIdx = attrs["POSITION"],
                      let (posSource, vertCount) = makeGeometrySource(semantic: .vertex, accIdx: posAccIdx, accessors: accessors, bufferViews: bufferViews, binData: binData, components: 3) else {
                    continue
                }

                var sources: [SCNGeometrySource] = [posSource]
                if let normAccIdx = attrs["NORMAL"],
                   let (normSource, _) = makeGeometrySource(semantic: .normal, accIdx: normAccIdx, accessors: accessors, bufferViews: bufferViews, binData: binData, components: 3) {
                    sources.append(normSource)
                }

                let element: SCNGeometryElement
                if let idxAccIdx = prim["indices"] as? Int,
                   let idxElem = makeIndexedElement(accIdx: idxAccIdx, accessors: accessors, bufferViews: bufferViews, binData: binData) {
                    element = idxElem
                } else {
                    let indices = (0..<UInt32(vertCount)).map { $0 }
                    let idxData = indices.withUnsafeBufferPointer { Data(buffer: $0) }
                    element = SCNGeometryElement(data: idxData, primitiveType: .triangles, primitiveCount: vertCount / 3, bytesPerIndex: 4)
                }

                let geom = SCNGeometry(sources: sources, elements: [element])
                let mat = SCNMaterial()
                mat.isDoubleSided = true

                if lower.contains("glass_pyramid") {
                    // Nearly invisible dark smoked glass: sharp faint neutral reflections, visible inner faces, NO blue fill!
                    mat.lightingModel = .physicallyBased
                    mat.diffuse.contents = NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.16, alpha: 0.10)
                    mat.metalness.contents = 0.06
                    mat.roughness.contents = 0.14
                    mat.clearCoat.contents = 0.42
                    mat.clearCoatRoughness.contents = 0.12
                    mat.fresnelExponent = 3.6
                    mat.transparencyMode = .aOne
                    mat.transparency = 0.11
                    mat.writesToDepthBuffer = false
                    geom.materials = [mat]

                    let node = SCNNode(geometry: geom)
                    node.name = meshName
                    node.renderingOrder = 4
                    root.addChildNode(node)
                    glassNode = node
                } else if lower.contains("edges") {
                    // Thin grey-white edges — NO glow, NO additive bloom!
                    mat.lightingModel = .constant
                    mat.diffuse.contents = NSColor(calibratedRed: 0.56, green: 0.57, blue: 0.59, alpha: 0.72)
                    mat.emission.contents = NSColor.black
                    mat.transparency = 0.72
                    mat.blendMode = .alpha
                    mat.writesToDepthBuffer = false
                    geom.materials = [mat]

                    let node = SCNNode(geometry: geom)
                    node.name = meshName
                    node.renderingOrder = 5
                    root.addChildNode(node)
                }
            }
        }

        // Exact Snell's law refraction & dispersion paths from prism-light.html / pyramid_clean.glb:
        // S = 4, H = 4*sqrt(3)/2 = 3.4641, NL = (-sqrt(3)/2, 0.5), NR = (sqrt(3)/2, 0.5)
        // Entry point P = (-S/2*(1 - 1.9/H), 1.9) = (-0.90305, 1.90)
        // Dense flint glass Sellmeier formula n(lambda)
        let (whiteMat, spectrumMats) = buildExactSnellPrismBeams(in: root)

        return LoadedScene(rootNode: root, spectrumMaterials: spectrumMats, whiteBeamMaterial: whiteMat, glassNode: glassNode)
    }

    // Exact Sellmeier refractive index + Snell's law ray tracer (unchanged physics from prism-light.html)
    private static func flintIndex(_ nm: Double) -> Double {
        let l = pow(nm / 1000.0, 2.0)
        let terms: [(Double, Double)] = [
            (1.62153902, 0.0122241457),
            (0.256287842, 0.0595736775),
            (1.64447552, 147.468793)
        ]
        var sum = 1.0
        for (b, c) in terms { sum += b * l / (l - c) }
        return sqrt(sum)
    }

    private static func refract2D(d: (Double, Double), n: (Double, Double), n1: Double, n2: Double) -> (Double, Double) {
        let r = n1 / n2
        let c = -(d.0 * n.0 + d.1 * n.1)
        let k = max(1.0 - r * r * (1.0 - c * c), 0.0)
        let f = r * c - sqrt(k)
        return (r * d.0 + f * n.0, r * d.1 + f * n.1)
    }

    private static func buildExactSnellPrismBeams(in root: SCNNode) -> (SCNMaterial, [SCNMaterial]) {
        let S = 4.0
        let H = S * sqrt(3.0) / 2.0
        let NL = (-sqrt(3.0) / 2.0, 0.5)
        let NR = (sqrt(3.0) / 2.0, 0.5)

        let P = (-S / 2.0 * (1.0 - 1.9 / H), 1.9)
        let incAngle = asin(flintIndex(550.0) * 0.5)
        let a = incAngle - Double.pi / 6.0
        let din = (cos(a), sin(a))

        // 1. Incoming White Beam: ONE very thin, razor-sharp crisp line extending to the far-left edge, zero bloom!
        let leftStart = (P.0 - din.0 * 14.0, P.1 - din.1 * 14.0)
        let whiteMat = SCNMaterial()
        whiteMat.lightingModel = .constant
        whiteMat.isDoubleSided = true
        whiteMat.diffuse.contents = NSColor(calibratedRed: 0.88, green: 0.89, blue: 0.91, alpha: 0.96)
        whiteMat.emission.contents = NSColor.black
        whiteMat.blendMode = .alpha
        whiteMat.writesToDepthBuffer = false

        let whiteQuad = makeQuadNode(
            p0: leftStart, p1: P,
            halfWidthStart: 0.011, halfWidthEnd: 0.011,
            z: 0.0, material: whiteMat
        )
        whiteQuad.renderingOrder = 3
        root.addChildNode(whiteQuad)

        // 2. Exact Snell's law 7 touching saturated bands (Red, Orange, Yellow, Green, Cyan, Blue, Violet)
        // Compute boundary rays for 8 wavelengths spanning 700nm (Red top) -> 390nm (Violet bottom)
        // using the exact flint-glass Sellmeier refraction + prism-light.html's dispersion offset
        // so the internal wedge and external widening fan match the iconic Dark Side proportion.
        let boundaryWavelengths: [Double] = [700, 635, 592, 550, 502, 458, 422, 390]
        let bandColors: [NSColor] = [
            NSColor(calibratedRed: 0.95, green: 0.14, blue: 0.14, alpha: 0.96), // Red
            NSColor(calibratedRed: 0.98, green: 0.48, blue: 0.08, alpha: 0.96), // Orange
            NSColor(calibratedRed: 0.98, green: 0.86, blue: 0.10, alpha: 0.96), // Yellow
            NSColor(calibratedRed: 0.14, green: 0.86, blue: 0.28, alpha: 0.96), // Green
            NSColor(calibratedRed: 0.08, green: 0.78, blue: 0.94, alpha: 0.96), // Cyan
            NSColor(calibratedRed: 0.14, green: 0.34, blue: 0.96, alpha: 0.96), // Blue
            NSColor(calibratedRed: 0.50, green: 0.14, blue: 0.92, alpha: 0.96)  // Violet
        ]

        var exitPoints: [(Double, Double)] = []
        var farPoints: [(Double, Double)] = []
        let rayLen = 16.0

        for w in boundaryWavelengths {
            let nw = flintIndex(w)
            let dIn = refract2D(d: din, n: NL, n1: 1.0, n2: nw)
            let num = (0.0 - P.0) * NR.0 + (H - P.1) * NR.1
            let den = dIn.0 * NR.0 + dIn.1 * NR.1
            let t = num / den
            let yOff = ((w - 390.0) / 310.0 - 0.5) * 0.22
            let Q = (P.0 + dIn.0 * t, P.1 + dIn.1 * t + yOff)
            let dOut = refract2D(d: dIn, n: (-NR.0, -NR.1), n1: nw, n2: 1.0)
            // Keep exact Snell's law central direction while letting the fan widen cleanly across the right edge
            let fanAngleBoost = ((w - 545.0) / 155.0) * 0.065
            let baseAngle = atan2(dOut.1, dOut.0) + fanAngleBoost
            let endPt = (Q.0 + cos(baseAngle) * rayLen, Q.1 + sin(baseAngle) * rayLen)
            exitPoints.append(Q)
            farPoints.append(endPt)
        }

        // Internal dispersion fan inside the prism (P -> exitPoints) + external widening bands (exitPoints -> farPoints)
        var spectrumMats: [SCNMaterial] = []
        for i in 0..<7 {
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.diffuse.contents = bandColors[i]
            // Subtle emission just above 0.85 bloom threshold on beats so ONLY the spectrum gets a slight soft edge
            mat.emission.contents = bandColors[i]
            mat.emission.intensity = 0.25
            mat.blendMode = .alpha
            mat.writesToDepthBuffer = false
            spectrumMats.append(mat)

            let qTop = exitPoints[i]
            let qBot = exitPoints[i + 1]
            let fTop = farPoints[i]
            let fBot = farPoints[i + 1]

            // Internal triangle from entry point P fanning to [qTop, qBot] on right face
            let innerNode = makeTriangleNode(a: P, b: qTop, c: qBot, z: 0.0, material: mat)
            innerNode.renderingOrder = 2
            root.addChildNode(innerNode)

            // External widening band quad [qTop, qBot] -> [fTop, fBot] reaching the far-right screen edge!
            let outerNode = makeFreeQuadNode(a: qTop, b: qBot, c: fBot, d: fTop, z: 0.0, material: mat)
            outerNode.renderingOrder = 3
            root.addChildNode(outerNode)
        }

        return (whiteMat, spectrumMats)
    }

    private static func makeQuadNode(
        p0: (Double, Double), p1: (Double, Double),
        halfWidthStart: Double, halfWidthEnd: Double,
        z: Float, material: SCNMaterial
    ) -> SCNNode {
        let dx = p1.0 - p0.0
        let dy = p1.1 - p0.1
        let len = max(sqrt(dx * dx + dy * dy), 1e-6)
        let nx = -dy / len
        let ny = dx / len
        let a = (p0.0 + nx * halfWidthStart, p0.1 + ny * halfWidthStart)
        let b = (p0.0 - nx * halfWidthStart, p0.1 - ny * halfWidthStart)
        let c = (p1.0 - nx * halfWidthEnd,   p1.1 - ny * halfWidthEnd)
        let d = (p1.0 + nx * halfWidthEnd,   p1.1 + ny * halfWidthEnd)
        return makeFreeQuadNode(a: a, b: b, c: c, d: d, z: z, material: material)
    }

    private static func makeTriangleNode(a: (Double, Double), b: (Double, Double), c: (Double, Double), z: Float, material: SCNMaterial) -> SCNNode {
        let verts: [SCNVector3] = [
            SCNVector3(a.0, a.1, Double(z)),
            SCNVector3(b.0, b.1, Double(z)),
            SCNVector3(c.0, c.1, Double(z))
        ]
        let src = SCNGeometrySource(vertices: verts)
        let idx: [UInt32] = [0, 1, 2]
        let elem = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        let geom = SCNGeometry(sources: [src], elements: [elem])
        geom.materials = [material]
        return SCNNode(geometry: geom)
    }

    private static func makeFreeQuadNode(a: (Double, Double), b: (Double, Double), c: (Double, Double), d: (Double, Double), z: Float, material: SCNMaterial) -> SCNNode {
        let verts: [SCNVector3] = [
            SCNVector3(a.0, a.1, Double(z)),
            SCNVector3(b.0, b.1, Double(z)),
            SCNVector3(c.0, c.1, Double(z)),
            SCNVector3(d.0, d.1, Double(z))
        ]
        let src = SCNGeometrySource(vertices: verts)
        let idx: [UInt32] = [0, 1, 2, 0, 2, 3]
        let elem = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        let geom = SCNGeometry(sources: [src], elements: [elem])
        geom.materials = [material]
        return SCNNode(geometry: geom)
    }

    private static func readUInt32(_ data: Data, offset: Int) -> UInt32 {
        data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
    }

    private static func makeGeometrySource(
        semantic: SCNGeometrySource.Semantic,
        accIdx: Int,
        accessors: [[String: Any]],
        bufferViews: [[String: Any]],
        binData: Data,
        components: Int
    ) -> (SCNGeometrySource, Int)? {
        guard accIdx < accessors.count else { return nil }
        let acc = accessors[accIdx]
        guard let bvIdx = acc["bufferView"] as? Int, bvIdx < bufferViews.count,
              let count = acc["count"] as? Int else { return nil }
        let bv = bufferViews[bvIdx]

        let bvOffset = bv["byteOffset"] as? Int ?? 0
        let accOffset = acc["byteOffset"] as? Int ?? 0
        let stride = bv["byteStride"] as? Int ?? (components * 4)
        let byteLen = count * stride
        let start = bvOffset + accOffset
        guard start + byteLen <= binData.count else { return nil }

        let sub = binData.subdata(in: start..<(start + byteLen))
        let src = SCNGeometrySource(
            data: sub, semantic: semantic, vectorCount: count,
            usesFloatComponents: true, componentsPerVector: components,
            bytesPerComponent: 4, dataOffset: 0, dataStride: stride
        )
        return (src, count)
    }

    private static func makeIndexedElement(
        accIdx: Int,
        accessors: [[String: Any]],
        bufferViews: [[String: Any]],
        binData: Data
    ) -> SCNGeometryElement? {
        guard accIdx < accessors.count else { return nil }
        let acc = accessors[accIdx]
        guard let bvIdx = acc["bufferView"] as? Int, bvIdx < bufferViews.count,
              let count = acc["count"] as? Int,
              let compType = acc["componentType"] as? Int else { return nil }
        let bv = bufferViews[bvIdx]

        let bytesPerIdx = (compType == 5125) ? 4 : 2
        let bvOffset = bv["byteOffset"] as? Int ?? 0
        let accOffset = acc["byteOffset"] as? Int ?? 0
        let byteLen = count * bytesPerIdx
        let start = bvOffset + accOffset
        guard start + byteLen <= binData.count else { return nil }

        let sub = binData.subdata(in: start..<(start + byteLen))
        return SCNGeometryElement(data: sub, primitiveType: .triangles, primitiveCount: count / 3, bytesPerIndex: bytesPerIdx)
    }
}

// MARK: - Separate Unbloomed 2D Song Info & Lyric Overlay (Zero Glow, Strictly Inside visibleFrame!)

final class SongInfoOverlayView: NSView {
    private let pillView = NSView()
    private let pillLabel = NSTextField(labelWithString: "")
    private let lyricLabel = NSTextField(wrappingLabelWithString: "")
    private var visibleInsets: NSEdgeInsets = NSEdgeInsets(top: 32, left: 20, bottom: 84, right: 20)
    private var lastLyric: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // Clean, crisp, unbloomed Spotify/Apple Music pill at bottom (above Dock)
        pillView.wantsLayer = true
        pillView.layer?.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.07, alpha: 0.72).cgColor
        pillView.layer?.cornerRadius = 15
        pillView.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        pillView.layer?.borderWidth = 1.0
        addSubview(pillView)

        pillLabel.alignment = .center
        pillLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        pillLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        pillLabel.lineBreakMode = .byTruncatingTail
        pillLabel.maximumNumberOfLines = 1
        pillView.addSubview(pillLabel)

        // Clean, crisp, unbloomed lyric line positioned clearly above the prism apex (no glow!)
        lyricLabel.alignment = .center
        lyricLabel.font = NSFont.systemFont(ofSize: 28, weight: .semibold)
        lyricLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        lyricLabel.maximumNumberOfLines = 2
        lyricLabel.lineBreakMode = .byWordWrapping
        lyricLabel.wantsLayer = true
        addSubview(lyricLabel)

        alphaValue = 0.0
    }

    required init?(coder: NSCoder) { fatalError() }

    func setVisibleFrameInsets(_ insets: NSEdgeInsets) {
        visibleInsets = insets
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let safeW = max(bounds.width - visibleInsets.left - visibleInsets.right - 32, 200)

        // Bottom pill strictly above Dock
        pillLabel.sizeToFit()
        let pillW = min(max(pillLabel.frame.width + 40, 180), safeW)
        let pillH: CGFloat = 30
        let px = visibleInsets.left + (bounds.width - visibleInsets.left - visibleInsets.right - pillW) * 0.5
        let py = min(visibleInsets.bottom + 18, bounds.height - visibleInsets.top - pillH - 12)
        pillView.frame = NSRect(x: floor(px), y: floor(py), width: floor(pillW), height: pillH)
        pillLabel.frame = NSRect(x: 18, y: 5, width: pillView.bounds.width - 36, height: 20)

        // Top lyric line strictly below Menu Bar and well clear of the prism apex
        let lyricW = min(safeW, 920)
        let lx = visibleInsets.left + (bounds.width - visibleInsets.left - visibleInsets.right - lyricW) * 0.5
        let ly = bounds.height - visibleInsets.top - 96
        lyricLabel.frame = NSRect(x: floor(lx), y: floor(ly), width: floor(lyricW), height: 76)
    }

    func update(text: String, visible: Bool) {
        if !visible || text.isEmpty {
            if alphaValue > 0.01 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.4
                    self.animator().alphaValue = 0.0
                }
            }
            return
        }

        if pillLabel.stringValue != text {
            pillLabel.stringValue = text
            needsLayout = true
        }
        if alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                self.animator().alphaValue = 1.0
            }
        }
    }

    func updateLyric(_ line: String, visible: Bool) {
        if !visible || line.isEmpty {
            lyricLabel.stringValue = ""
            lastLyric = ""
            return
        }
        if line != lastLyric {
            lastLyric = line
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.35
            lyricLabel.layer?.add(fade, forKey: "lyricCrossfade")
            lyricLabel.stringValue = line
        }
    }
}

// MARK: - Dark Side of the Moon 3D Glass Pyramid Scene (Curved Cratered Moon + 9s Horizon-to-Front Camera)

final class PrismSceneView: SCNView {
    var onFastLyricStrike: ((CGPoint) -> Void)?

    private var loadedScene: PyramidGLBLoader.LoadedScene?
    let cameraNode = SCNNode()
    private var lookTargetNode = SCNNode()

    private var beatEnergy: CGFloat = 0.0
    private var wavePhase: CGFloat = 0.0
    private var animTimer: Timer?

    // Camera start (prism partly behind moon horizon) -> end (front-on view matching video's last frame)
    private let camStartPos = SCNVector3(-0.35, 1.35, 11.4)
    private let camEndPos   = SCNVector3( 0.00, 1.95,  9.6)

    init(frame: NSRect, glbURL: URL) {
        super.init(frame: frame, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        wantsLayer = true
        antialiasingMode = .multisampling4X
        preferredFramesPerSecond = 60
        rendersContinuously = true
        allowsCameraControl = false
        backgroundColor = .black

        setupScene(glbURL: glbURL)
        startAnimationLoop()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupScene(glbURL: URL) {
        let scene = SCNScene()
        // Pure black space background — zero haze, zero colored blobs
        scene.background.contents = NSColor.black
        // Faint neutral studio softbox environment so the dark glass catches sharp, subtle reflections
        scene.lightingEnvironment.contents = makeNeutralGlassEnvImage()
        scene.lightingEnvironment.intensity = 0.55
        self.scene = scene

        // Very low bloom (strength ~0.2, threshold ~0.85) so ONLY the spectrum gets a slight soft edge
        let cam = SCNCamera()
        cam.fieldOfView = 35
        cam.zNear = 0.1
        cam.zFar = 150
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.exposureOffset = 0.0
        cam.bloomIntensity = 0.20
        cam.bloomThreshold = 0.85
        cam.bloomBlurRadius = 5.0

        lookTargetNode.position = SCNVector3(0.0, 1.50, 0.0)
        scene.rootNode.addChildNode(lookTargetNode)

        cameraNode.camera = cam
        cameraNode.position = camStartPos
        let lookConstraint = SCNLookAtConstraint(target: lookTargetNode)
        lookConstraint.isGimbalLockEnabled = true
        cameraNode.constraints = [lookConstraint]
        scene.rootNode.addChildNode(cameraNode)

        // Smooth 9-second ease-in-out move from partly behind the moon horizon to front-on, then HOLD final frame!
        let moveAction = SCNAction.move(to: camEndPos, duration: 9.0)
        moveAction.timingMode = .easeInEaseOut
        cameraNode.runAction(moveAction, forKey: "horizonReveal")

        if let loaded = PyramidGLBLoader.load(from: glbURL) {
            self.loadedScene = loaded
            scene.rootNode.addChildNode(loaded.rootNode)
        }

        // Curved, cratered dark-grey moon horizon filling the lower third & slightly hiding the prism base
        addCurvedMoonSurface(to: scene.rootNode)

        // Subtle neutral monochrome studio lighting (no colored blobs!)
        setupMonochromeLighting(in: scene.rootNode)
    }

    /// Jumps camera directly to the held final frame (used for side-by-side comparison with video's last frame)
    func setToFinalCameraFrame() {
        cameraNode.removeAction(forKey: "horizonReveal")
        cameraNode.position = camEndPos
        cameraNode.look(at: lookTargetNode.position)
    }

    private func makeNeutralGlassEnvImage() -> NSImage {
        let size = NSSize(width: 512, height: 256)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.black.setFill()
        NSRect(origin: .zero, size: size).fill()

        // Neutral grey-white studio reflection strips (gives sharp faint reflections on dark glass, zero blue!)
        let strips: [(NSRect, CGFloat)] = [
            (NSRect(x: 70,  y: 170, width: 85,  height: 28), 0.55),
            (NSRect(x: 210, y: 208, width: 120, height: 18), 0.72),
            (NSRect(x: 380, y: 155, width: 65,  height: 36), 0.45),
            (NSRect(x: 190, y: 25,  width: 140, height: 24), 0.35)
        ]
        for (r, lum) in strips {
            NSColor(calibratedWhite: lum, alpha: 1.0).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        }
        img.unlockFocus()
        return img
    }

    private func addCurvedMoonSurface(to root: SCNNode) {
        // Large curved moon sphere rotated 90° on X so UV poles are hidden away from the visible dome!
        let radius: CGFloat = 24.0
        let sphere = SCNSphere(radius: radius)
        sphere.segmentCount = 96

        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = NSColor(calibratedWhite: 0.08, alpha: 1.0)
        mat.roughness.contents = 0.96
        mat.metalness.contents = 0.0

        // Seamless tri-planar-free rotated-sphere lunar crater & ridge shader fading darkly into pure black
        let moonShader = """
        #pragma body
        // Use world/view-independent rotated sphere UVs (equator is at the top of the dome -> ZERO polar pinching!)
        float2 p = _surface.diffuseTexcoord * float2(34.0, 17.0);
        float craters = 0.0;
        for (int i = 0; i < 3; i++) {
            float sc = (i == 0) ? 1.0 : ((i == 1) ? 2.2 : 4.8);
            float2 g = p * sc;
            float2 cell = floor(g);
            float2 f = fract(g) - 0.5;
            float h = fract(sin(dot(cell, float2(127.1, 311.7))) * 43758.5453);
            float2 off = float2(fract(h * 17.3) - 0.5, fract(h * 43.1) - 0.5) * 0.44;
            float d = length(f - off);
            float r = 0.15 + 0.18 * fract(h * 9.7);
            float pit = smoothstep(r, r * 0.42, d) * 0.72;
            float rim = exp(-pow((d - r) * 14.0, 2.0)) * 0.30;
            craters += (rim - pit) / sc;
        }
        // Subtle organic dark lunar terrain variation
        float macro = sin(p.x * 0.55) * cos(p.y * 0.65) * 0.03;
        float shade = clamp(0.085 + craters * 0.085 + macro, 0.008, 0.20);

        // Gently light the curved horizon crest and fade the lower foreground smoothly into deep black
        float3 N = normalize(_surface.normal);
        float crest = pow(clamp(N.y, 0.0, 1.0), 2.4);
        float3 lunarCol = float3(shade) * (0.08 + 0.92 * crest);
        _output.color = float4(lunarCol, 1.0);
        """
        mat.shaderModifiers = [.fragment: moonShader]
        sphere.materials = [mat]

        let moonNode = SCNNode(geometry: sphere)
        // Rotate 90° on X so the UV pole faces -Z (completely hidden) and the smooth equator forms the visible lunar horizon!
        moonNode.eulerAngles = SCNVector3(CGFloat.pi * 0.5, 0, 0)
        // Top of moon dome rises to y = +0.26 at z = +2.4 so it cleanly hides the very bottom base of the prism
        moonNode.position = SCNVector3(0.0, -radius + 0.26, 2.4)
        moonNode.renderingOrder = 0
        root.addChildNode(moonNode)
    }

    private func setupMonochromeLighting(in root: SCNNode) {
        let amb = SCNLight()
        amb.type = .ambient
        amb.color = NSColor(calibratedWhite: 0.10, alpha: 1.0)
        amb.intensity = 50
        let ambNode = SCNNode(); ambNode.light = amb
        root.addChildNode(ambNode)

        // Subtle overhead/back rim light (zero floating white specular dot inside the pyramid!)
        let key = SCNLight()
        key.type = .directional
        key.color = NSColor(calibratedWhite: 0.80, alpha: 1.0)
        key.intensity = 95
        let keyNode = SCNNode(); keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-0.65, -0.35, 0)
        root.addChildNode(keyNode)
    }

    /// Subtle beat pulse ONLY on the 7 spectrum bands (keeps bloom very low and glass dark)
    func pulseBeams(intensity: CGFloat) {
        beatEnergy = min(max(beatEnergy + intensity * 0.65, intensity), 1.0)
        wavePhase = 0.0
    }

    private func startAnimationLoop() {
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepAnimation()
        }
    }

    private func stepAnimation() {
        let dt: CGFloat = 1.0 / 60.0
        beatEnergy = max(beatEnergy * 0.90, 0.0)
        wavePhase += dt * 7.5

        if let cam = cameraNode.camera {
            cam.bloomIntensity = 0.20 + beatEnergy * 0.18
        }

        if let loaded = loadedScene {
            for (idx, mat) in loaded.spectrumMaterials.enumerated() {
                let wave = max(0.0, 1.0 - abs(wavePhase - CGFloat(idx) * 0.35) * 0.55)
                let pulse = beatEnergy * (0.4 + 0.6 * wave)
                mat.emission.intensity = 0.22 + pulse * 0.75
            }
        }
    }

    deinit {
        animTimer?.invalidate()
    }
}
