import Cocoa
import SceneKit

// MARK: - Native GLB Loader for pyramid_clean.glb (Preserves Exact Snell's Law Refraction Geometry)

enum PyramidGLBLoader {
    struct LoadedScene {
        let rootNode: SCNNode
        let strandGroups: [[SCNMaterial]]  // [White, Red, Orange, Yellow, Green, Blue, Indigo, Violet]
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
        var namedStrands: [String: [SCNMaterial]] = [:]
        var glassNode: SCNNode?

        func beamColor(for name: String) -> NSColor {
            let n = name.lowercased()
            if n.contains("red")     { return NSColor(calibratedRed: 1.00, green: 0.05, blue: 0.05, alpha: 1.0) }
            if n.contains("orange")  { return NSColor(calibratedRed: 1.00, green: 0.30, blue: 0.02, alpha: 1.0) }
            if n.contains("yellow")  { return NSColor(calibratedRed: 1.00, green: 0.80, blue: 0.02, alpha: 1.0) }
            if n.contains("green")   { return NSColor(calibratedRed: 0.04, green: 0.96, blue: 0.14, alpha: 1.0) }
            if n.contains("blue")    { return NSColor(calibratedRed: 0.04, green: 0.36, blue: 1.00, alpha: 1.0) }
            if n.contains("indigo")  { return NSColor(calibratedRed: 0.14, green: 0.10, blue: 1.00, alpha: 1.0) }
            if n.contains("violet")  { return NSColor(calibratedRed: 0.48, green: 0.06, blue: 1.00, alpha: 1.0) }
            return NSColor(calibratedRed: 1.00, green: 0.97, blue: 0.92, alpha: 1.0)
        }

        func strandKey(for name: String) -> String {
            let n = name.lowercased()
            for k in ["red", "orange", "yellow", "green", "blue", "indigo", "violet"] {
                if n.contains(k) { return k }
            }
            return "white"
        }

