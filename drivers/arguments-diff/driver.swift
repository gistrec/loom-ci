import Foundation
@testable import LoomCompiler
@testable import LoomCore

// Runs the same documents and the same events on both commits. Every line that this prints is compared as text.

/// `String(describing:)` leaves out the keys of a record.
func plain(_ value: Value?) -> String {
    guard let value else { return "none" }
    if case let .record(record) = value { return "{" + zip(record.keys, record.values).map { "\($0):\(plain($1))" }.joined(separator: ",") + "}" }
    if case let .list(items) = value { return "[" + items.map { plain($0) }.joined(separator: ",") + "]" }
    // The handle of a timer is random.
    if case let .string(text) = value, text.hasPrefix("loom-timer:") { return "timer" }
    return String(describing: value).replacing("LoomCore.Value.", with: "")
}
func plain(_ values: [Value]) -> String { values.map { plain($0) }.joined(separator: " ") }

final class Line {
    func s(_ name: String, _ a: Value, _ b: Value) { if a != b { text += " \(name)=\(plain(a))" } }
    var text = ""
    func s<T: Equatable>(_ name: String, _ a: T, _ b: T) { if a != b { text += " \(name)=\(String(describing: a))" } }
    func s<T>(_ name: String, _ a: T, _ b: T) {
        let x = String(describing: a)
        if x != String(describing: b) { text += " \(name)=\(x)" }
    }
}

