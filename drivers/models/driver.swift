import Foundation
import LoomGLTF
import LoomModelPayload
import LoomWireBytes

typealias Record = [String: Any]
typealias Look = (color: Int, normal: Int, gloss: Int, shade: Int)

struct Model {
    private var bin = Data()
    private var views: [Record] = []
    private var accessors: [Record] = []

    private mutating func view(_ bytes: Data) -> Int {
        while bin.count % 4 != 0 { bin.append(0) }
        views.append(["buffer": 0, "byteOffset": bin.count, "byteLength": bytes.count])
        bin.append(bytes)
        return views.count - 1
    }

    private mutating func floats(_ values: [Float], _ type: String, _ parts: Int, bounds: Bool = false) -> Int {
        var data = Data()
        LoomWireBytes.appendWords(values, to: &data)
        var accessor: Record = ["bufferView": view(data), "componentType": 5126, "count": values.count / parts, "type": type]
        if bounds { (accessor["min"], accessor["max"]) = ([-1, -1, -1], [1, 1, 1]) }
        accessors.append(accessor)
        return accessors.count - 1
    }

    private mutating func sheet(_ side: Int, _ place: Int) -> Record {
        var positions: [Float] = [], normals: [Float] = [], coordinates: [Float] = [], indices: [UInt32] = []
        for y in 0..<side {
            for x in 0..<side {
                let u = Float(x) / Float(side - 1), v = Float(y) / Float(side - 1), height = Float((x * 7 + y * 13 + place) % 32) / 64
                positions += [u * 2 - 1, height, v * 2 - 1]
                normals += [0, 1, 0]
                coordinates += [u, v]
                if x > 0, y > 0 {
                    let corner = UInt32(y * side + x), above = corner - UInt32(side)
                    indices += [above - 1, corner - 1, corner, above - 1, corner, above]
                }
            }
        }
        var data = Data()
        LoomWireBytes.appendWords(indices, to: &data)
        accessors.append(["bufferView": view(data), "componentType": 5125, "count": indices.count, "type": "SCALAR"])
        let order = accessors.count - 1
        return ["attributes": ["POSITION": floats(positions, "VEC3", 3, bounds: true), "NORMAL": floats(normals, "VEC3", 3), "TEXCOORD_0": floats(coordinates, "VEC2", 2)], "indices": order, "material": place]
    }

    static func file(_ looks: [Look], side: Int, masked: Set<Int> = [], strength: Double = 1, color: String, surface: String) throws -> Data {
        var model = Model()
        let paint = try Data(contentsOf: URL(fileURLWithPath: color)), map = try Data(contentsOf: URL(fileURLWithPath: surface))
        let primitives = looks.indices.map { model.sheet(side, $0) }
        let colors = Set(looks.map(\.color)), count = looks.map { max($0.color, $0.normal, $0.gloss, $0.shade) }.max()! + 1
        let images: [Record] = (0..<count).map { ["bufferView": model.view(colors.contains($0) ? paint : map)] }
        let materials: [Record] = looks.enumerated().map { place, look in
            var inner: Record = [:], outer: Record = [:]
            if look.color >= 0 { inner["baseColorTexture"] = ["index": look.color] }
            if look.gloss >= 0 { inner["metallicRoughnessTexture"] = ["index": look.gloss] }
            if look.normal >= 0 { outer["normalTexture"] = ["index": look.normal] }
            if look.shade >= 0 { outer["occlusionTexture"] = ["index": look.shade, "strength": strength] as Record }
            if masked.contains(place) { outer["alphaMode"] = "MASK" }
            outer["pbrMetallicRoughness"] = inner
            return outer
        }
        let root: Record = ["asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]], "nodes": [["mesh": 0]], "meshes": [["primitives": primitives]], "materials": materials,
                            "textures": (0..<count).map { ["source": $0] }, "images": images, "accessors": model.accessors, "bufferViews": model.views, "buffers": [["byteLength": model.bin.count]]]
        var json = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]), body = model.bin
        while json.count % 4 != 0 { json.append(0x20) }
        while body.count % 4 != 0 { body.append(0) }
        var file = Data()
        for word in [0x4654_6C67, 2, UInt32(28 + json.count + body.count), UInt32(json.count), 0x4E4F_534A] as [UInt32] { LoomWireBytes.append(word, to: &file) }
        file.append(json)
        for word in [UInt32(body.count), 0x004E_4942] as [UInt32] { LoomWireBytes.append(word, to: &file) }
        file.append(body)
        guard file.count <= ModelPreviewLimits.standard.maxFileSize else { fatalError("\(file.count) bytes do not fit the app") }
        return file
    }
}