        for (meshIdx, mesh) in meshes.enumerated() {
            let meshName = (mesh["name"] as? String) ?? "mesh_\(meshIdx)"
            let lower = meshName.lowercased()

            // Remove stray vertical line above the prism (Mesh 3: Fresnel_Reflection at x ≈ -0.90, y: 1.90..3.90)
            if lower.contains("fresnel") {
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
                if let uvAccIdx = attrs["TEXCOORD_0"],
                   let (uvSource, _) = makeGeometrySource(semantic: .texcoord, accIdx: uvAccIdx, accessors: accessors, bufferViews: bufferViews, binData: binData, components: 2) {
                    sources.append(uvSource)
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

                if lower.contains("floor") {
                    // Dark studio floor that fades smoothly into the black background (no hard edges or round light hotspots!)
                    mat.lightingModel = .physicallyBased
                    mat.diffuse.contents = NSColor(calibratedRed: 0.032, green: 0.038, blue: 0.052, alpha: 1.0)
                    mat.metalness.contents = 0.15
                    mat.roughness.contents = 0.72
                    mat.transparencyMode = .aOne
                    mat.writesToDepthBuffer = true

                    // Radial fade using floor UVs (0..1 across the 18x12 plane -> smooth fade to 0 before edges)
                    let floorFadeShader = """
                    float2 centered = (_surface.diffuseTexcoord - float2(0.5, 0.5)) * 2.0;
                    float dist = length(centered);
                    float fade = 1.0 - smoothstep(0.32, 0.92, dist);
                    _output.color.rgb *= fade;
                    _output.color.a = fade;
                    """
                    mat.shaderModifiers = [.fragment: floorFadeShader]
                    geom.materials = [mat]

                    let node = SCNNode(geometry: geom)
                    node.name = meshName
                    root.addChildNode(node)
                } else if lower.contains("glass_pyramid") {
                    // Crystal-clear transparent flint glass — zero emission so it NEVER blows out!
                    mat.lightingModel = .physicallyBased
                    mat.diffuse.contents = NSColor(calibratedRed: 0.55, green: 0.72, blue: 1.0, alpha: 0.14)
                    mat.metalness.contents = 0.0
                    mat.roughness.contents = 0.04
                    mat.clearCoat.contents = 0.85
                    mat.clearCoatRoughness.contents = 0.03
                    mat.fresnelExponent = 3.2
                    mat.transparencyMode = .aOne
                    mat.transparency = 0.16
                    mat.writesToDepthBuffer = false
                    geom.materials = [mat]

                    let node = SCNNode(geometry: geom)
                    node.name = meshName
                    node.renderingOrder = 1
                    root.addChildNode(node)
                    glassNode = node
                } else if lower.contains("edges") {
                    // Delicate crisp crystal pyramid edges
                    mat.lightingModel = .constant
                    mat.diffuse.contents = NSColor(calibratedRed: 0.52, green: 0.70, blue: 0.96, alpha: 0.60)
                    mat.emission.contents = NSColor(calibratedRed: 0.42, green: 0.62, blue: 0.94, alpha: 1.0)
                    mat.emission.intensity = 0.42
                    mat.transparency = 0.62
                    mat.blendMode = .add
                    mat.writesToDepthBuffer = false
                    geom.materials = [mat]

                    let node = SCNNode(geometry: geom)
                    node.name = meshName
                    node.renderingOrder = 2
                    root.addChildNode(node)
                } else {
                    // Distinct, well-separated spectrum strands (balanced additive values prevent white clipping!)
                    let isGlow = lower.contains("_glow")
                    let isWhite = lower.contains("white")
                    let col = beamColor(for: meshName)

                    mat.lightingModel = .constant
                    mat.diffuse.contents = col
                    mat.emission.contents = col
                    if isWhite {
                        mat.emission.intensity = isGlow ? 0.35 : 1.15
                        mat.transparency = isGlow ? 0.24 : 0.88
                    } else {
                        mat.emission.intensity = isGlow ? 0.32 : 1.25
                        mat.transparency = isGlow ? 0.22 : 0.88
                    }
                    mat.blendMode = .add
                    mat.writesToDepthBuffer = false
                    geom.materials = [mat]

                    let node = SCNNode(geometry: geom)
                    node.name = meshName
                    node.renderingOrder = 3
                    root.addChildNode(node)

                    let key = strandKey(for: meshName)
                    namedStrands[key, default: []].append(mat)
                }
            }
        }

        let orderedKeys = ["white", "red", "orange", "yellow", "green", "blue", "indigo", "violet"]
        let strandGroups = orderedKeys.compactMap { namedStrands[$0] }
        return LoadedScene(rootNode: root, strandGroups: strandGroups, glassNode: glassNode)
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

// MARK: - Separate Unbloomed 2D Song Info Overlay (Always Inside screen.visibleFrame!)

final class SongInfoOverlayView: NSView {
    private let pillView = NSView()
    private let label = NSTextField(labelWithString: "")
    private var visibleInsets: NSEdgeInsets = NSEdgeInsets(top: 32, left: 20, bottom: 84, right: 20)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        pillView.wantsLayer = true
        pillView.layer?.backgroundColor = NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.08, alpha: 0.58).cgColor
        pillView.layer?.cornerRadius = 14
        pillView.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        pillView.layer?.borderWidth = 1.0
        addSubview(pillView)

        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        label.textColor = NSColor.white.withAlphaComponent(0.92)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        pillView.addSubview(label)

        alphaValue = 0.0
    }

    required init?(coder: NSCoder) { fatalError() }

    func setVisibleFrameInsets(_ insets: NSEdgeInsets) {
        visibleInsets = insets
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let safeWidth = max(bounds.width - visibleInsets.left - visibleInsets.right - 32, 200)
        label.sizeToFit()
        let pillW = min(max(label.frame.width + 40, 180), safeWidth)
        let pillH: CGFloat = 32
        let x = visibleInsets.left + (bounds.width - visibleInsets.left - visibleInsets.right - pillW) * 0.5
        // Strictly above the Dock (visibleInsets.bottom) + 18pt breathing room!
        let y = min(visibleInsets.bottom + 18, bounds.height - visibleInsets.top - pillH - 12)

        pillView.frame = NSRect(x: floor(x), y: floor(y), width: floor(pillW), height: pillH)
        label.frame = NSRect(x: 18, y: 6, width: pillView.bounds.width - 36, height: 20)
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

        if label.stringValue != text {
            label.stringValue = text
            needsLayout = true
        }
        if alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                self.animator().alphaValue = 1.0
            }
        }
    }
}