let blank = Style()
func described(_ a: Style) -> String {
    let b = blank
    let line = Line()
    line.first(a, b)
    line.second(a, b)
    line.third(a, b)
    return line.text
}
extension Line {
    func first(_ a: Style, _ b: Style) {
    s("tint", a.tint, b.tint)
    s("borderColor", a.borderColor, b.borderColor)
    s("borderWidth", a.borderWidth, b.borderWidth)
    s("shadow", a.shadow, b.shadow)
    s("minValue", a.minValue, b.minValue)
    s("maxValue", a.maxValue, b.maxValue)
    s("placeholder", a.placeholder, b.placeholder)
    s("columns", a.columns, b.columns)
    s("onChange", a.onChange == nil ? "-" : "set", b.onChange == nil ? "-" : "set")
    s("onMenu", a.onMenu == nil ? "-" : "set", b.onMenu == nil ? "-" : "set")
    s("onLink", a.onLink == nil ? "-" : "set", b.onLink == nil ? "-" : "set")
    s("markdown", a.markdown, b.markdown)
    s("spans", a.spans, b.spans)
    s("rich", a.rich, b.rich)
    s("contentMode", a.contentMode, b.contentMode)
    s("crossfade", a.crossfade, b.crossfade)
    s("crossfadesHosted", a.crossfadesHosted, b.crossfadesHosted)
    s("counter", a.counter, b.counter)
    s("counterCount", a.counterCount, b.counterCount)
    s("counterKerned", a.counterKerned, b.counterKerned)
    s("counterReversed", a.counterReversed, b.counterReversed)
    s("roll", a.roll, b.roll)
    s("alongPath", a.alongPath, b.alongPath)
    s("markdownInk", a.markdownInk, b.markdownInk)
    s("markdownLink", a.markdownLink, b.markdownLink)
    s("markdownLinkInk", a.markdownLinkInk, b.markdownLinkInk)
    s("animation", a.animation, b.animation)
    s("offsetX", a.offsetX, b.offsetX)
    s("offsetY", a.offsetY, b.offsetY)
    s("scale", a.scale, b.scale)
    s("scaleX", a.scaleX, b.scaleX)
    s("scaleY", a.scaleY, b.scaleY)
    s("colorCurve", a.colorCurve, b.colorCurve)
    s("contentTransition", a.contentTransition, b.contentTransition)
    s("pushesContent", a.pushesContent, b.pushesContent)
    s("drawsInFrame", a.drawsInFrame, b.drawsInFrame)
    s("placeholderLines", a.placeholderLines, b.placeholderLines)
    s("rotation", a.rotation, b.rotation)
    s("id", a.id, b.id)
    s("accessibilityLabel", a.accessibilityLabel, b.accessibilityLabel)
    s("accessibilityRole", a.accessibilityRole, b.accessibilityRole)
    s("accessibilityValue", a.accessibilityValue, b.accessibilityValue)
    s("accessibilityHelp", a.accessibilityHelp, b.accessibilityHelp)
    s("accessibilityUnclippedFrame", a.accessibilityUnclippedFrame, b.accessibilityUnclippedFrame)
    s("accessibilitySelected", a.accessibilitySelected, b.accessibilitySelected)
    s("animationCurve", a.animationCurve, b.animationCurve)
    s("animationAppear", a.animationAppear, b.animationAppear)
    s("keyframes", a.keyframes, b.keyframes)
    s("matchedGeometry", a.matchedGeometry, b.matchedGeometry)
    s("onDrag", a.onDrag == nil ? "-" : "set", b.onDrag == nil ? "-" : "set")
    s("firstLineIndent", a.firstLineIndent, b.firstLineIndent)
    s("kerning", a.kerning, b.kerning)
    s("glyphRange", a.glyphRange, b.glyphRange)
    s("truncation", a.truncation, b.truncation)
    s("checkmark", a.checkmark, b.checkmark)
    s("hardEdges", a.hardEdges, b.hardEdges)
    s("hold", a.hold, b.hold)
    s("smoothFonts", a.smoothFonts, b.smoothFonts)
    s("gridMode", a.gridMode, b.gridMode)
    s("rowSpacing", a.rowSpacing, b.rowSpacing)
    s("minCellWidth", a.minCellWidth, b.minCellWidth)
    s("cellHeight", a.cellHeight, b.cellHeight)
    s("glassWave", a.glassWave, b.glassWave)
    s("glassGroup", a.glassGroup, b.glassGroup)
    s("blobs", a.blobs, b.blobs)
    s("linear", a.linear, b.linear)
    s("playback", a.playback, b.playback)
    s("offTint", a.offTint, b.offTint)
    s("disabledTint", a.disabledTint, b.disabledTint)
    s("reveal", a.reveal, b.reveal)
    s("loadMore", a.loadMore, b.loadMore)
    s("scrollBinding", a.scrollBinding, b.scrollBinding)
    s("geometryBinding", a.geometryBinding, b.geometryBinding)
    s("menuPoint", a.menuPoint, b.menuPoint)
    s("tapPoint", a.tapPoint, b.tapPoint)
    s("hoverPoint", a.hoverPoint, b.hoverPoint)
    s("onReveal", a.onReveal == nil ? "-" : "set", b.onReveal == nil ? "-" : "set")
    s("onMove", a.onMove == nil ? "-" : "set", b.onMove == nil ? "-" : "set")
    s("transition", a.transition, b.transition)
    s("zIndex", a.zIndex, b.zIndex)
    s("aspect", a.aspect, b.aspect)
    s("strikethrough", a.strikethrough, b.strikethrough)
    s("underline", a.underline, b.underline)
    s("legacyStrike", a.legacyStrike, b.legacyStrike)
    s("selectable", a.selectable, b.selectable)
    s("selectWhole", a.selectWhole, b.selectWhole)
    s("priority", a.priority, b.priority)
    s("pressColor", a.pressColor, b.pressColor)
    s("tapOnPress", a.tapOnPress, b.tapOnPress)
    s("moveDisabled", a.moveDisabled, b.moveDisabled)
    s("pressScale", a.pressScale, b.pressScale)
    s("hoverColor", a.hoverColor, b.hoverColor)
    s("ripple", a.ripple, b.ripple)
    s("pressOpacity", a.pressOpacity, b.pressOpacity)
    s("onLongPress", a.onLongPress == nil ? "-" : "set", b.onLongPress == nil ? "-" : "set")
    s("onSwipe", a.onSwipe == nil ? "-" : "set", b.onSwipe == nil ? "-" : "set")
    s("onHover", a.onHover == nil ? "-" : "set", b.onHover == nil ? "-" : "set")
    s("onRemove", a.onRemove == nil ? "-" : "set", b.onRemove == nil ? "-" : "set")
    }
}
extension Line {
    func second(_ a: Style, _ b: Style) {
    s("onScrub", a.onScrub == nil ? "-" : "set", b.onScrub == nil ? "-" : "set")
    s("onPage", a.onPage == nil ? "-" : "set", b.onPage == nil ? "-" : "set")
    s("hoverImage", a.hoverImage, b.hoverImage)
    s("pressImage", a.pressImage, b.pressImage)
    s("hoverTint", a.hoverTint, b.hoverTint)
    s("pressTint", a.pressTint, b.pressTint)
    s("cursor", a.cursor, b.cursor)
    s("tooltip", a.tooltip, b.tooltip)
    s("hasStateContent", a.hasStateContent, b.hasStateContent)
    s("onDrop", a.onDrop == nil ? "-" : "set", b.onDrop == nil ? "-" : "set")
    s("onDropHover", a.onDropHover == nil ? "-" : "set", b.onDropHover == nil ? "-" : "set")
    s("onDoubleTap", a.onDoubleTap == nil ? "-" : "set", b.onDoubleTap == nil ? "-" : "set")
    s("onTextAction", a.onTextAction == nil ? "-" : "set", b.onTextAction == nil ? "-" : "set")
    s("onMagnify", a.onMagnify == nil ? "-" : "set", b.onMagnify == nil ? "-" : "set")
    s("onRotate", a.onRotate == nil ? "-" : "set", b.onRotate == nil ? "-" : "set")
    s("onPress", a.onPress == nil ? "-" : "set", b.onPress == nil ? "-" : "set")
    s("onScroll", a.onScroll == nil ? "-" : "set", b.onScroll == nil ? "-" : "set")
    s("onLook", a.onLook == nil ? "-" : "set", b.onLook == nil ? "-" : "set")
    s("onFocus", a.onFocus == nil ? "-" : "set", b.onFocus == nil ? "-" : "set")
    s("dropKinds", a.dropKinds, b.dropKinds)
    s("justify", a.justify, b.justify)
    s("minWidth", a.minWidth, b.minWidth)
    s("minHeight", a.minHeight, b.minHeight)
    s("steps", a.steps, b.steps)
    s("markers", a.markers, b.markers)
    s("gradient", a.gradient, b.gradient)
    s("shadowStyle", a.shadowStyle, b.shadowStyle)
    s("blur", a.blur, b.blur)
    s("rotation3D", a.rotation3D, b.rotation3D)
    s("pointerTransform", a.pointerTransform, b.pointerTransform)
    s("alphaMorphology", a.alphaMorphology, b.alphaMorphology)
    s("mask", a.mask, b.mask)
    s("pathData", a.pathData, b.pathData)
    s("shader", a.shader, b.shader)
    s("physics", a.physics, b.physics)
    s("body", a.body, b.body)
    s("joint", a.joint, b.joint)
    s("scene3d", a.scene3d, b.scene3d)
    s("node3d", a.node3d, b.node3d)
    s("panel3d", a.panel3d, b.panel3d)
    s("game", a.game, b.game)
    s("sound", a.sound, b.sound)
    s("audio", a.audio, b.audio)
    s("snapshotSource", a.snapshotSource, b.snapshotSource)
    s("particles", a.particles, b.particles)
    s("replicate", a.replicate, b.replicate)
    s("transform", a.transform, b.transform)
    s("anchor", a.anchor, b.anchor)
    s("blend", a.blend, b.blend)
    s("sampling", a.sampling, b.sampling)
    s("backdrop", a.backdrop, b.backdrop)
    s("stroke", a.stroke, b.stroke)
    s("dash", a.dash, b.dash)
    s("lineCap", a.lineCap, b.lineCap)
    s("lineJoin", a.lineJoin, b.lineJoin)
    s("fillRule", a.fillRule, b.fillRule)
    s("speed", a.speed, b.speed)
    s("timeOffset", a.timeOffset, b.timeOffset)
    s("beginTime", a.beginTime, b.beginTime)
    s("scrub", a.scrub, b.scrub)
    s("rasterize", a.rasterize, b.rasterize)
    s("pixelCenter", a.pixelCenter, b.pixelCenter)
    s("fractionalFrame", a.fractionalFrame, b.fractionalFrame)
    s("layoutDirection", a.layoutDirection, b.layoutDirection)
    s("flipsForRightToLeft", a.flipsForRightToLeft, b.flipsForRightToLeft)
    s("roundCenter", a.roundCenter, b.roundCenter)
    s("ceilShares", a.ceilShares, b.ceilShares)
    s("aboveNatives", a.aboveNatives, b.aboveNatives)
    s("aboveNativesInScroll", a.aboveNativesInScroll, b.aboveNativesInScroll)
    s("belowNatives", a.belowNatives, b.belowNatives)
    s("scrollIndicators", a.scrollIndicators, b.scrollIndicators)
    s("bendsBottom", a.bendsBottom, b.bendsBottom)
    s("yieldsToControls", a.yieldsToControls, b.yieldsToControls)
    s("declinesFocus", a.declinesFocus, b.declinesFocus)
    s("dragThreshold", a.dragThreshold, b.dragThreshold)
    s("longPressDelay", a.longPressDelay, b.longPressDelay)
    s("onAppear", a.onAppear == nil ? "-" : "set", b.onAppear == nil ? "-" : "set")
    s("onDisappear", a.onDisappear == nil ? "-" : "set", b.onDisappear == nil ? "-" : "set")
    s("flightSource", a.flightSource, b.flightSource)
    s("flightTarget", a.flightTarget, b.flightTarget)
    s("rowPin", a.rowPin, b.rowPin)
    s("onFlight", a.onFlight == nil ? "-" : "set", b.onFlight == nil ? "-" : "set")
    s("embedState", a.embedState, b.embedState)
    s("symbol", a.symbol, b.symbol)
    s("skipsTab", a.skipsTab, b.skipsTab)
    s("busy", a.busy, b.busy)
    s("hitThrough", a.hitThrough, b.hitThrough)
    s("roundHit", a.roundHit, b.roundHit)
    s("holdsFirst", a.holdsFirst, b.holdsFirst)
    s("linearGray", a.linearGray, b.linearGray)
    s("originalColors", a.originalColors, b.originalColors)
    s("greyTint", a.greyTint, b.greyTint)
    s("windowPointerPress", a.windowPointerPress, b.windowPointerPress)
    s("caretColor", a.caretColor, b.caretColor)
    s("morphRadius", a.morphRadius, b.morphRadius)
    s("alignsOverflow", a.alignsOverflow, b.alignsOverflow)
    s("stripWheel", a.stripWheel, b.stripWheel)
    s("blocksPaging", a.blocksPaging, b.blocksPaging)
    }
}
extension Line {
    func third(_ a: Style, _ b: Style) {
    s("swallowsScroll", a.swallowsScroll, b.swallowsScroll)
    s("controlled", a.controlled, b.controlled)
    s("overlapping", a.overlapping, b.overlapping)
    s("fit", a.fit, b.fit)
    s("glassSize", a.glassSize, b.glassSize)
    s("compact", a.compact, b.compact)
    s("margin", a.margin, b.margin)
    s("widthPercent", a.widthPercent, b.widthPercent)
    s("heightPercent", a.heightPercent, b.heightPercent)
    s("corners", a.corners, b.corners)
    s("borderSides", a.borderSides, b.borderSides)
    s("contentInsets", a.contentInsets, b.contentInsets)
    s("scrollerInsets", a.scrollerInsets, b.scrollerInsets)
    s("alignSelf", a.alignSelf, b.alignSelf)
    s("hasBoxShape", a.hasBoxShape, b.hasBoxShape)
    s("progress", a.progress, b.progress)
    s("progressUpdateID", a.progressUpdateID, b.progressUpdateID)
    s("finishRingFadeOnUpdate", a.finishRingFadeOnUpdate, b.finishRingFadeOnUpdate)
    s("pager", a.pager, b.pager)
    s("elastic", a.elastic, b.elastic)
    s("position", a.position, b.position)
    s("lineWidth", a.lineWidth, b.lineWidth)
    s("knob", a.knob, b.knob)
    s("origin", a.origin, b.origin)
    s("step", a.step, b.step)
    s("accessibilityAction", a.accessibilityAction, b.accessibilityAction)
    s("accessibilityActions", a.accessibilityActions, b.accessibilityActions)
    s("onAccessibilityAction", a.onAccessibilityAction == nil ? "-" : "set", b.onAccessibilityAction == nil ? "-" : "set")
    s("onAccessibilityPress", a.onAccessibilityPress == nil ? "-" : "set", b.onAccessibilityPress == nil ? "-" : "set")
    s("onAccessibilityAdjust", a.onAccessibilityAdjust == nil ? "-" : "set", b.onAccessibilityAdjust == nil ? "-" : "set")
    s("twist", a.twist, b.twist)
    s("clockwise", a.clockwise, b.clockwise)
    s("vertical", a.vertical, b.vertical)
    s("cancelIcon", a.cancelIcon, b.cancelIcon)
    s("iconOffset", a.iconOffset, b.iconOffset)
    s("inset", a.inset, b.inset)
    s("cutout", a.cutout, b.cutout)
    s("badge", a.badge, b.badge)
    s("animated", a.animated, b.animated)
    s("force", a.force, b.force)
    s("loading", a.loading, b.loading)
    s("chartType", a.chartType, b.chartType)
    s("series", a.series, b.series)
    s("axisX", a.axisX, b.axisX)
    s("chartRange", a.chartRange, b.chartRange)
    s("chartVisible", a.chartVisible, b.chartVisible)
    s("chartOptions", a.chartOptions, b.chartOptions)
    s("chartRangeBinding", a.chartRangeBinding, b.chartRangeBinding)
    s("chartVisibleBinding", a.chartVisibleBinding, b.chartVisibleBinding)
    s("onZoom", a.onZoom == nil ? "-" : "set", b.onZoom == nil ? "-" : "set")
    s("onZoomOut", a.onZoomOut == nil ? "-" : "set", b.onZoomOut == nil ? "-" : "set")
    s("maskContent", a.maskContent, b.maskContent)
    s("preventsCapture", a.preventsCapture, b.preventsCapture)
    s("hidesBackface", a.hidesBackface, b.hidesBackface)
    s("cube", a.cube, b.cube)
    s("hasEffects", a.hasEffects, b.hasEffects)
    s("hasNonShapeEffects", a.hasNonShapeEffects, b.hasNonShapeEffects)
    s("hasSurface", a.hasSurface, b.hasSurface)
    s("flightTargetId", a.flightTargetId, b.flightTargetId)
    s("needsLayer", a.needsLayer, b.needsLayer)
    s("stepCount", a.stepCount, b.stepCount)
    s("stepsTitled", a.stepsTitled, b.stepsTitled)
    s("secure", a.secure, b.secure)
    s("limit", a.limit, b.limit)
    s("secretField", a.secretField, b.secretField)
    s("secretText", a.secretText, b.secretText)
    s("secretFormat", a.secretFormat, b.secretFormat)
    s("allow", a.allow, b.allow)
    s("prefix", a.prefix, b.prefix)
    s("suffix", a.suffix, b.suffix)
    s("contentType", a.contentType, b.contentType)
    s("rawText", a.rawText, b.rawText)
    s("text", a.text, b.text)
    s("spacing", a.spacing, b.spacing)
    s("align", a.align, b.align)
    s("padding", a.padding, b.padding)
    s("width", a.width, b.width)
    s("height", a.height, b.height)
    s("maxWidth", a.maxWidth, b.maxWidth)
    s("maxHeight", a.maxHeight, b.maxHeight)
    s("grow", a.grow, b.grow)
    s("background", a.background, b.background)
    s("foreground", a.foreground, b.foreground)
    s("cornerRadius", a.cornerRadius, b.cornerRadius)
    s("opacity", a.opacity, b.opacity)
    s("font", a.font, b.font)
    s("fontSet", a.fontSet, b.fontSet)
    s("lineLimit", a.lineLimit, b.lineLimit)
    s("textAlign", a.textAlign, b.textAlign)
    s("naturalTextAlignment", a.naturalTextAlignment, b.naturalTextAlignment)
    s("image", a.image, b.image)
    s("value", a.value, b.value)
    s("onTap", a.onTap == nil ? "-" : "set", b.onTap == nil ? "-" : "set")
    s("binding", a.binding, b.binding)
    s("hidden", a.hidden, b.hidden)
    s("clip", a.clip, b.clip)
    s("disabled", a.disabled, b.disabled)
    }
}
func actions(_ s: Style) -> [(name: String, action: Int32)] {
    let all: [(String, Int32?)] = [
        ("onChange", s.onChange),
        ("onMenu", s.onMenu),
        ("onLink", s.onLink),
        ("onDrag", s.onDrag),
        ("onReveal", s.onReveal),
        ("onMove", s.onMove),
        ("onLongPress", s.onLongPress),
        ("onSwipe", s.onSwipe),
        ("onHover", s.onHover),
        ("onRemove", s.onRemove),
        ("onScrub", s.onScrub),
        ("onPage", s.onPage),
        ("onDrop", s.onDrop),
        ("onDropHover", s.onDropHover),
        ("onDoubleTap", s.onDoubleTap),
        ("onTextAction", s.onTextAction),
        ("onMagnify", s.onMagnify),
        ("onRotate", s.onRotate),
        ("onPress", s.onPress),
        ("onScroll", s.onScroll),
        ("onLook", s.onLook),
        ("onFocus", s.onFocus),
        ("onAppear", s.onAppear),
        ("onDisappear", s.onDisappear),
        ("onFlight", s.onFlight),
        ("onAccessibilityAction", s.onAccessibilityAction),
        ("onAccessibilityPress", s.onAccessibilityPress),
        ("onAccessibilityAdjust", s.onAccessibilityAdjust),
        ("onZoom", s.onZoom),
        ("onZoomOut", s.onZoomOut),
        ("onTap", s.onTap),
    ]
    return all.compactMap { entry in entry.1.map { (name: entry.0, action: $0) } }
}

