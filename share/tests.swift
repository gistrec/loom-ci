    private static let words = "morning the harbour is quiet today and we could meet near the old bridge at noon if the weather stays like this maybe bring the book about ships".split(separator: " ").map(String.init)
    private static let russian = "утром в порту тихо и мы могли бы встретиться у старого моста в полдень если погода останется такой возьми книгу про корабли".split(separator: " ").map(String.init)

    private func fill(_ words: [String], isRich: Bool) throws {
        var random = SystemRandomNumberGenerator.Fixed(7)
        func text(_ count: Int) -> String { (0 ..< count).map { _ in words[random.below(words.count)] }.joined(separator: " ") }
        for start in stride(from: 1, through: 20_000, by: 1_000) {
            let messages = (start ..< start + 1_000).map { id -> StoreMessage in
                let author = id / 3 % 2 == 0 ? own : ada
                var body = text(4 + random.below(18)), attributes: [MessageAttribute] = [], media: [Media] = []
                if id % 5 == 0 || isRich {
                    let length = (body as NSString).length
                    body += " https://example.com/a?b=1&c=2"
                    attributes.append(TextEntitiesMessageAttribute(entities: [
                        MessageTextEntity(range: 0 ..< min(8, length), type: .Bold), MessageTextEntity(range: length + 1 ..< (body as NSString).length, type: .Url),
                    ]))
                }
                if isRich {
                    if id % 4 == 0 { attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [MessageReaction(value: .builtin("\u{1F44D}"), count: 3, chosenOrder: nil), MessageReaction(value: .builtin("\u{1F525}"), count: 1, chosenOrder: nil)], recentPeers: [], topPeers: [])) }
                    if id % 6 == 0 { attributes.append(EditedMessageAttribute(date: 1, isHidden: false)) }
                    if id % 10 == 0 { media.append(TelegramMediaContact(firstName: "Ada <\(id)>", lastName: "Park", phoneNumber: "+100\(id)", peerId: nil, vCardData: nil)) }
                }
                return StoreMessage(id: MessageId(peerId: ada, namespace: Namespaces.Message.Cloud, id: Int32(id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_000_000 + Int32(id) * 60,
                                    flags: author == own ? [] : .Incoming, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: body, attributes: attributes, media: media)
            }
            _ = try read(postbox.transaction { $0.addMessages(messages, location: .UpperHistoryBlock) })
        }
        _ = try read(postbox.transaction { $0.closeHistoryRange(peerId: self.ada, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1)) })
    }

    private func share(_ name: String, _ words: [String], isRich: Bool) throws {
        try fill(words, isRich: isRich)
        for format in ["html", "html", "html", "html", "html", "html", "html", "off", "off", "off", "off", "off", "json", "json", "json"] {
            let url = saved.appendingPathComponent(UUID().uuidString)
            let run = ChatExportRun(context: context(), peerId: ada, peerTitle: "Ada Park", settings: settings(), cancelled: Atomic(value: false), outputURL: url, format: format == "json" ? .json : .html, emit: { _ in })
            Stages.isOn = format != "off"
            Stages.reset()
            let start = Stages.now(), done = run.run(isVerified: true), end = Stages.now()
            XCTAssertTrue(done)
            XCTAssertEqual(run.resultMessageCount, 20_000)
            let pages = try FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0.hasSuffix(".html") }.map { try Data(contentsOf: url.appendingPathComponent($0)).count }
            let row: [String: Any] = ["input": name, "format": format, "counts": Stages.counts, "total": [end.0 - start.0, end.1 - start.1, end.2 - start.2], "pages": pages,
                                      "stages": Dictionary(uniqueKeysWithValues: Stages.names.enumerated().map { ($1, [Stages.time[$0], Stages.calls[$0], Stages.bytes[$0]]) })]
            print("\nSHARE " + String(decoding: try JSONSerialization.data(withJSONObject: row, options: .sortedKeys), as: UTF8.self))
            try FileManager.default.removeItem(at: url)
        }
    }

    func testShareEnglish() throws { try share("English, every fifth with bold and a link", Self.words, isRich: false) }
    func testShareRussian() throws { try share("Russian, every fifth with bold and a link", Self.russian, isRich: false) }
    func testShareRich() throws { try share("Every message with bold and a link, some with reactions, edits and contacts", Self.words, isRich: true) }