func open(_ file: Data) throws -> Data {
    try GLTFImporter.payload(from: file, options: GLTFImportOptions(limits: .standard)).encoded()
}

func add(_ payload: Data, _ digest: inout Digest) {
    digest.add(payload.count)
    for byte in payload { digest.add(byte) }
}

/// Materials of the Khronos samples FlightHelmet, ABeautifulGame and Sponza: the image of the color, the normals, the gloss and the occlusion. The pictures and the geometry are generated.
let helmet: [Look] = [(2, 0, 1, 1), (2, 0, 1, 1), (5, 3, 4, 4), (8, 6, 7, 7), (11, 9, 10, 10), (14, 12, 13, 13)]
let chess: [Look] = [(2, 0, 1, 1), (5, 3, 4, 4), (8, 6, 7, 7), (11, 9, 10, 10), (14, 12, 13, 13), (-1, 15, 16, -1), (17, 15, 16, 16), (-1, 15, 16, -1), (18, 15, 16, 16),
                     (21, 19, 20, 20), (22, 19, 20, 20), (25, 23, 24, 24), (26, 23, 24, 24), (29, 27, 28, 28), (32, 30, 31, 31)]
let hall: [Look] = [(1, 0, 2, -1), (7, 6, 8, -1), (68, -1, -1, -1), (4, 3, 5, -1), (10, 9, 11, -1), (13, 12, 14, -1), (16, 15, 17, -1), (19, 18, 20, -1), (22, 21, 23, -1), (25, 24, 26, -1),
                    (28, 27, 29, -1), (31, 30, 32, -1), (34, 33, 35, -1), (37, 36, 38, -1), (40, 39, 41, -1), (43, 42, 41, -1), (45, 44, 41, -1), (47, 46, 48, -1), (50, 49, 48, -1), (52, 51, 48, -1),
                    (54, 53, 55, -1), (57, 56, 58, -1), (60, 59, 61, -1), (63, 62, 64, -1), (66, 65, 67, -1)]

try count([
    Workload("open-model-15-png-maps", iterations: 1) {
        let file = try Model.file(helmet, side: 96, color: "color.png", surface: "surface.png")
        return { _ in try open(file) }
    } digest: { add($0, &$1) },

    Workload("open-model-33-jpeg-maps", iterations: 1) {
        let file = try Model.file(chess, side: 165, color: "color.jpg", surface: "surface.jpg")
        return { _ in try open(file) }
    } digest: { add($0, &$1) },

    Workload("open-model-69-small-maps", iterations: 1) {
        let file = try Model.file(hall, side: 88, masked: [0, 3, 20], color: "small-color.jpg", surface: "small-surface.jpg")
        return { _ in try open(file) }
    } digest: { add($0, &$1) },

    Workload("open-model-weaker-occlusion", iterations: 1) {
        let file = try Model.file([(2, 0, 1, 1)], side: 96, strength: 0.5, color: "color.jpg", surface: "surface.jpg")
        return { _ in try open(file) }
    } digest: { add($0, &$1) },

    Workload("open-model-3-maps", iterations: 1) {
        let file = try Model.file([(2, 0, 1, 1)], side: 96, color: "color.jpg", surface: "surface.jpg")
        return { _ in try open(file) }
    } digest: { add($0, &$1) },

    Workload("open-model-without-pictures", iterations: 5) {
        let file = try Model.file([(-1, -1, -1, -1)], side: 8, color: "small-color.jpg", surface: "small-surface.jpg")
        return { _ in try open(file) }
    } digest: { add($0, &$1) },
])
