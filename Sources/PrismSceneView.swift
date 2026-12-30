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
        var glassGeometry: SCNGeometry?

        for (meshIdx, mesh) in meshes.enumerated() {
            let meshName = (mesh["name"] as? String) ?? "mesh_\(meshIdx)"
            let lower = meshName.lowercased()

            guard lower.contains("glass_pyramid") else {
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
                glassGeometry = geom

                // Dark smoked crystal glass: visible faint face shading + sharp subtle specular reflections (not wireframe!)
                let mat = SCNMaterial()
                mat.lightingModel = .physicallyBased
                mat.isDoubleSided = true
                mat.diffuse.contents = NSColor(calibratedRed: 0.10, green: 0.105, blue: 0.115, alpha: 1.0)
                mat.metalness.contents = 0.05
                mat.roughness.contents = 0.07
                mat.clearCoat.contents = 0.72
                mat.clearCoatRoughness.contents = 0.06
                mat.transparencyMode = .aOne
                mat.blendMode = .alpha
                mat.readsFromDepthBuffer = true
                mat.writesToDepthBuffer = false

                // Dark see-through smoked glass: faint face shading + sharp subtle reflections + clear view of internal beam!
                let glassShader = """
                #pragma body
                float nSq = dot(_surface.normal, _surface.normal);
                float vSq = dot(_surface.view, _surface.view);
                float3 N = (nSq > 1e-6 && isfinite(nSq)) ? (_surface.normal * rsqrt(nSq)) : float3(0.0, 0.0, 1.0);
                float3 V = (vSq > 1e-6 && isfinite(vSq)) ? (_surface.view * rsqrt(vSq)) : float3(0.0, 0.0, 1.0);
                float ndotv = clamp(abs(dot(N, V)), 0.0, 1.0);
                float fresnel = pow(max(1.0 - ndotv, 0.001), 3.0);

                float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
                // Subtle light-hit highlight on left face & faint reflective bounce near inner bottom
                float leftCatch = smoothstep(0.4, -1.6, wp.x) * 0.065;
                float baseBounce = exp(-max(wp.y - 0.55, 0.0) * 2.2) * smoothstep(2.0, 0.4, abs(wp.x)) * 0.14;
                // Sharp faint diagonal specular sheen across the dark glass face
                float diagRefl = exp(-pow((wp.x * 0.68 - wp.y * 0.44 + 0.55) * 6.5, 2.0)) * 0.08;

                float3 baseCol = any(isnan(_output.color.rgb)) || any(isinf(_output.color.rgb)) ? float3(0.0) : clamp(_output.color.rgb, float3(0.0), float3(1.0));
                float3 smoke = float3(0.028, 0.030, 0.034) * (0.45 + 0.55 * fresnel);
                float3 refl  = float3(0.85, 0.87, 0.90) * (fresnel * 0.18 + leftCatch + baseBounce + diagRefl);

                float3 finalRGB = clamp(baseCol * 0.20 + smoke + refl, float3(0.0), float3(0.55));
                float alpha = clamp(0.08 + fresnel * 0.24 + baseBounce * 0.30 + diagRefl * 0.8, 0.07, 0.36);
                _output.color = float4(finalRGB, alpha);
                """
                mat.shaderModifiers = [.fragment: glassShader]
                geom.materials = [mat]

                let node = SCNNode(geometry: geom)
                node.name = meshName
                node.renderingOrder = 4
                root.addChildNode(node)
                glassNode = node
            }
        }

        // Add subtle inner reflected glass pyramid & thin directional edges (matching Dark Side video's inner reflections!)
        addPyramidEdgesAndInnerReflections(to: root, glassGeometry: glassGeometry)

        // Exact Snell's law refraction & dispersion paths (UNCHANGED calculations & rainbow angles)
        let (whiteMat, spectrumMats) = buildExactSnellPrismBeams(in: root)

        return LoadedScene(rootNode: root, spectrumMaterials: spectrumMats, whiteBeamMaterial: whiteMat, glassNode: glassNode)
    }

    /// Builds thinner directional edges (brighter on the light-hit left/front side, dimmer at the back)
    /// plus crisp faint inner reflected glass planes & stepped internal reflection lines like the reference video.
    private static func addPyramidEdgesAndInnerReflections(to root: SCNNode, glassGeometry: SCNGeometry?) {
        let H: Float = Float(4.0 * sqrt(3.0) / 2.0) // 3.4641016
        let fl = SCNVector3(-2.0, 0.0,  2.0)
        let fr = SCNVector3( 2.0, 0.0,  2.0)
        let br = SCNVector3( 2.0, 0.0, -2.0)
        let bl = SCNVector3(-2.0, 0.0, -2.0)
        let apex = SCNVector3(0.0, H, 0.0)

        // Outer pyramid edges: thin crisp cylinders with brightness modulated by light-hit side vs back!
        let outerEdges: [(SCNVector3, SCNVector3, CGFloat, CGFloat)] = [
            // (start, end, radius, brightness)
            (fl, apex, 0.0085, 0.68), // Front-left (light hits here -> brightest!)
            (bl, apex, 0.0070, 0.36), // Back-left (receives incoming light, further back)
            (fr, apex, 0.0080, 0.50), // Front-right (exiting spectrum side)
            (br, apex, 0.0065, 0.22), // Back-right (dimmest back edge)
            (fl, fr,   0.0075, 0.42), // Front base edge
            (fl, bl,   0.0065, 0.26), // Left base edge
            (fr, br,   0.0060, 0.20), // Right base edge
            (bl, br,   0.0055, 0.14)  // Back base edge (dimmest)
        ]

        for (a, b, rad, lum) in outerEdges {
            root.addChildNode(makeEdgeRod(from: a, to: b, radius: rad, white: lum, alpha: 0.85, order: 5))
        }

        // Inner reflected glass silhouette + stepped internal reflection lines (authentic thick-glass refraction look!)
        if let gGeom = glassGeometry?.copy() as? SCNGeometry {
            let innerMat = SCNMaterial()
            innerMat.lightingModel = .constant
            innerMat.isDoubleSided = true
            innerMat.diffuse.contents = NSColor(calibratedWhite: 0.14, alpha: 0.09)
            innerMat.blendMode = .alpha
            innerMat.readsFromDepthBuffer = true
            innerMat.writesToDepthBuffer = false
            gGeom.materials = [innerMat]

            let innerPrism = SCNNode(geometry: gGeom)
            innerPrism.scale = SCNVector3(0.76, 0.78, 0.76)
            innerPrism.position = SCNVector3(0.0, 0.22, -0.05)
            innerPrism.renderingOrder = 2
            root.addChildNode(innerPrism)
        }

        // Faint internal reflected geometric lines inside the glass (as seen in ref_last_frame.png)
        let innerScale: Float = 0.76
        let innerY: Float = 0.22
        let sPt: (SCNVector3) -> SCNVector3 = { v in
            SCNVector3(v.x * CGFloat(innerScale), v.y * CGFloat(0.78) + CGFloat(innerY), v.z * CGFloat(innerScale))
        }
        let ifl = sPt(fl), ifr = sPt(fr), ibr = sPt(br), ibl = sPt(bl), iApex = sPt(apex)
        let innerLines: [(SCNVector3, SCNVector3, CGFloat)] = [
            (ifl, iApex, 0.26),
            (ifr, iApex, 0.22),
            (ibl, iApex, 0.14),
            (ibr, iApex, 0.12),
            (ifl, ifr,   0.30),
            (ibl, ibr,   0.18),
            // Subtle horizontal internal refraction reflection bars near beam height
            (SCNVector3(-1.02, 1.72,  0.95), SCNVector3(1.02, 1.72,  0.95), 0.18),
            (SCNVector3(-0.78, 2.15, -0.70), SCNVector3(0.78, 2.15, -0.70), 0.13)
        ]
        for (a, b, lum) in innerLines {
            root.addChildNode(makeEdgeRod(from: a, to: b, radius: 0.0055, white: lum, alpha: 0.55, order: 4))
        }
    }

    private static func makeEdgeRod(from a: SCNVector3, to b: SCNVector3, radius: CGFloat, white: CGFloat, alpha: CGFloat, order: Int) -> SCNNode {
        let dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z
        let len = sqrt(dx * dx + dy * dy + dz * dz)
        let cyl = SCNCylinder(radius: radius, height: len)
        cyl.radialSegmentCount = 8

        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = NSColor(calibratedWhite: white, alpha: alpha)
        mat.emission.contents = NSColor.black
        mat.blendMode = .alpha
        mat.readsFromDepthBuffer = true
        mat.writesToDepthBuffer = false
        cyl.materials = [mat]

        let node = SCNNode(geometry: cyl)
        node.position = SCNVector3((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, (a.z + b.z) * 0.5)
        // Orient cylinder Y axis along (b - a)
        node.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: simd_normalize(simd_float3(Float(dx), Float(dy), Float(dz))))
        node.renderingOrder = order
        return node
    }

    // Exact Sellmeier refractive index + Snell's law ray tracer (UNCHANGED physics)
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

        // 1. Incoming White Beam: thin crisp line extended far left & meeting P seamlessly with ZERO gap!
        let leftStart = (P.0 - din.0 * 20.0, P.1 - din.1 * 20.0)
        // Overlap +0.04 past P along din so the white beam meets the internal rainbow apex seamlessly with no gap!
        let pJoin = (P.0 + din.0 * 0.04, P.1 + din.1 * 0.04)

        let whiteMat = SCNMaterial()
        whiteMat.lightingModel = .constant
        whiteMat.isDoubleSided = true
        whiteMat.diffuse.contents = NSColor(calibratedRed: 0.90, green: 0.91, blue: 0.93, alpha: 0.96)
        whiteMat.emission.contents = NSColor.black
        whiteMat.blendMode = .alpha
        whiteMat.readsFromDepthBuffer = true
        whiteMat.writesToDepthBuffer = false

        // Crisp core white beam
        let whiteQuad = makeQuadNode(
            p0: leftStart, p1: pJoin,
            halfWidthStart: 0.011, halfWidthEnd: 0.011,
            z: 0.01, material: whiteMat
        )
        whiteQuad.renderingOrder = 6
        root.addChildNode(whiteQuad)

        // Very subtle soft edge feather around the white beam (no washout, normal alpha blending!)
        let whiteSoftMat = SCNMaterial()
        whiteSoftMat.lightingModel = .constant
        whiteSoftMat.isDoubleSided = true
        whiteSoftMat.diffuse.contents = NSColor(calibratedWhite: 0.92, alpha: 1.0)
        whiteSoftMat.emission.contents = NSColor.black
        whiteSoftMat.blendMode = .alpha
        whiteSoftMat.readsFromDepthBuffer = true
        whiteSoftMat.writesToDepthBuffer = false
        whiteSoftMat.shaderModifiers = [.fragment: """
        float y = (_surface.diffuseTexcoord.y - 0.5) * 2.0;
        float soft = exp(-y * y * 5.0) * 0.24;
        _output.color.a = soft;
        """]
        let whiteSoftQuad = makeTexturedQuadNode(
            p0: leftStart, p1: pJoin,
            halfWidthStart: 0.042, halfWidthEnd: 0.042,
            z: 0.005, material: whiteSoftMat
        )
        whiteSoftQuad.renderingOrder = 5
        root.addChildNode(whiteSoftQuad)

        // 2. Exact Snell's law 7 touching saturated bands (UNCHANGED wavelength/angle math)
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
        let rayLen = 22.0

        for w in boundaryWavelengths {
            let nw = flintIndex(w)
            let dIn = refract2D(d: din, n: NL, n1: 1.0, n2: nw)
            let num = (0.0 - P.0) * NR.0 + (H - P.1) * NR.1
            let den = dIn.0 * NR.0 + dIn.1 * NR.1
            let t = num / den
            let yOff = ((w - 390.0) / 310.0 - 0.5) * 0.22
            let Q = (P.0 + dIn.0 * t, P.1 + dIn.1 * t + yOff)
            let dOut = refract2D(d: dIn, n: (-NR.0, -NR.1), n1: nw, n2: 1.0)
            let fanAngleBoost = ((w - 545.0) / 155.0) * 0.065
            let baseAngle = atan2(dOut.1, dOut.0) + fanAngleBoost
            let endPt = (Q.0 + cos(baseAngle) * rayLen, Q.1 + sin(baseAngle) * rayLen)
            exitPoints.append(Q)
            farPoints.append(endPt)
        }

        // Subtle soft outer feathers on top of Red & bottom of Violet (gives the rainbow a gentle soft edge without washing out colours!)
        let topFeatherMat = makeEdgeFeatherMaterial(color: bandColors[0], fadeDown: false)
        let topDir = (farPoints[0].0 - exitPoints[0].0, farPoints[0].1 - exitPoints[0].1)
        let topLen = max(sqrt(topDir.0 * topDir.0 + topDir.1 * topDir.1), 1e-6)
        let topN = (-topDir.1 / topLen, topDir.0 / topLen)
        let redFeather = makeTexturedFreeQuadNode(
            a: (exitPoints[0].0 + topN.0 * 0.09, exitPoints[0].1 + topN.1 * 0.09),
            b: exitPoints[0],
            c: farPoints[0],
            d: (farPoints[0].0 + topN.0 * 0.28, farPoints[0].1 + topN.1 * 0.28),
            z: 0.004, material: topFeatherMat
        )
        redFeather.renderingOrder = 3
        root.addChildNode(redFeather)

        let botFeatherMat = makeEdgeFeatherMaterial(color: bandColors[6], fadeDown: true)
        let botDir = (farPoints[7].0 - exitPoints[7].0, farPoints[7].1 - exitPoints[7].1)
        let botLen = max(sqrt(botDir.0 * botDir.0 + botDir.1 * botDir.1), 1e-6)
        let botN = (-botDir.1 / botLen, botDir.0 / botLen)
        let violetFeather = makeTexturedFreeQuadNode(
            a: exitPoints[7],
            b: (exitPoints[7].0 - botN.0 * 0.09, exitPoints[7].1 - botN.1 * 0.09),
            c: (farPoints[7].0 - botN.0 * 0.28, farPoints[7].1 - botN.1 * 0.28),
            d: farPoints[7],
            z: 0.004, material: botFeatherMat
        )
        violetFeather.renderingOrder = 3
        root.addChildNode(violetFeather)

        var spectrumMats: [SCNMaterial] = []
        for i in 0..<7 {
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.diffuse.contents = bandColors[i]
            mat.emission.contents = bandColors[i]
            mat.emission.intensity = 0.24
            mat.blendMode = .alpha
            mat.readsFromDepthBuffer = true
            mat.writesToDepthBuffer = false
            spectrumMats.append(mat)

            let qTop = exitPoints[i]
            let qBot = exitPoints[i + 1]
            let fTop = farPoints[i]
            let fBot = farPoints[i + 1]

            // Internal dispersion wedge starting right at P (meets white beam with zero gap & shines clearly through dark glass!)
            let innerNode = makeTriangleNode(a: P, b: qTop, c: qBot, z: 0.008, material: mat)
            innerNode.renderingOrder = 5
            root.addChildNode(innerNode)

            // External widening band quad reaching the far-right screen edge
            let outerNode = makeFreeQuadNode(a: qTop, b: qBot, c: fBot, d: fTop, z: 0.008, material: mat)
            outerNode.renderingOrder = 5
            root.addChildNode(outerNode)
        }

        return (whiteMat, spectrumMats)
    }

    private static func makeEdgeFeatherMaterial(color: NSColor, fadeDown: Bool) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.isDoubleSided = true
        mat.diffuse.contents = color
        mat.emission.contents = NSColor.black
        mat.blendMode = .alpha
        mat.readsFromDepthBuffer = true
        mat.writesToDepthBuffer = false
        let expr = fadeDown ? "1.0 - _surface.diffuseTexcoord.y" : "_surface.diffuseTexcoord.y"
        mat.shaderModifiers = [.fragment: """
        float t = clamp(\(expr), 0.0, 1.0);
        _output.color.a = pow(t, 2.2) * 0.36;
        """]
        return mat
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

    private static func makeTexturedQuadNode(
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
        return makeTexturedFreeQuadNode(a: a, b: b, c: c, d: d, z: z, material: material)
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

    private static func makeTexturedFreeQuadNode(a: (Double, Double), b: (Double, Double), c: (Double, Double), d: (Double, Double), z: Float, material: SCNMaterial) -> SCNNode {
        let verts: [SCNVector3] = [
            SCNVector3(a.0, a.1, Double(z)),
            SCNVector3(b.0, b.1, Double(z)),
            SCNVector3(c.0, c.1, Double(z)),
            SCNVector3(d.0, d.1, Double(z))
        ]
        let uvs: [CGPoint] = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 0, y: 1),
            CGPoint(x: 1, y: 1),
            CGPoint(x: 1, y: 0)
        ]
        let vSrc = SCNGeometrySource(vertices: verts)
        let uvSrc = SCNGeometrySource(textureCoordinates: uvs)
        let idx: [UInt32] = [0, 1, 2, 0, 2, 3]
        let elem = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        let geom = SCNGeometry(sources: [vSrc, uvSrc], elements: [elem])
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