final class Ruler: TextMeasurer {
    let environment: Surroundings
    init(_ environment: Surroundings) { self.environment = environment }
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let size = (element.style.font.size ?? 14) * environment.scale
        let whole = CGFloat(element.style.text.utf8.count) * size / 2
        guard maxWidth.isFinite, maxWidth > 0, whole > maxWidth else { return CGSize(width: whole, height: size) }
        return CGSize(width: maxWidth, height: size * (whole / maxWidth).rounded(.up))
    }
    func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
}

final class Surroundings: LoomEnvironment {
    var language = "en"
    var scale: CGFloat = 1
    var loomLocale: Locale { Locale(identifier: language == "en" ? "en_US" : "de_DE") }
    let loomTimeZone = TimeZone(identifier: "UTC")!
    func localized(_ key: String) -> String { "\(language):\(key)" }
}

final class Watcher: LoomRuntimeDelegate {
    var log: [String] = []
    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        log.append("emit \(name) \(plain(args))")
        // A host can write a slot or change the language while the handler that asked for it is still running.
        if name == "assign" { runtime.set("other", args.first ?? .null) }
        if name == "language" { (runtime.environment as? Surroundings)?.language = args.first?.text ?? "en"; runtime.refreshEnvironment() }
        if name == "environment" {
            let next = Surroundings()
            next.language = args.first?.text ?? "en"
            runtime.environment = next
        }
    }
    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
}