// MARK: - 4K HDR 3D Pyramid Prism + Bloomy Rainbow Beams + Apple Liquid Glass 3D Lyrics

final class PrismSceneView: SCNView {
    var onFastLyricStrike: ((CGPoint) -> Void)?

    private var loadedScene: PyramidGLBLoader.LoadedScene?
    let cameraNode = SCNNode()
    private var cameraOrbitNode = SCNNode()
    private var spectrumLights: [SCNLight] = []
    private var incomingLight = SCNLight()

    private var lyricsAnchorNode = SCNNode()
    private var activeLyricNode: SCNNode?
    private var lastLyricText: String = ""
    private var lyricSlotIndex: Int = 0
    private var activeLiquidMaterial: SCNMaterial?

    private var beatEnergy: CGFloat = 0.0
    private var wavePhase: CGFloat = 0.0
    private var animTimer: Timer?

    // 3D floating zones positioned cleanly in upper/side visible space (never behind Dock or Menu Bar!)
    private let lyricSlots3D: [(pos: SCNVector3, rotY: CGFloat, rotZ: CGFloat)] = [
        (SCNVector3( 0.25, 4.05, 0.85),  0.00,  0.00),
        (SCNVector3( 2.85, 2.75, 1.25), -0.15,  0.02),
        (SCNVector3(-2.55, 3.15, 1.15),  0.15, -0.02),
        (SCNVector3( 2.35, 3.70, 1.00), -0.11,  0.01),
        (SCNVector3(-1.95, 3.85, 1.05),  0.11, -0.01),
        (SCNVector3( 0.35, 2.35, 2.10), -0.03,  0.00)
    ]

