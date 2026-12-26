import AppWiring
import ChatCore
import EntertainmentUI
import Foundation
import FoundationUtils
import InAppSettings
@testable import InputDataUI
import LoomCore
import LoomNavigation
@_spi(LoomDesktop) import LoomUI
import LoomSignalBridge
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest

final class GifTabMeasureTests: WiringTestCase {
    private struct Shown: Equatable { var pictures = 0, players = 0 }

    private func cpu(_ clock: clockid_t) -> Double {
        var time = timespec()
        clock_gettime(clock, &time)
        return Double(time.tv_sec) * 1e6 + Double(time.tv_nsec) / 1e3
    }

    private func turn(_ seconds: Double) {
        let limit = Date(timeIntervalSinceNow: seconds)
        repeat { RunLoop.main.run(until: limit) } while Date() < limit
    }

    private func shown(in view: LoomHostView) -> Shown {
        var found = Shown()
        func look(_ layer: SimpleLayer) {
            if layer is LoomVideoLayer { found.players += 1 } else if layer.contents is LoomPixelImage { found.pictures += 1 }
            layer.sublayers?.forEach(look)
        }
        for child in view.subviews {
            if let host = child as? LoomLayerView { look(host.hosted) } else if let layer = child.layer { look(layer) }
            let deeper = shown(in: child)
            (found.pictures, found.players) = (found.pictures + deeper.pictures, found.players + deeper.players)
        }
        return found
    }

    private func gif(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 1, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: "video/mp4", size: 1, attributes: [.Animated, .ImageSize(size: PixelDimensions(width: 320, height: 240))], alternativeRepresentations: [])
    }

    func testMeasure() throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let context = try account(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        let picker = StickersPanelChat(), interactions = EntertainmentInteractions(.gifs, peerId: context.peerId)
        let rows = 30, gifs = (1 ... Int64(rows * 3)).map(gif), size = CGSize(width: 114, height: 98)
        let saved = try gifs.map { OrderedItemListEntry(id: RecentMediaItemId($0.fileId).rawValue, contents: try XCTUnwrap(CodableEntry(RecentMediaItem($0)))) }
        _ = context.account.postbox.transaction { $0.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, items: saved) }.start()
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 0), imageSize: CGSize(width: 320, height: 240).aspectFilled(size), boundingSize: size)
        func keepThumbnails() throws {
            for scale in [1, 2] {
                let image = try picture(width: 114 * scale, height: 98 * scale)
                for file in gifs { cacheMedia(TransformImageResult(image, true), media: file, arguments: arguments, scale: CGFloat(scale)) }
            }
        }
        picker.update(interactions: interactions, chatInteraction: chat)
        AppData.install(libraries, backend: AppData.backend { nil })
        let page = try XCTUnwrap(LoomScreens.controller("entertainment.gifs", context: context, native: ["chat": picker]) as? LoomScreenController)
        page.libraries = page.libraries.map(libraries.merged) ?? libraries
        page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 350, height: 350))
        window.makeKeyAndOrderFront(nil)
        window.root.addSubview(page.view)
        page.handle("willAppear")
        waitUntil("The saved GIFs are shown") { (page.slotValue("saved") ?? .null) != ["items": []] }
        page.handle("appear")
        try keepThumbnails()
        turn(0.5)
        let view = try XCTUnwrap(page.loomView), grid = try XCTUnwrap(view.element(id: "grid")), row = CGFloat(101)
        let steps = Int((grid.contentSize.height - grid.frame.height) / row)
        XCTAssertGreaterThan(steps, 15)
        let still = shown(in: view)
        print("SHOWN pictures=\(still.pictures) players=\(still.players) steps=\(steps) scale=\(window.backingScaleFactor)")

        func sample(_ name: String, cells: Int, _ work: () -> Void, _ wait: Double) {
            let all = cpu(CLOCK_PROCESS_CPUTIME_ID), main = cpu(CLOCK_THREAD_CPUTIME_ID)
            work()
            let call = cpu(CLOCK_THREAD_CPUTIME_ID)
            if wait >= 0 { turn(wait) }
            print("SAMPLE \(name) cells=\(cells) call=\(call - main) main=\(cpu(CLOCK_THREAD_CPUTIME_ID) - main) process=\(cpu(CLOCK_PROCESS_CPUTIME_ID) - all)")
        }
        func pass(_ name: String, _ wait: Double, measured: Bool = true) throws {
            try keepThumbnails()
            var least = Shown(pictures: .max, players: .max), most = Shown()
            for step in Array(1 ... steps) + (0 ..< steps).reversed() {
                let move = { _ = view.scroll(id: "grid", toOffset: CGFloat(step) * row, animated: false) }
                if measured { sample(name, cells: 3, move, wait) } else { move(); turn(max(wait, 0)) }
                let now = shown(in: view)
                least = Shown(pictures: min(least.pictures, now.pictures), players: min(least.players, now.players))
                most = Shown(pictures: max(most.pictures, now.pictures), players: max(most.players, now.players))
            }
            print("SEEN \(name) pictures=\(least.pictures)...\(most.pictures) players=\(least.players)...\(most.players)")
        }
        try pass("scroll", 0.07, measured: false)
        for _ in 0 ..< 6 { try pass("scroll", 0.07) }
        for _ in 0 ..< 20 { try pass("fling", 0) }
        _ = view.scroll(id: "grid", toOffset: 0, animated: false)
        try keepThumbnails()
        turn(0.3)
        let playing = shown(in: view), cells = playing.pictures
        XCTAssertGreaterThan(cells, 0)
        XCTAssertGreaterThan(playing.players, 0)
        for _ in 0 ..< 60 {
            sample("pause", cells: cells, { window.isMiniaturized = true }, 0.02)
            sample("resume", cells: cells, { window.isMiniaturized = false }, 0.07)
        }
        print("SEEN resume \(shown(in: view))")
        var gone = Shown()
        for _ in 0 ..< 60 {
            sample("leave", cells: cells, { page.view.removeFromSuperview() }, 0.02)
            gone = shown(in: view)
            sample("return", cells: cells, { window.root.addSubview(page.view) }, 0.07)
        }
        print("SEEN leave \(gone)")
        print("SEEN return \(shown(in: view))")
        page.view.removeFromSuperview()
        print("DONE")
    }
}
