import Foundation
import LoomGLTF
import LoomModelPayload

func file(_ path: String) -> URL { URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(path) }

func options(_ side: Int, folder: String? = nil) -> GLTFImportOptions {
    var limits = ModelPreviewLimits.standard
    limits.maxTextureDimension = side
    return GLTFImportOptions(limits: limits) { name in folder.flatMap { try? Data(contentsOf: file($0 + "/" + name)) } }
}

func add(_ payload: ModelPreviewPayload, _ digest: inout Digest) {
    digest.add(payload.textures.count)
    for texture in payload.textures {
        digest.add(texture.width)
        digest.add(texture.height)
        for byte in texture.pixels { digest.add(byte) }
    }
    for byte in payload.encoded() { digest.add(byte) }
}

func number(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

func picture(_ path: String, isMetal: Bool) throws -> Data {
    let png = try Data(contentsOf: file(path))
    var body = Data()
    for value in [0, 0, 0, 1, 0, 0, 0, 1, 0] as [Float] { body += number(Int(value.bitPattern)) }
    for value in [0, 0, 1, 0, 0, 1] as [Float] { body += number(Int(value.bitPattern)) }
    let start = body.count
    body += png
    while body.count % 4 != 0 { body.append(0) }
    let json = """
    {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0,"TEXCOORD_0":1},"material":0}]}],\
    "materials":[{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}\(isMetal ? ",\"metallicRoughnessTexture\":{\"index\":0}" : "")}}],"textures":[{"source":0}],"images":[{"bufferView":2,"mimeType":"image/png"}],\
    "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1,0]},{"bufferView":1,"componentType":5126,"count":3,"type":"VEC2"}],\
    "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":24},{"buffer":0,"byteOffset":\(start),"byteLength":\(png.count)}],"buffers":[{"byteLength":\(body.count)}]}
    """
    var text = Data(json.utf8)
    while text.count % 4 != 0 { text.append(0x20) }
    return Data([0x67, 0x6C, 0x54, 0x46] + number(2) + number(28 + text.count + body.count) + number(text.count) + number(0x4E4F534A)) + text + Data(number(body.count) + number(0x004E4942)) + body
}

func model(_ name: String, _ path: String, side: Int, isMetal: Bool = false) -> Workload {
    Workload("\(name) \(side)", iterations: 1) {
        let data = try picture(path, isMetal: isMetal), options = options(side)
        return { _ in try GLTFImporter.payload(from: data, options: options) }
    } digest: { payload, digest in add(payload, &digest) }
}

func sample(_ name: String, _ path: String, side: Int) -> Workload {
    Workload("\(name) \(side)", iterations: 1) {
        let folder = path.contains("/") ? String(path.prefix { $0 != "/" }) : nil
        let data = try Data(contentsOf: file(path)), options = options(side, folder: folder)
        return { _ in try GLTFImporter.payload(from: data, options: options) }
    } digest: { payload, digest in add(payload, &digest) }
}

try count([
    model("icon 1024", "Logo_1024.png", side: 1024),
    model("icon 1024", "Logo_1024.png", side: 512),
    model("icon 1024", "Logo_1024.png", side: 256),
    model("icon 1024 with metal map", "Logo_1024.png", side: 512, isMetal: true),
    model("screenshot 2880x1776", "editor-after-diag-day.png", side: 1024),
    model("screenshot 2880x1776", "editor-after-diag-day.png", side: 512),
    sample("WaterBottle PNG", "WaterBottle.glb", side: 1024),
    sample("WaterBottle PNG", "WaterBottle.glb", side: 512),
    sample("Avocado PNG", "Avocado.glb", side: 512),
    sample("ChronographWatch WebP", "glTF-WEBP/ChronographWatch.gltf", side: 512),
    sample("CesiumMan JPEG", "CesiumMan.glb", side: 512),
    sample("Fox PNG", "Fox.glb", side: 512),
    sample("Fox PNG", "Fox.glb", side: 1024),
])