// MARK: - Separate Unbloomed 2D Song Info & Lyric Overlay (Zero Glow, Clear of Notch & Dock)

final class SongInfoOverlayView: NSView {
    private let pillView = NSView()
    private let pillLabel = NSTextField(labelWithString: "")
    private let lyricLabel = NSTextField(wrappingLabelWithString: "")
    private var visibleInsets: NSEdgeInsets = NSEdgeInsets(top: 38, left: 20, bottom: 84, right: 20)
    private var lastLyric: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // Spotify pill (UNCHANGED)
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

        // Lyrics: lowered cleanly below menu bar & notch, wraps long lines nicely, no glow
        lyricLabel.alignment = .center
        lyricLabel.font = NSFont.systemFont(ofSize: 26, weight: .semibold)
        lyricLabel.textColor = NSColor.white.withAlphaComponent(0.90)
        lyricLabel.maximumNumberOfLines = 3
        lyricLabel.lineBreakMode = .byWordWrapping
        lyricLabel.usesSingleLineMode = false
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

        // Bottom pill strictly above Dock (unchanged)
        pillLabel.sizeToFit()
        let pillW = min(max(pillLabel.frame.width + 40, 180), safeW)
        let pillH: CGFloat = 30
        let px = visibleInsets.left + (bounds.width - visibleInsets.left - visibleInsets.right - pillW) * 0.5
        let py = min(visibleInsets.bottom + 18, bounds.height - visibleInsets.top - pillH - 12)
        pillView.frame = NSRect(x: floor(px), y: floor(py), width: floor(pillW), height: pillH)
        pillLabel.frame = NSRect(x: 18, y: 5, width: pillView.bounds.width - 36, height: 20)

