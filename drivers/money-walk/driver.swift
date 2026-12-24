import Foundation
@testable import LoomCore

func sticker(_ pack: Int, _ index: Int) -> Value {
    var r: [String: Value] = [:]
    r["id"] = .string("\(pack * 1000 + index)")
    r["token"] = .int(pack * 1000 + index)
    r["premium"] = .bool(index % 20 == 0)
    r["w"] = 512
    r["h"] = .int(index % 5 == 0 ? 400 : 512)
    r["label"] = "🔥"
    r["set"] = true
    r["staticSticker"] = false
    r["animatedSticker"] = true
    r["animated"] = true
    return .record(LoomRecord(r))
}

func rows(_ packs: Int, _ size: Int) -> Value {
    var out: [Value] = []
    for pack in 0..<packs {
        let header: Value = ["id": .string("pack.\(pack)"), "cellPrefix": "cell", "kind": "pack", "packId": .string("p\(pack)"), "title": "Pack", "installed": true]
        out.append(["id": .string("h.\(pack)"), "height": 35, "section": header])
        for line in 0..<(size + 4) / 5 {
            let cells = (line * 5..<min(size, line * 5 + 5)).map { sticker(pack, $0) }
            out.append(["id": .string("l.\(pack).\(line)"), "height": 65, "section": header, "cells": .list(cells)])
        }
    }
    return .list(out)
}


func inside(_ items: [Value], _ budget: inout Int, _ depth: Int) -> Bool {
    let count = items.count
    guard count > 0 else { return true }
    budget -= count
    guard depth > 0, budget >= 0 else { return false }
    for i in 0..<count {
        switch items[i] {
        case let .list(inner): if !inside(inner, &budget, depth - 1) { return false }
        case let .record(inner): if !inside(inner.values, &budget, depth - 1) { return false }
        default: break
        }
    }
    return true
}

func spanned(_ items: [Value], _ budget: inout Int, _ depth: Int) -> Bool {
    let view = items.span
    guard !view.isEmpty else { return true }
    budget -= view.count
    guard depth > 0, budget >= 0 else { return false }
    for i in view.indices where view[i].isCollection {
        switch view[i] {
        case let .list(inner): if !spanned(inner, &budget, depth - 1) { return false }
        case let .record(inner): if !spanned(inner.values, &budget, depth - 1) { return false }
        default: break
        }
    }
    return true
}

func walk(_ name: String, _ packs: Int, _ size: Int, _ count: @escaping (Value) -> Int) -> Workload {
    Workload("\(name)-\(packs)x\(size)", iterations: 10) {
        let value = rows(packs, size)
        return { _ in count(value) }
    } digest: { $1.add($0) }
}

func used(_ value: Value, _ body: ([Value], inout Int, Int) -> Bool) -> Int {
    var budget = LoomRuntimeLimits.valueNodes - 1
    guard case let .list(items) = value, body(items, &budget, LoomRuntimeLimits.valueDepth) else { return -1 }
    return LoomRuntimeLimits.valueNodes - budget
}

var workloads: [Workload] = []
for (packs, size) in [(100, 60), (30, 40)] {
    workloads.append(walk("today", packs, size) { LoomRuntimeLimits.consumed($0) })
    workloads.append(walk("indexed", packs, size) { used($0) { inside($0, &$1, $2) } })
    workloads.append(walk("spanned", packs, size) { used($0) { spanned($0, &$1, $2) } })
}
try count(workloads)