final class Asked { var waiting: [() -> Void] = [] }

final class Calls {
    private var count = 0
    func next() -> Int {
        count += 1
        return count
    }
}

struct Chance {
    var state: UInt64
    mutating func next(_ limit: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(limit))
    }
    mutating func pick<T>(_ items: [T]) -> T { items[next(items.count)] }
}

/// Handlers that put a value into itself can grow the state without end. Both commits stop such a document at the same step.
func parts(_ value: Value, _ limit: inout Int) {
    limit -= 1
    guard limit > 0 else { return }
    if let items = value.asList {
        for item in items where limit > 0 { parts(item, &limit) }
    } else if case let .record(record) = value {
        for item in record.values where limit > 0 { parts(item, &limit) }
    }
}

func shown(_ element: Element) -> [Element] { element.kind == .bind ? element.children.flatMap(shown) : [element] }

final class Player {
    let environment = Surroundings()
    let ruler: Ruler
    let watcher = Watcher()
    let session: LoomLayoutSession
    var runtime: LoomRuntime { session.runtime }
    var chance: Chance
    var before: [(element: Element, line: String)] = []
    var changed = Set<ObjectIdentifier>()
    var timers: [() -> Void] = []
    let asked = Asked()

    init(_ document: Document, flags: Set<String>, seed: UInt64) {
        chance = Chance(state: seed)
        ruler = Ruler(environment)
        let surroundings = environment, notes = watcher
        let libraries = Player.libraries()
        // A runtime looks its functions up when it is made, so they have to be there before.
        let calls = Calls(), requests = asked
        libraries.implement("probe.next") { arguments in flags.contains("steady") ? .string("s" + (arguments.first?.text ?? "")) : .int(calls.next()) }
        libraries.implementSource("probe.feed") { arguments, _, emit in
            emit(.string("fed " + (arguments.first?.text ?? "")))
            return {}
        }
        libraries.implementAsync("probe.ask") { arguments, call in requests.waiting.append { call.reply(arguments.first ?? .null) } }
        libraries.implementAction("probe.say") { arguments, _ in notes.log.append("say \(plain(arguments))") }
        libraries.implement("text.measure") { arguments in
            .list([.double(Double(arguments.first?.text.utf8.count ?? 0) * 7 * Double(surroundings.scale)), .double(17), .int(1)])
        }
        for flag in flags where flag.hasPrefix("count:") {
            libraries.implement(String(flag.dropFirst(6))) { _ in .string("call \(calls.next())") }
        }
        session = LoomLayoutSession(document: document, measurer: ruler, environment: surroundings, libraries: libraries, trust: flags.contains("untrusted") ? .untrusted : .app, visibleRowsOnly: true)
        session.runtime.delegate = notes
        session.runtime.actionTimerClock = { [weak self] _, _, body in
            self?.timers.append(body)
            return {}
        }
        session.runtime.activateSources()
        session.flushed = { [weak self] result, animation in
            guard let self else { return }
            for element in result.changed { for part in shown(element) { self.changed.insert(ObjectIdentifier(part)) } }
            let removed = result.removed.flatMap(shown).map { "\($0.kind)\(described($0.style.snapshot))" }
            if !removed.isEmpty { notes.log.append("removed \(removed)") }
            if animation != 0 || result.animation != 0 { notes.log.append("animation \(animation) \(result.animation)") }
        }
    }

    static func libraries() -> LoomLibraries {
        let all = LoomLibraries.standard.merged(with: LoomLibraries())
        all.declare(LoomLibrary(name: "probe", summary: "Test", functions: [
            LoomFunction("probe.next", ["key"], kind: .pure, returnType: "int", summary: "Counts its calls"),
            LoomFunction("probe.ask", ["value"], kind: .async, summary: "Answers later"),
            LoomFunction("probe.feed", ["key"], kind: .source, returnType: "string", summary: "Delivers at once"),
            LoomFunction("probe.say", ["value"], kind: .action, summary: "Notes a value"),
        ]))
        return all
    }

    var isTooBig: Bool {
        var limit = 1500
        for slot in runtime.document.state { parts(runtime.value(of: slot.name) ?? .null, &limit) }
        return limit <= 0 || before.count > 1500
    }

