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
    private struct Shown { var pictures: [ObjectIdentifier: SimpleLayer] = [:], players = 0 }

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
            if layer is LoomVideoLayer { found.players += 1 } else if layer.contents is LoomPixelImage { found.pictures[ObjectIdentifier(layer)] = layer }
            layer.sublayers?.forEach(look)
        }
        for child in view.subviews {
            if let host = child as? LoomLayerView { look(host.hosted) } else if let layer = child.layer { look(layer) }
            let deeper = shown(in: child)
            (found.pictures, found.players) = (found.pictures.merging(deeper.pictures) { $1 }, found.players + deeper.players)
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
        let rows = 120, gifs = (1 ... Int64(rows * 3)).map(gif), size = CGSize(width: 114, height: 98)
        let saved = try gifs.map { OrderedItemListEntry(id: RecentMediaItemId($0.fileId).rawValue, contents: try XCTUnwrap(CodableEntry(RecentMediaItem($0)))) }
        _ = context.account.postbox.transaction { $0.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, items: saved) }.start()
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 0), imageSize: CGSize(width: 320, height: 240).aspectFilled(size), boundingSize: size)
        let scale = window.backingScaleFactor, images = try gifs.map { _ in try picture(width: Int(114 * scale), height: Int(98 * scale)) }
        func keepThumbnails(around row: Int) {
            for index in max(0, row - 25) * 3 ..< min(rows, row + 30) * 3 {
                var isKept = false
                _ = cachedMedia(media: gifs[index], arguments: arguments, scale: scale).start(next: { isKept = $0?.image != nil })
                if !isKept { cacheMedia(TransformImageResult(images[index], true), media: gifs[index], arguments: arguments, scale: scale) }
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
        keepThumbnails(around: 0)
        turn(0.5)
        let view = try XCTUnwrap(page.loomView), grid = try XCTUnwrap(view.element(id: "grid")), row = CGFloat(101)
        let steps = Int((grid.contentSize.height - grid.frame.height) / row)
        XCTAssertGreaterThan(steps, 100)
        let order = Array(1 ... steps) + (0 ..< steps).reversed()

        func sample(_ name: String, _ index: Int, _ work: () -> Void, _ wait: Double) {
            let all = cpu(CLOCK_PROCESS_CPUTIME_ID), main = cpu(CLOCK_THREAD_CPUTIME_ID)
            work()
            let call = cpu(CLOCK_THREAD_CPUTIME_ID)
            turn(wait)
            let mainEnd = cpu(CLOCK_THREAD_CPUTIME_ID), allEnd = cpu(CLOCK_PROCESS_CPUTIME_ID)
            print("SAMPLE \(name) step=\(index) call=\(call - main) main=\(mainEnd - main) process=\(allEnd - all)")
        }
        func move(to step: Int) { _ = view.scroll(id: "grid", toOffset: CGFloat(step) * row, animated: false) }
        func pass(_ name: String, _ wait: Double) {
            for (index, step) in order.enumerated() {
                keepThumbnails(around: step)
                sample(name, index, { move(to: step) }, wait)
            }
        }
        func rest() {
            move(to: 0)
            keepThumbnails(around: 0)
            turn(6)
        }
        pass("warm", 0.07)
        for _ in 0 ..< 3 { pass("scroll", 0.07) }
        for _ in 0 ..< 8 { pass("fling", 0) }
        rest()
        for index in 0 ..< 150 {
            sample("pause", index, { window.isMiniaturized = true }, 0.02)
            sample("resume", index, { window.isMiniaturized = false }, 0.07)
        }
        for index in 0 ..< 150 {
            sample("leave", index, { page.view.removeFromSuperview() }, 0.02)
            sample("return", index, { window.root.addSubview(page.view) }, 0.07)
        }

        func look(_ name: String) -> Shown {
            let now = shown(in: view)
            print("SEEN \(name) pictures=\(now.pictures.count) players=\(now.players)")
            return now
        }
        let playing = look("return")
        XCTAssertGreaterThan(playing.pictures.count, 0)
        XCTAssertGreaterThan(playing.players, 0)
        window.isMiniaturized = true
        turn(0.02)
        _ = look("pause")
        window.isMiniaturized = false
        turn(0.07)
        _ = look("resume")
        page.view.removeFromSuperview()
        turn(0.02)
        XCTAssertEqual(look("leave").players, 0)
        window.root.addSubview(page.view)
        rest()
        for (name, wait) in [("scroll", 0.07), ("fling", 0)] {
            var before = shown(in: view), least = (Int.max, Int.max), most = (0, 0)
            for (index, step) in order.enumerated() {
                keepThumbnails(around: step)
                move(to: step)
                turn(wait)
                let now = shown(in: view)
                print("MADE \(name) step=\(index) gifs=\(now.pictures.keys.filter { before.pictures[$0] == nil }.count)")
                least = (min(least.0, now.pictures.count), min(least.1, now.players))
                most = (max(most.0, now.pictures.count), max(most.1, now.players))
                before = now
            }
            print("SEEN \(name) pictures=\(least.0)...\(most.0) players=\(least.1)...\(most.1)")
        }
        page.view.removeFromSuperview()
        print("DONE")
    }
}