    init(frame: NSRect, glbURL: URL) {
        super.init(frame: frame, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        wantsLayer = true
        antialiasingMode = .multisampling4X
        preferredFramesPerSecond = 60
        rendersContinuously = true
        allowsCameraControl = false
        backgroundColor = NSColor(calibratedRed: 0.012, green: 0.016, blue: 0.024, alpha: 1.0)

        setupScene(glbURL: glbURL)
        startAnimationLoop()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupScene(glbURL: URL) {
        let scene = SCNScene()
        scene.background.contents = NSColor(calibratedRed: 0.012, green: 0.016, blue: 0.024, alpha: 1.0)
        scene.lightingEnvironment.contents = makeStudioEnvImage()
        scene.lightingEnvironment.intensity = 0.65
        self.scene = scene

        // Calibrated HDR + ACES-style filmic tone mapping & tight bloom (strength 0.6, threshold 0.8, tight radius!)
        let cam = SCNCamera()
        cam.fieldOfView = 38
        cam.zNear = 0.1
        cam.zFar = 120
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.exposureOffset = -0.30
        cam.whitePoint = 1.25
        cam.contrast = 0.08
        cam.saturation = 1.12
        cam.bloomIntensity = 0.62
        cam.bloomThreshold = 0.82
        cam.bloomBlurRadius = 7.5
        cam.vignettingIntensity = 0.38
        cam.vignettingPower = 1.25

        cameraNode.camera = cam
        cameraNode.position = SCNVector3(1.2, 2.75, 11.4)
        cameraNode.look(at: SCNVector3(0.30, 1.75, 0.0))

        cameraOrbitNode.addChildNode(cameraNode)
        scene.rootNode.addChildNode(cameraOrbitNode)

        let swayL = SCNAction.rotateBy(x: 0, y: 0.16, z: 0, duration: 11.0)
        swayL.timingMode = .easeInEaseOut
        let swayR = SCNAction.rotateBy(x: 0, y: -0.32, z: 0, duration: 22.0)
        swayR.timingMode = .easeInEaseOut
        let swayB = SCNAction.rotateBy(x: 0, y: 0.16, z: 0, duration: 11.0)
        swayB.timingMode = .easeInEaseOut
        cameraOrbitNode.runAction(.repeatForever(.sequence([swayL, swayR, swayB])))

        if let loaded = PyramidGLBLoader.load(from: glbURL) {
            self.loadedScene = loaded
            scene.rootNode.addChildNode(loaded.rootNode)
        }

        setupSubtleStudioLights(in: scene.rootNode)
        scene.rootNode.addChildNode(lyricsAnchorNode)
        addSubtleStars(to: scene.rootNode)
    }

    private func makeStudioEnvImage() -> NSImage {
        let size = NSSize(width: 512, height: 256)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor(calibratedRed: 0.012, green: 0.016, blue: 0.024, alpha: 1.0).setFill()
        NSRect(origin: .zero, size: size).fill()

        let panels: [(NSRect, NSColor)] = [
            (NSRect(x: 50,  y: 175, width: 90,  height: 36), NSColor(calibratedRed: 0.62, green: 0.76, blue: 1.0, alpha: 0.70)),
            (NSRect(x: 215, y: 205, width: 130, height: 28), NSColor(calibratedRed: 0.75, green: 0.86, blue: 1.0, alpha: 0.76)),
            (NSRect(x: 270, y: 95,  width: 190, height: 11), NSColor(calibratedRed: 1.00, green: 0.10, blue: 0.10, alpha: 0.62)),
            (NSRect(x: 270, y: 84,  width: 190, height: 11), NSColor(calibratedRed: 1.00, green: 0.44, blue: 0.05, alpha: 0.62)),
            (NSRect(x: 270, y: 73,  width: 190, height: 11), NSColor(calibratedRed: 1.00, green: 0.85, blue: 0.06, alpha: 0.62)),
            (NSRect(x: 270, y: 62,  width: 190, height: 11), NSColor(calibratedRed: 0.08, green: 1.00, blue: 0.28, alpha: 0.62)),
            (NSRect(x: 270, y: 51,  width: 190, height: 11), NSColor(calibratedRed: 0.06, green: 0.44, blue: 1.00, alpha: 0.62)),
            (NSRect(x: 270, y: 40,  width: 190, height: 11), NSColor(calibratedRed: 0.56, green: 0.10, blue: 1.00, alpha: 0.62))
        ]
        for (rect, col) in panels {
            col.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        }
        img.unlockFocus()
        return img
    }

    private func setupSubtleStudioLights(in root: SCNNode) {
        let amb = SCNLight()
        amb.type = .ambient
        amb.color = NSColor(calibratedRed: 0.10, green: 0.13, blue: 0.20, alpha: 1.0)
        amb.intensity = 85
        let ambNode = SCNNode(); ambNode.light = amb
        root.addChildNode(ambNode)

        let rim = SCNLight()
        rim.type = .spot
        rim.color = NSColor(calibratedRed: 0.78, green: 0.88, blue: 1.0, alpha: 1.0)
        rim.intensity = 340
        rim.spotInnerAngle = 25
        rim.spotOuterAngle = 68
        let rimNode = SCNNode(); rimNode.light = rim
        rimNode.position = SCNVector3(0, 9.5, 4.0)
        rimNode.look(at: SCNVector3(0, 1.5, 0))
        root.addChildNode(rimNode)

        incomingLight.type = .omni
        incomingLight.color = NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 1.0)
        incomingLight.intensity = 90
        incomingLight.attenuationEndDistance = 14
        let inNode = SCNNode(); inNode.light = incomingLight
        inNode.position = SCNVector3(-3.2, 3.2, 2.2)
        root.addChildNode(inNode)

        let specs: [(NSColor, SCNVector3)] = [
            (NSColor(calibratedRed: 1.00, green: 0.10, blue: 0.08, alpha: 1.0), SCNVector3(3.2, 2.8, 2.2)),
            (NSColor(calibratedRed: 0.08, green: 0.95, blue: 0.30, alpha: 1.0), SCNVector3(4.2, 2.5, 2.4)),
            (NSColor(calibratedRed: 0.45, green: 0.15, blue: 1.00, alpha: 1.0), SCNVector3(2.8, 2.3, 2.6))
        ]
        for (col, pos) in specs {
            let l = SCNLight()
            l.type = .omni
            l.color = col
            l.intensity = 85
            l.attenuationEndDistance = 14
            let n = SCNNode(); n.light = l; n.position = pos
            root.addChildNode(n)
            spectrumLights.append(l)
        }
    }

    private func addSubtleStars(to root: SCNNode) {
        let starGeom = SCNSphere(radius: 0.015)
        let starMat = SCNMaterial()
        starMat.lightingModel = .constant
        starMat.diffuse.contents = NSColor(calibratedRed: 0.78, green: 0.86, blue: 1.0, alpha: 0.50)
        starMat.emission.contents = NSColor(calibratedRed: 0.78, green: 0.86, blue: 1.0, alpha: 1.0)
        starMat.emission.intensity = 0.45
        starGeom.materials = [starMat]

        for _ in 0..<70 {
            let n = SCNNode(geometry: starGeom)
            let s = CGFloat.random(in: 0.4...1.15)
            n.scale = SCNVector3(s, s, s)
            n.position = SCNVector3(
                CGFloat.random(in: -22...22),
                CGFloat.random(in: 1.6...14),
                CGFloat.random(in: -28 ... -8)
            )
            root.addChildNode(n)
        }
    }

    // MARK: - 100% NaN/Inf-Safe Apple Liquid Glass 3D Lyrics Material (Prismatic Beam Refraction)

    private func makeAppleLiquidGlassMaterial(isFast: Bool) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.isDoubleSided = true
        mat.diffuse.contents = NSColor(calibratedRed: 0.88, green: 0.94, blue: 1.0, alpha: 0.28)
        mat.metalness.contents = 0.04
        mat.roughness.contents = 0.05
        mat.clearCoat.contents = 0.95
        mat.clearCoatRoughness.contents = 0.03
        mat.transparencyMode = .aOne
        mat.transparency = 0.76

        let liquidGlassShader = """
        #pragma arguments
        float beatBoost;
        #pragma body
        float nSq = dot(_surface.normal, _surface.normal);
        float vSq = dot(_surface.view, _surface.view);
        float3 N = (nSq > 1e-6 && isfinite(nSq)) ? (_surface.normal * rsqrt(nSq)) : float3(0.0, 0.0, 1.0);
        float3 V = (vSq > 1e-6 && isfinite(vSq)) ? (_surface.view * rsqrt(vSq)) : float3(0.0, 0.0, 1.0);
        float ndotv = clamp(abs(dot(N, V)), 0.0, 1.0);
        float fresnel = pow(max(1.0 - ndotv, 0.001), 2.2);

        float phase = fract(N.x * 0.38 - N.y * 0.32 + _surface.position.x * 0.12 + 0.5);
        float3 cRed    = float3(1.00, 0.10, 0.10);
        float3 cOrange = float3(1.00, 0.42, 0.04);
        float3 cYellow = float3(1.00, 0.84, 0.08);
        float3 cGreen  = float3(0.06, 0.96, 0.30);
        float3 cBlue   = float3(0.06, 0.48, 1.00);
        float3 cViolet = float3(0.56, 0.14, 1.00);

        float3 prism = mix(cRed, cOrange, smoothstep(0.00, 0.20, phase));
        prism = mix(prism, cYellow, smoothstep(0.20, 0.38, phase));
        prism = mix(prism, cGreen,  smoothstep(0.38, 0.56, phase));
        prism = mix(prism, cBlue,   smoothstep(0.56, 0.76, phase));
        prism = mix(prism, cViolet, smoothstep(0.76, 1.00, phase));

        float boost = clamp(isfinite(beatBoost) ? beatBoost : 0.0, 0.0, 1.2);
        float3 baseCol = any(isnan(_output.color.rgb)) || any(isinf(_output.color.rgb)) ? float3(0.0) : clamp(_output.color.rgb, float3(0.0), float3(2.0));
        float3 specRim = float3(0.96, 0.98, 1.0) * fresnel * (0.65 + boost * 0.35);
        float3 refracted = prism * (0.22 + fresnel * 0.82) * (0.72 + boost * 0.50);
        float3 glassBody = float3(0.84, 0.90, 1.0) * (0.24 + 0.18 * ndotv);

        float3 finalRGB = clamp(baseCol * 0.30 + glassBody + refracted + specRim, float3(0.0), float3(1.8));
        _output.color = float4(finalRGB, clamp(0.52 + fresnel * 0.42, 0.0, 0.95));
        """
        mat.shaderModifiers = [.fragment: liquidGlassShader]
        mat.setValue(Float(isFast ? 0.45 : 0.12), forKey: "beatBoost")
        return mat
    }