    /// Lays out and returns what the step shows: the views, the state and everything that was called.
    func look() -> [String] {
        for _ in 0..<3 {
            _ = session.layout(in: CGSize(width: 320, height: 400))
            if !session.runAppearanceHandlers() { break }
        }
        _ = session.layout(in: CGSize(width: 320, height: 400))
        var lines: [String] = []
        var now: [(element: Element, line: String)] = []
        func walk(_ element: Element, _ depth: Int) {
            for part in shown(element) {
                let style = described(part.style.snapshot)
                now.append((part, style))
                let f = part.frame
                lines.append(String(repeating: ".", count: depth) + "\(part.kind) \(f.minX),\(f.minY),\(f.width),\(f.height) dir=\(part.scrollOffset)\(style)")
                for child in part.children { walk(child, depth + 1) }
            }
        }
        walk(runtime.root, 0)
        var known: [ObjectIdentifier: String] = [:]
        for entry in before { known[ObjectIdentifier(entry.element)] = entry.line }
        for entry in now {
            let id = ObjectIdentifier(entry.element)
            if let old = known[id], old != entry.line, !changed.contains(id) { lines.append("UNMARKED \(entry.element.kind)\(entry.line)") }
        }
        before = now
        changed = []
        for slot in runtime.document.state where !slot.name.hasPrefix("$") { lines.append("state \(slot.name)=\(plain(runtime.value(of: slot.name)))") }
        lines += watcher.log
        watcher.log = []
        if let exceeded = runtime.exceeded { lines.append("exceeded \(exceeded)") }
        return lines
    }

    func set(_ name: String, _ value: Value) { if runtime.document.slot(named: name) != nil { runtime.set(name, value) } }

    func act(_ index: Int?) -> String {
        let all = before.flatMap { entry in actions(entry.element.style.snapshot).map { (entry.element, $0.name, $0.action) } }
        guard !all.isEmpty else { return "nothing to act on" }
        let at = (index ?? chance.next(all.count)) % all.count
        let (element, name, action) = all[at]
        let arguments: [Value] = switch name {
        case "onTap", "onAppear", "onDisappear", "onLongPress": []
        case "onChange": [.int(2)]
        case "onHover": [.bool(true)]
        default: [.double(3), .double(4), .double(5), .double(6)]
        }
        runtime.perform(action: action, on: element, arguments: arguments)
        return "\(name) \(at)/\(all.count) \(element.kind)"
    }

    func write() -> String {
        let bound = before.map(\.element).filter { $0.style.binding != nil }
        guard !bound.isEmpty else { return "nothing bound" }
        let element = bound[chance.next(bound.count)]
        let kind = "\(element.kind)"
        runtime.writeBinding(element, kind == "toggle" ? .bool(true) : kind == "slider" ? .double(0.7) : .string("typed"))
        return "write \(kind)"
    }

    func fire() -> String {
        let due = timers
        timers = []
        for body in due.prefix(5) { body() }
        let replies = asked.waiting
        asked.waiting = []
        for reply in replies.prefix(5) { reply() }
        // An action goes on after `await` from the main queue.
        if Thread.isMainThread { for _ in 0..<3 { RunLoop.main.run(until: Date()) } }
        return "timers \(due.count) replies \(replies.count)"
    }

    func scroll() -> String {
        guard let scroll = before.map(\.element).max(by: { $0.maxScrollOffset < $1.maxScrollOffset }), scroll.maxScrollOffset > 0 else { return "no scroll" }
        scroll.scrollOffset = CGPoint(x: 0, y: scroll.scrollOffset.y == 0 ? min(300, scroll.maxScrollOffset) : 0)
        return "scroll \(scroll.scrollOffset.y)"
    }

    func rows(_ ids: [Int], _ extra: Int = 0) -> Value { .list(ids.map { id -> Value in ["id": .int(id), "t": .string("T\(id)"), "v": .int(id + extra), "head": .bool(id % 7 == 1)] }) }

    func steps(_ flags: Set<String>) -> [(String, () -> String)] {
        func change(_ label: String, _ body: @escaping () -> Void) -> (String, () -> String) { (label, { body(); return label }) }
        let record: Value = ["a": 1, "b": 2, "c": [1, 2], "name": "r"]
        var steps: [(String, () -> String)] = [
            change("n=1") { self.set("n", 1) },
            change("flag=false") { self.set("flag", false) },
            change("items=4,1,2") { self.set("items", [4, 1, 2]) },
            change("rec.a=9") { self.set("rec", ["a": 9, "b": 2, "c": [1, 2], "name": "r"]) },
            change("rec.name=q") { self.set("rec", ["a": 9, "b": 2, "c": [1, 2], "name": "q"]) },
            change("flag=true animated") { if self.runtime.document.slot(named: "flag") != nil { self.runtime.set("flag", true, animation: 0.3) } },
            change("rows changed") { self.set("rows", self.rows(Array(1...30), 5)) },
            change("rows moved") { self.set("rows", self.rows([3, 1, 2] + Array(5...30), 5)) },
            ("scroll", scroll), ("scroll back", scroll),
            change("language") { self.environment.language = "de"; self.runtime.refreshEnvironment(); self.runtime.invalidateAllLayout() },
            change("size") { self.environment.scale = 1.5; self.runtime.refreshEnvironment(); self.runtime.invalidateAllLayout() },
            change("n=nil") { self.set("n", .null) },
            change("other=record") { self.set("other", record) },
            change("rec=nil") { self.set("rec", .null) },
            change("items=[]") { self.set("items", []) },
            change("reset") { self.set("n", 6); self.set("other", 1); self.set("rec", record); self.set("items", [1, 2]) },
            ("handler", { self.runtime.hasHandler("poke") ? "\(self.runtime.handle("poke", [3]))" : "none" }),
            ("jump", { self.runtime.hasHandler("jump") ? "\(self.runtime.handle("jump", [3]))" : "none" }),
            ("write", write),
        ]
        if flags.contains("quiet") {
            steps += [
                change("language without refresh") { self.environment.language = "en" },
                change("n=2") { self.set("n", 2) },
                change("size without refresh") { self.environment.scale = 2; self.runtime.invalidateAllLayout() },
                change("other=8") { self.set("other", 8) },
            ]
        }
        if flags.contains("sweep") { steps += (1...150).map { value in change("n=\(value)") { self.set("n", .int(value)) } } }
        if flags.contains("host") {
            steps += [
                change("new environment") { self.replaceEnvironment("fr"); self.set("other", 5) },
                change("new environment, row inserted") {
                    self.replaceEnvironment("en")
                    self.runtime.set("rows", self.rows([40] + Array(1...30)), animation: 0.3)
                },
                change("new libraries") { self.runtime.libraries = Player.libraries(); self.set("other", 6) },
            ]
        }
        return steps
    }

    /// As `LoomView` does with a new context, but without its call of `refreshEnvironment`.
    func replaceEnvironment(_ language: String) {
        let next = Surroundings()
        (next.language, next.scale) = (language, environment.scale)
        runtime.environment = next
    }