        // Lyrics positioned lower: well clear of the MacBook notch & menu bar, and clear above the 25%-smaller prism!
        let lyricW = min(safeW * 0.68, 720)
        let lx = visibleInsets.left + (bounds.width - visibleInsets.left - visibleInsets.right - lyricW) * 0.5
        let topClearance = max(visibleInsets.top, 44) + 46
        let lyricH: CGFloat = 104
        let ly = bounds.height - topClearance - lyricH
        lyricLabel.frame = NSRect(x: floor(lx), y: floor(ly), width: floor(lyricW), height: lyricH)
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

// MARK: - Dark Side of the Moon 3D Glass Pyramid Scene

final class PrismSceneView: SCNView {
    var onFastLyricStrike: ((CGPoint) -> Void)?

    private var loadedScene: PyramidGLBLoader.LoadedScene?
    let cameraNode = SCNNode()
    private var lookTargetNode = SCNNode()

    private var beatEnergy: CGFloat = 0.0
    private var wavePhase: CGFloat = 0.0
    private var animTimer: Timer?

    // Scaled back ~25% smaller on screen (more pure-black space around the prism, exact same angles!)
    // Start: prism partly behind curved moon horizon -> End: front-on view matching video's last frame (held!)
    private let camStartPos = SCNVector3(-0.35, 1.05, 14.8)
    private let camEndPos   = SCNVector3( 0.00, 1.85, 12.6)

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
        scene.background.contents = NSColor.black
        scene.lightingEnvironment.contents = makeNeutralGlassEnvImage()
        scene.lightingEnvironment.intensity = 0.55
        self.scene = scene