    // MARK: - 3D Liquid Glass Lyrics Update API (Song Title is drawn in unbloomed 2D overlay!)

    func update3DLyrics(current: String, visible: Bool, isFast: Bool) {
        if !visible {
            if let active = activeLyricNode {
                activeLyricNode = nil
                lastLyricText = ""
                active.runAction(.sequence([.fadeOut(duration: 0.5), .removeFromParentNode()]))
            }
            return
        }

        if current != lastLyricText && !current.isEmpty {
            show3DLiquidGlassLyric(current, isFast: isFast)
        }
    }

    private func show3DLiquidGlassLyric(_ rawText: String, isFast: Bool) {
        lastLyricText = rawText

        if let old = activeLyricNode {
            activeLyricNode = nil
            let dur = isFast ? 0.25 : 0.95
            let fade = SCNAction.fadeOut(duration: dur)
            let drift = SCNAction.moveBy(x: 0, y: isFast ? 0.28 : 0.50, z: -0.35, duration: dur)
            drift.timingMode = .easeIn
            old.runAction(.sequence([.group([fade, drift]), .removeFromParentNode()]))
        }

        let wrapped = wrapLyric(rawText, maxCharsPerLine: 26)
        let fontSize: CGFloat = isFast ? 0.38 : 0.33

        let textGeom = SCNText(string: wrapped, extrusionDepth: 0.12)
        textGeom.font = NSFont.systemFont(ofSize: fontSize, weight: isFast ? .heavy : .bold)
        textGeom.chamferRadius = 0.022
        textGeom.flatness = 0.2
        textGeom.alignmentMode = CATextLayerAlignmentMode.center.rawValue

        let liquidMat = makeAppleLiquidGlassMaterial(isFast: isFast)
        textGeom.materials = [liquidMat]
        activeLiquidMaterial = liquidMat

        let node = SCNNode(geometry: textGeom)
        let (minB, maxB) = node.boundingBox
        let cx = (minB.x + maxB.x) * 0.5
        let cy = (minB.y + maxB.y) * 0.5
        let cz = (minB.z + maxB.z) * 0.5
        node.pivot = SCNMatrix4MakeTranslation(cx, cy, cz)
        node.renderingOrder = 5

        let slot = lyricSlots3D[lyricSlotIndex % lyricSlots3D.count]
        lyricSlotIndex += 1

        node.eulerAngles = SCNVector3(0, slot.rotY, slot.rotZ)
        node.opacity = 0.0

        if isFast {
            node.position = SCNVector3(slot.pos.x, slot.pos.y, slot.pos.z - 0.6)
            node.scale = SCNVector3(0.86, 0.86, 0.86)
            lyricsAnchorNode.addChildNode(node)
            activeLyricNode = node

            let fadeIn = SCNAction.fadeIn(duration: 0.16)
            let popScale = SCNAction.scale(to: 1.0, duration: 0.20)
            popScale.timingMode = .easeOut
            let popPos = SCNAction.move(to: slot.pos, duration: 0.20)
            popPos.timingMode = .easeOut
            node.runAction(.group([fadeIn, popScale, popPos]))

            let proj = projectPoint(slot.pos)
            onFastLyricStrike?(CGPoint(x: CGFloat(proj.x), y: CGFloat(proj.y)))
        } else {
            node.position = SCNVector3(slot.pos.x, slot.pos.y - 0.32, slot.pos.z - 0.42)
            lyricsAnchorNode.addChildNode(node)
            activeLyricNode = node

            let fadeIn = SCNAction.fadeIn(duration: 1.15)
            fadeIn.timingMode = .easeOut
            let glide = SCNAction.move(to: slot.pos, duration: 1.15)
            glide.timingMode = .easeOut

            let hoverUp = SCNAction.moveBy(x: 0, y: 0.10, z: 0.05, duration: 3.0)
            hoverUp.timingMode = .easeInEaseOut
            let hoverDown = SCNAction.moveBy(x: 0, y: -0.10, z: -0.05, duration: 3.0)
            hoverDown.timingMode = .easeInEaseOut

            node.runAction(.sequence([
                .group([fadeIn, glide]),
                .repeatForever(.sequence([hoverUp, hoverDown]))
            ]))
        }
    }