    /// Returns one entry for each step: its name and everything it shows.
    func play(_ flags: Set<String>, random: Bool) -> [(String, [String])] {
        var result = [("open", look())]
        let all = steps(flags)
        if random {
            for _ in 0..<14 {
                let name: String
                switch chance.next(10) {
                case 0, 1, 2, 3, 4: name = act(nil)
                case 5: name = fire()
                default:
                    let step = chance.pick(all)
                    name = step.0 + " " + step.1()
                }
                if isTooBig { return result + [("too big after " + name, [])] }
                result.append((name, look()))
            }
        } else {
            for step in all {
                let name = step.0 + " " + step.1()
                result.append((name, look()))
            }
            for index in 0..<10 {
                result.append((act(index), look()))
                for _ in 0..<3 where !asked.waiting.isEmpty { result.append((fire(), look())) }
            }
            result.append((fire(), look()))
            set("n", 4)
            result.append(("n=4", look()))
        }
        return result
    }
}

let header = """
import probe
import text
state n = 3
state flag = true
state other = 1
state items = [1, 2]
state rec = ["a": 1, "b": 2, "c": [1, 2], "name": "r"]
state rows = map(range(12), i => ["id": i + 1, "t": "T" + str(i + 1), "v": i, "head": i % 7 == 0])
state typed = ""
state on = false
state amount = 0.2
func load(k) = k <= 0 ? 0 : 1 + load(k - 1)
func info(k) {
    let size = load(k)
    return ["size": size, "name": "n" + str(k), "list": [k, other], "on": flag, "rec": rec]
}
func titled(r) = [...r, "title": str(r.t) + "/" + str(load(n)), "mark": r.id == n]
func wrap(r) = [...r, "sum": load(r.a) + load(r.b)]
func spoken(k) = l10n("key") + " " + str(load(3)) + " " + str(k)
func joined(list) = join(map(list, x => str(x) + "-" + str(load(2))), ",")
func mix(x, y) = x == nil ? y : [x, load(2), y, x]
func ticking(k) = str(load(k)) + "#" + str(probe.next(k))
func tickingBelow(k) = ticking(k) + "!"
func tickingDeep(k) = ["size": 1, "name": tickingBelow(k), "list": [k]]
func heavy(k) = count(filter(range(k), x => reduce(range(90), x, (a, b) => a + b % 7) > 0))
func bump(by) { n = n + by; emit("bumped", n) }
on poke(x) { n = n + x; emit("poked", x, n) }

"""

/// Functions whose results could be remembered during one update: without arguments and with them, with and without a call of the host.
let sharedHeader = """
state fed = nil from probe.feed(n)
func total() = reduce(map(items, x => load(x)), 0, (a, b) => a + b) + load(n)
func names() = map(items, x => "i" + str(x) + str(rec.name))
func kept() = filter(rows, r => r.v != other)
func titles() = map(items, x => l10n("t") + str(x))
func nested() = count(kept()) + total()
func ticks() = map(items, x => tickingBelow(x))
func pair(k) = [total(), k, count(names())]
func sums(r) = reduce(map(r.c, x => x + r.a), 0, (a, b) => a + b)
func slow(q) = q <= 0 ? total() : slow(q - 1)
func big() = count(filter(range(n * 2500), x => x % 7 > 1))
func kind(v) = map([1, 2], x => str(v) + "|" + str(v == 1) + "|" + str(v / 2) + "|" + str(count(str(v))) + "|" + str(x))

"""

struct Writer {
    var chance: Chance
    var fresh = 0
    let shares: Bool