        // Very low bloom (strength ~0.2, threshold 0.85) so ONLY the spectrum gets a slight soft edge
        let cam = SCNCamera()
        cam.fieldOfView = 35
        cam.zNear = 0.1
        cam.zFar = 180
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

        // Smooth 9-second ease-in-out move from partly behind moon horizon to front-on, holding final frame
        let moveAction = SCNAction.move(to: camEndPos, duration: 9.0)
        moveAction.timingMode = .easeInEaseOut
        cameraNode.runAction(moveAction, forKey: "horizonReveal")

        if let loaded = PyramidGLBLoader.load(from: glbURL) {
            self.loadedScene = loaded
            scene.rootNode.addChildNode(loaded.rootNode)
        }

        // Smooth, seamless, dark cratered curved moon horizon sitting IN FRONT OF the prism's bottom base
        addCurvedMoonSurface(to: scene.rootNode)

        setupMonochromeLighting(in: scene.rootNode)
    }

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

        let strips: [(NSRect, CGFloat)] = [
            (NSRect(x: 60,  y: 168, width: 80,  height: 24), 0.50),
            (NSRect(x: 215, y: 210, width: 110, height: 16), 0.65),
            (NSRect(x: 385, y: 155, width: 60,  height: 32), 0.40),
            (NSRect(x: 190, y: 24,  width: 130, height: 20), 0.30)
        ]
        for (r, lum) in strips {
            NSColor(calibratedWhite: lum, alpha: 1.0).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        }
        img.unlockFocus()
        return img
    }

    private func addCurvedMoonSurface(to root: SCNNode) {
        // High-segment sphere (240) for a completely smooth curved horizon with ZERO straight polygon edges!
        let radius: CGFloat = 26.0
        let sphere = SCNSphere(radius: radius)
        sphere.segmentCount = 240

        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = NSColor.black
        mat.readsFromDepthBuffer = true
        mat.writesToDepthBuffer = true

        // 100% SEAMLESS 3D world-space procedural lunar surface (ZERO UV seam down the middle!)
        // Sharper craters + grazing low side-light bump relief + deep dark grey fading smoothly to pure black!
        let moonShader = """
        #pragma body
        float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float2 p = wp.xz * 0.55;

        // Evaluate seamless 3D world-space crater + rocky regolith height at 3 taps for realistic grazing-light relief
        float hC = 0.0, hX = 0.0, hZ = 0.0;
        float eps = 0.04;

        for (int tap = 0; tap < 3; tap++) {
            float2 q = (tap == 0) ? p : ((tap == 1) ? (p + float2(eps, 0.0)) : (p + float2(0.0, eps)));
            float acc = 0.0;
            // Smooth multi-frequency rocky ridges (breaks up circularity for organic moon terrain)
            acc += (sin(q.x * 2.1 + cos(q.y * 1.7)) * cos(q.y * 2.3 - sin(q.x * 1.3))) * 0.14;
            acc += (sin(q.x * 5.7 - q.y * 4.3) * sin(q.y * 6.1 + q.x * 3.9)) * 0.045;

            for (int layer = 0; layer < 3; layer++) {
                float sc = (layer == 0) ? 0.65 : ((layer == 1) ? 1.45 : 3.1);
                float2 g = q * sc + float2(float(layer) * 13.7, float(layer) * 29.3);
                float2 cell = floor(g);
                float2 f = fract(g) - 0.5;
                for (int oy = -1; oy <= 1; oy++) {
                    for (int ox = -1; ox <= 1; ox++) {
                        float2 nc = cell + float2(float(ox), float(oy));
                        float h1 = fract(sin(dot(nc, float2(127.1, 311.7))) * 43758.5453);
                        float h2 = fract(sin(dot(nc, float2(269.5, 183.3))) * 43758.5453);
                        float h3 = fract(sin(dot(nc, float2(419.2, 371.9))) * 43758.5453);
                        if (h3 > 0.68) {
                            float2 center = float2(float(ox), float(oy)) + (float2(h1, h2) - 0.5) * 0.65;
                            float d = length(f - center);
                            float r = 0.16 + 0.22 * fract(h3 * 7.13);
                            float bowl = -smoothstep(r * 1.05, r * 0.48, d) * 0.78;
                            float rim  = exp(-pow((d - r) / (r * 0.34), 2.0)) * 0.24;
                            acc += (bowl + rim) / (sc * 1.15);
                        }
                    }
                }
            }
            if (tap == 0) hC = acc;
            else if (tap == 1) hX = acc;
            else hZ = acc;
        }

        // Perturbed normal lit by a low grazing side light -> realistic shadow & sunlit crater relief
        float dHx = (hX - hC) / eps;
        float dHz = (hZ - hC) / eps;
        float3 baseN = normalize(wp - float3(0.0, -25.45, 3.6));
        float3 bumpedN = normalize(baseN + float3(-dHx * 0.62, 0.0, -dHz * 0.62));

        float3 lightDir = normalize(float3(-0.84, 0.18, -0.51));
        float diff = clamp(dot(bumpedN, lightDir), 0.0, 1.0);
        float horizonRim = pow(clamp(dot(baseN, normalize(float3(0.0, 0.28, -0.96))), 0.0, 1.0), 3.0);

        float albedo = clamp(0.022 + hC * 0.012, 0.005, 0.044);
        float lit = albedo * (0.22 + 2.45 * diff + 0.55 * horizonRim);

        // Smooth fade to pure black toward the bottom foreground (+Z) and far sides
        float zFade = 1.0 - smoothstep(1.8, 7.6, wp.z);
        float xFade = 1.0 - smoothstep(6.2, 13.0, abs(wp.x));
        float3 lunarCol = float3(lit) * zFade * xFade;

        _output.color = float4(clamp(lunarCol, float3(0.0), float3(0.20)), 1.0);
        """
        mat.shaderModifiers = [.fragment: moonShader]
        sphere.materials = [mat]

        let moonNode = SCNNode(geometry: sphere)
        // Positioned slightly in front of the prism (+Z = 3.6) with its curved crest at y = +0.55,
        // so true Z-buffer depth testing cleanly hides the prism's bottom base behind the lunar horizon!
        moonNode.position = SCNVector3(0.0, -radius + 0.55, 3.6)
        moonNode.renderingOrder = 0
        root.addChildNode(moonNode)
    }

    private func setupMonochromeLighting(in root: SCNNode) {
        let amb = SCNLight()
        amb.type = .ambient
        amb.color = NSColor(calibratedWhite: 0.08, alpha: 1.0)
        amb.intensity = 40
        let ambNode = SCNNode(); ambNode.light = amb
        root.addChildNode(ambNode)

        let key = SCNLight()
        key.type = .directional
        key.color = NSColor(calibratedWhite: 0.80, alpha: 1.0)
        key.intensity = 85
        let keyNode = SCNNode(); keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-0.65, -0.35, 0)
        root.addChildNode(keyNode)
    }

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
            cam.bloomIntensity = 0.20 + beatEnergy * 0.16
        }

        if let loaded = loadedScene {
            for (idx, mat) in loaded.spectrumMaterials.enumerated() {
                let wave = max(0.0, 1.0 - abs(wavePhase - CGFloat(idx) * 0.35) * 0.55)
                let pulse = beatEnergy * (0.4 + 0.6 * wave)
                mat.emission.intensity = 0.24 + pulse * 0.70
            }
        }
    }

    deinit {
        animTimer?.invalidate()
    }
}