    private func wrapLyric(_ text: String, maxCharsPerLine: Int) -> String {
        let words = text.split(separator: " ")
        var lines: [String] = []
        var current = ""
        for w in words {
            if current.isEmpty {
                current = String(w)
            } else if current.count + 1 + w.count <= maxCharsPerLine {
                current += " " + w
            } else {
                lines.append(current)
                current = String(w)
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines.prefix(3).joined(separator: "\n")
    }

    func forceShowPreviewLyric() {
        activeLyricNode?.removeAllActions()
        activeLyricNode?.opacity = 1.0
    }

    func pulseBeams(intensity: CGFloat) {
        beatEnergy = min(max(beatEnergy + intensity * 0.80, intensity), 1.15)
        wavePhase = 0.0

        if let lyric = activeLyricNode, intensity > 0.15 {
            let s = 1.0 + 0.045 * intensity
            let up = SCNAction.scale(to: s, duration: 0.08)
            up.timingMode = .easeOut
            let down = SCNAction.scale(to: 1.0, duration: 0.20)
            down.timingMode = .easeInEaseOut
            lyric.runAction(.sequence([up, down]), forKey: "lyricBeat")
        }
    }

    private func startAnimationLoop() {
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepAnimation()
        }
    }

    private func stepAnimation() {
        let dt: CGFloat = 1.0 / 60.0
        beatEnergy = max(beatEnergy * 0.90, 0.0)
        wavePhase += dt * 7.8

        let idle = CGFloat(0.5 + 0.5 * sin(CACurrentMediaTime() * 1.35))

        // Calibrated bloom: starts around 0.62, tight radius 7.5, threshold 0.82 -> crisp glowing beams, transparent glass!
        if let cam = cameraNode.camera {
            cam.bloomIntensity = 0.60 + idle * 0.08 + beatEnergy * 0.55
            cam.bloomBlurRadius = 7.5 + beatEnergy * 4.5
        }

        if let loaded = loadedScene {
            for (groupIdx, mats) in loaded.strandGroups.enumerated() {
                let wave = max(0.0, 1.0 - abs(wavePhase - CGFloat(groupIdx) * 0.30) * 0.55)
                let pulse = beatEnergy * (0.45 + 0.65 * wave)
                for mat in mats {
                    let isGlow = (mat.transparency < 0.7)
                    let base: CGFloat = isGlow ? 0.32 : 1.22
                    mat.emission.intensity = base + idle * 0.10 + pulse * 1.15
                }
            }
        }

        incomingLight.intensity = 105 + beatEnergy * 160
        for (i, l) in spectrumLights.enumerated() {
            let wave = max(0.0, 1.0 - abs(wavePhase - CGFloat(i + 1) * 0.42) * 0.5)
            l.intensity = 100 + beatEnergy * (130 + 130 * wave)
        }
        activeLiquidMaterial?.setValue(Float(0.15 + beatEnergy * 0.75), forKey: "beatBoost")
    }

    deinit {
        animTimer?.invalidate()
    }
}