    init(_ seed: Int) {
        shares = seed >= 10_000_000
        chance = Chance(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
    }

    mutating func value(_ names: [String], _ depth: Int) -> String {
        if shares, chance.next(3) == 0 {
            let argument = chance.pick(names + ["n", "other", "2", "2.0", "rec", "[...rec]"])
            return chance.pick(["total()", "names()", "kept()", "titles()", "nested()", "ticks()", "count(kept())", "fed", "pair(\(argument))", "pair(\(argument))", "sums(rec)",
                                "sums([...rec, \"a\": \(argument)])", "slow(2)", "kind(\(argument))", "map(items, u => pair(u))"])
        }
        guard depth > 0 else {
            return chance.pick(names + names + ["n", "flag", "other", "items", "rec", "rec.a", "rec.name", "2", "nil", "\"t\""])
        }
        let a = value(names, depth - 1), b = value(names, depth - 1)
        switch chance.next(20) {
        case 0, 1, 2, 3: return "info(\(a))"
        case 4: return "(\(a) ? \(b) : \(value(names, depth - 1)))"
        case 5: return "(\(a) \(chance.pick(["??", "&&", "||"])) \(b))"
        case 6: return "(\(a) \(chance.pick(["+", "-", "==", "<", "*"])) \(b))"
        case 7, 8: return "\(chance.pick(names)).\(chance.pick(["size", "name", "list", "on", "rec"]))"
        case 9: return "map(items, q\(depth) => \(value(names + ["q\(depth)"], depth - 1)))"
        case 10: return "filter([\(a), \(b)], q\(depth) => \(value(names + ["q\(depth)"], depth - 1)))"
        case 11: return "[\(a), \(b)][\(chance.next(2))]"
        case 12: return "[\"size\": \(a), \"name\": \(b)]"
        case 13: return "mix(\(a), \(b))"
        case 14: return "wrap(rec)"
        case 15: return "spoken(\(a))"
        case 16: return "joined([\(a), \(b)])"
        case 17: return chance.next(3) == 0 ? "tickingBelow(\(a))" : "load(\(a))"
        case 18: return "wrap([...rec, \"a\": \(a)])"
        default: return "load(\(a))"
        }
    }

    mutating func actions(_ names: [String], _ depth: Int) -> String {
        var names = names
        var lines: [String] = []
        for _ in 0...chance.next(3) {
            if shares, chance.next(6) == 0 {
                fresh += 1
                lines.append(chance.pick(["emit(\"assign\", \(value(names, 1)))", "emit(\"language\", \"l\(fresh)\")",
                                          "for y\(fresh) in range(6) { n = (n ?? 0) + 1; other = slow(1) }", "for y\(fresh) in items { rec.a = total(); other = sums(rec) }"]))
                continue
            }
            switch chance.next(depth > 0 ? 14 : 8) {
            case 0: lines.append("n = n + 1")
            case 1: lines.append("other = \(value(names, 1))")
            case 2: lines.append("flag.toggle()")
            case 3: lines.append("emit(\"seen\", \(value(names, 1)), \(value(names, 0)))")
            case 4: lines.append("rec.a = \(value(names, 1))")
            case 5: lines.append("items.append(4)")
            case 6: lines.append("bump(2)")
            case 7:
                fresh += 1
                lines.append("let z\(fresh) = \(value(names, 1))")
                names.append("z\(fresh)")
            case 8: lines.append("if \(value(names, 1)) {\n\(actions(names, depth - 1))\n} else {\n\(actions(names, depth - 1))\n}")
            case 9: lines.append("withAnimation(0.2) {\n\(actions(names, depth - 1))\n}")
            case 10: lines.append("after(1) {\n\(actions(names, depth - 1))\n}")
            case 11:
                fresh += 1
                lines.append("for w\(fresh) in items {\n\(actions(names + ["w\(fresh)"], depth - 1))\n}")
            case 12: lines.append("rows[0].v = \(value(names, 1))")
            default: lines.append("probe.say(\(value(names, 1)))")
            }
        }
        lines.append("emit(\"end\", \(value(names, 1)))")
        return lines.joined(separator: "\n")
    }

    mutating func modifiers(_ names: [String]) -> String {
        var out = ""
        for _ in 0..<chance.next(3) {
            switch chance.next(18) {
            case 0: out += ".opacity(\(value(names, 1)))"
            case 1: out += ".padding(\(value(names, 1)))"
            case 2: out += ".accessibility(str(\(value(names, 1))), role: \"button\", value: str(\(value(names, 0))))"
            case 3: out += ".id(\"i\" + str(\(value(names, 1))))"
            case 4: out += ".transition(\(chance.pick(["\"fade\"", ".pop", "\"grow|shrink\"", "\(value(names, 0)) ? \"fade\" : \"pop\""])))"
            case 5: out += ".animation(duration: 0.2)"
            case 6: out += ".disabled(\(value(names, 1)))"
            case 7: out += ".offset(y: \(value(names, 1)))"
            case 8, 9, 10: out += ".onTap {\n\(actions(names, 2))\n}"
            case 11: out += ".onChange(of: \(value(names, 1))) {\nemit(\"changed\", newValue, oldValue, \(value(names, 0)))\n}"
            case 12: out += ".onMenu {\n\(actions(names, 1))\n}"
            case 13: out += ".background(\(value(names, 0)) ? \"card\" : \"accent\")"
            case 14: out += ".border(\"accent\", \(value(names, 1)))"
            case 15: out += ".cornerRadius(\(value(names, 1)))"
            case 16: out += ".matchedGeometry(\"g\" + str(\(value(names, 0))))"
            default: out += ".onAppear {\nemit(\"appear\", \(value(names, 1)))\n}"
            }
        }
        return out
    }

    mutating func views(_ names: [String], _ parts: Int, _ depth: Int) -> String {
        var names = names
        var lines: [String] = []
        for _ in 0...chance.next(3) {
            switch chance.next(depth > 0 ? 16 : 6) {
            case 0, 1: lines.append("Text(str(\(value(names, 1))))\(modifiers(names))")
            case 2: lines.append("Rect().frame(width: \(value(names, 1)), height: 10)\(modifiers(names))")
            case 3: lines.append("Image(str(\(value(names, 0)))).frame(width: 9, height: 9)\(modifiers(names))")
            case 4: lines.append(chance.pick(["Toggle(isOn: $on)", "TextField(\"p\", text: $typed)", "Slider(value: $amount, min: 0, max: 1)", "Spacer()"]))
            case 5: lines.append("Button(str(\(value(names, 0)))) {\n\(actions(names, 1))\n}")
            case 6, 7: lines.append("if \(value(names, 1)) {\n\(views(names, parts, depth - 1))\n} else {\n\(views(names, parts, depth - 1))\n}")
            case 8, 9:
                fresh += 1
                lines.append("for e\(fresh), at\(fresh) in items key e\(fresh) {\n\(views(names + ["e\(fresh)", "at\(fresh)"], parts, depth - 1))\n}")
            case 10:
                fresh += 1
                lines.append("for r\(fresh) in slice(rows, 0, 4) key r\(fresh).id {\n\(views(names + ["r\(fresh)", "titled(r\(fresh))"], parts, depth - 1))\n}")
            case 11: lines.append("\(chance.pick(["VStack", "HStack", "ZStack"])) {\n\(views(names, parts, depth - 1))\n}\(modifiers(names))")
            case 12:
                fresh += 1
                lines.append("let v\(fresh) = \(value(names, 2))\nText(str(v\(fresh)))")
                names.append("v\(fresh)")
            default: lines.append(part(names, parts, depth))
            }
        }
        return lines.joined(separator: "\n")
    }

    mutating func part(_ names: [String], _ parts: Int, _ depth: Int) -> String {
        guard parts > 0 else { return "Text(str(\(value(names, 1))))" }
        var inside = ""
        if chance.next(2) == 0 { inside += "\n\(views(names, 0, 0))" }
        if chance.next(3) == 0 { inside += "\nslot head(h) {\n\(views(names + ["h"], 0, 0))\n}" }
        let second = chance.next(2) == 0 ? "" : ", b: \(value(names, 1))"
        return "Part\(chance.next(parts))(a: \(value(names, 2))\(second)) {\(inside)\n}\(modifiers(names))"
    }

    mutating func document() -> String {
        var source = shares ? header + sharedHeader : header
        for index in 0..<3 {
            let names = ["a", "b", "c", "a.size", "a.list"]
            source += "component Part\(index)(a, b = \(chance.pick(["info(2)", "info(n)", "map(items, m => m + 1)"])), c = \(chance.pick(["a", "a.size", "mix(a, b)"]))) {\n"
            source += "\(views(names, index, 2))\nslot head(\(value(names, 1))) {\nText(\"none\")\n}\ncontent\n}\n"
        }
        if chance.next(3) == 0 {
            return source + "ScrollView {\nList(spacing: 0) {\nfor row, i in rows key row.id {\n\(part(["row", "titled(row)", "i"], 3, 1))\n}\n}\n}"
        }
        return source + "VStack {\n\(views(["n"], 3, 2))\n\(part(["n"], 3, 1))\n}"
    }
}

struct Case {
    let name: String
    let flags: Set<String>
    let source: String
}

func file(_ path: String) -> URL { URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(path) }

let cases: [Case] = try String(contentsOf: file("cases.txt"), encoding: .utf8).components(separatedBy: "### ").dropFirst().map { part in
    let lines = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
    let words = lines[0].split(separator: " ").map(String.init)
    return Case(name: words[0], flags: Set(words.dropFirst()), source: header + (words.contains("shared") ? sharedHeader : "") + String(lines[1]))
}

func compiled(_ source: String, _ rejected: inout [String]) -> Document? {
    do { return try Document(data: try LoomCompiler.compile(source, libraries: Player.libraries()).encoded()) } catch {
        rejected.append("REJECTED \(error)")
        return nil
    }
}

func short(_ lines: [String]) -> String {
    var digest = Digest()
    for line in lines { digest.add(line) }
    return String(String(digest.state, radix: 16).suffix(8))
}

/// The same document, but `load` never comes near the limit of 32 nested calls.
func shallow(_ source: String) -> String {
    let deep = "func load(k) = k <= 0 ? 0 : 1 + load(k - 1)"
    precondition(source.contains(deep))
    return source.replacing(deep, with: "func load(k) = k <= 0 ? 0 : 1 + load(min(k, 12) - 1)")
}

func drawn(_ seed: Int, isShallow: Bool) -> (source: String, document: Document?, rejected: [String]) {
    var rejected: [String] = []
    var source = ""
    for attempt in 0..<12 {
        var writer = Writer(seed &* 100 &+ attempt)
        source = isShallow ? shallow(writer.document()) : writer.document()
        if source.utf8.count < 9000, let document = compiled(source, &rejected), document.nodes.reduce(0, { $1.kind == .bind ? $0 : $0 + 1 }) < 400,
           document.exprs.reduce(0, { $0 + $1.code.count }) < 60_000 { return (source, document, rejected) }
    }
    return (source, nil, rejected)
}

/// One line for each document. `show` prints the source and every step in full.
func check(_ label: String, _ mode: String) -> String {
    let line = checked(label.hasSuffix("~") ? String(label.dropLast()) : label, isShallow: label.hasSuffix("~"), mode)
    guard label.hasSuffix("~") else { return line }
    return line.hasPrefix("=== ") ? line.replacing("=== \(label.dropLast()) ", with: "=== \(label) ") : label + line.dropFirst(label.count - 1)
}

func checked(_ name: String, isShallow: Bool, _ mode: String) -> String {
    var rejected: [String] = []
    let source: String, document: Document?, flags: Set<String>, seed: Int
    let counts = name.hasSuffix("c") && Int(name.dropLast()) != nil
    let number = Int(counts ? String(name.dropLast()) : name)
    if let number {
        (source, document, rejected) = drawn(number, isShallow: isShallow)
        (flags, seed) = (Set(number % 5 == 0 ? ["untrusted"] : []).union(counts ? [] : ["steady"]), number)
    } else {
        guard let found = cases.first(where: { $0.name == name }) else { return "\(name) unknown" }
        (source, flags, seed) = (isShallow ? shallow(found.source) : found.source, found.flags, 7)
        document = compiled(source, &rejected)
    }
    guard let document else { return "\(name) \(rejected.last ?? "")" }
    if mode == "binds" { return "\(name)=\(document.nodes.reduce(0) { $1.kind == .bind ? $0 + 1 : $0 })" }
    if mode == "threads" { return "\(name) " + together(document, flags, seed) }
    let steps = Player(document, flags: flags, seed: UInt64(seed + 1)).play(flags, random: number != nil)
    guard mode == "show" else { return "\(name) \(rejected.count) " + steps.map { short([$0.0] + $0.1) }.joined(separator: " ") }
    let from = source.hasPrefix(header) ? String(source.dropFirst(header.count)) : source
    return "=== \(name) rejected \(rejected)\n\(from)\n" + steps.map { "--- \($0.0)\n" + $0.1.joined(separator: "\n") }.joined(separator: "\n")
}

final class Results {
    private let lock = NSLock()
    private var all: [String] = []
    func add(_ text: String) { lock.lock(); all.append(text); lock.unlock() }
    var sorted: [String] { all.sorted() }
}

/// Four runtimes of one document on four threads have to show what one alone shows.
func together(_ document: Document, _ flags: Set<String>, _ seed: Int) -> String {
    func run() -> String { short(Player(document, flags: flags, seed: UInt64(seed + 1)).play(flags, random: true).flatMap { [$0.0] + $0.1 }) }
    let alone = run(), results = Results(), group = DispatchGroup()
    for _ in 0..<4 {
        group.enter()
        let thread = Thread {
            for _ in 0..<3 { results.add(run()) }
            group.leave()
        }
        thread.stackSize = 8 << 20
        thread.start()
    }
    group.wait()
    return Set(results.sorted) == [alone] ? "alone and together \(alone)" : "THREADS \(alone) \(results.sorted)"
}

/// Runs the documents in another process, so that a trap in one of them is a line of the result and not the end of it.
func isolated(_ names: [String], _ mode: String) throws -> String {
    var rest = names[...]
    var out = ""
    while !rest.isEmpty {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "ulimit -v 6000000; exec timeout 400 \"$@\"", "sh", CommandLine.arguments[0], "child", mode] + rest
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let parts = text.components(separatedBy: "\u{1}\n")
        let done = parts.count - 1
        out += parts.prefix(done).joined()
        rest = rest.dropFirst(done)
        if process.terminationStatus == 0 && rest.isEmpty { break }
        guard let bad = rest.first else { break }
        out += "\(bad) CRASHED \(process.terminationReason == .uncaughtSignal ? "signal" : "exit") \(process.terminationStatus)\n"
        rest = rest.dropFirst()
    }
    return out
}

if CommandLine.arguments.count > 3, CommandLine.arguments[1] == "child" {
    for name in CommandLine.arguments[3...] {
        print(check(name, CommandLine.arguments[2]) + "\n\u{1}")
        fflush(stdout)
    }
    exit(0)
}

func compare(_ name: String, _ output: @escaping () throws -> String) -> Workload {
    Workload(name, iterations: 1) {
        if CommandLine.arguments.dropFirst().first == "hash" { print(try output()) }
        return { $0 }
    } digest: { _, digest in digest.add(1) }
}

let swept = cases.filter { $0.flags.contains("sweep") }.map(\.name)
var workloads = [compare("cases") { try isolated(cases.map(\.name).filter { !swept.contains($0) }, "hash") }, compare("sweep") { try isolated(swept, "hash") }]
let shared = cases.filter { $0.flags.contains("shared") && !$0.flags.contains("sweep") }.map(\.name)
workloads.append(compare("threads") { try isolated(shared + (100_000..<100_200).map(String.init), "threads") })
for part in 0..<15 {
    workloads.append(compare("shared-\(part)") { try isolated((100_000 + part * 300..<100_000 + (part + 1) * 300).map(String.init), "hash") })
}
for part in 0..<10 {
    workloads.append(compare("random-\(part)") { try isolated((part * 400..<(part + 1) * 400).map(String.init), "hash") })
}
// `NAME~` is the document NAME with a shallow `load`: a difference that is gone there comes from the limit of nested calls.
workloads.append(compare("shallow-cases") { try isolated(cases.map(\.name).filter { !swept.contains($0) }.map { $0 + "~" }, "hash") })
for part in 0..<10 {
    workloads.append(compare("shallow-random-\(part)") { try isolated((part * 400..<(part + 1) * 400).map { "\($0)~" }, "hash") })
}
// Not a check: it says how many of the documents have an argument that is evaluated once, so it differs when the change works.
workloads.append(compare("bound") { try isolated(cases.map(\.name) + (0..<600).map(String.init), "binds") })
// `doc-NAME` prints one document in full, so a filter such as `^doc-(await|3663)$` is enough to see a difference.
for name in cases.map(\.name) + (0..<4_000).map(String.init) + (100_000..<104_500).map(String.init) {
    workloads.append(compare("doc-" + name) { try isolated([name], "show") })
    workloads.append(compare("doc-" + name + "~") { try isolated([name + "~"], "show") })
}
try count(workloads)
