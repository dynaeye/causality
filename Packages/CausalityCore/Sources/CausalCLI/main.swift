import Foundation
import CausalityCore

/// 极简参数表：位置参数 + `--flag` + `--key value` / `--key=value`。
struct Arguments {
    var positional: [String] = []
    var flags: Set<String> = []
    var values: [String: String] = [:]

    init(_ raw: [String]) {
        var index = 0
        while index < raw.count {
            let item = raw[index]
            if item.hasPrefix("--") {
                let body = String(item.dropFirst(2))
                if let equal = body.firstIndex(of: "=") {
                    values[String(body[body.startIndex..<equal])] = String(body[body.index(after: equal)...])
                } else if body != "overwrite", index + 1 < raw.count, !raw[index + 1].hasPrefix("--") {
                    values[body] = raw[index + 1]
                    index += 1
                } else {
                    flags.insert(body)
                }
            } else {
                positional.append(item)
            }
            index += 1
        }
    }

    var wantsJSON: Bool { flags.contains("json") }

    /// `--lang` 允许出现在子命令前后：入口先把它抽出来，剩下的参数照旧解析。
    static func splittingLanguage(_ raw: [String]) -> (arguments: [String], language: String?) {
        var remaining: [String] = []
        var language: String?
        var index = 0
        while index < raw.count {
            let item = raw[index]
            if item == "--lang" {
                if index + 1 < raw.count, !raw[index + 1].hasPrefix("--") {
                    language = raw[index + 1]
                    index += 2
                    continue
                }
                index += 1
                continue
            }
            if item.hasPrefix("--lang=") {
                language = String(item.dropFirst("--lang=".count))
                index += 1
                continue
            }
            remaining.append(item)
            index += 1
        }
        return (remaining, language)
    }
}

enum Output {
    static func json(_ value: [String: Any]) {
        let data = (try? JSONSerialization.data(
            withJSONObject: value,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )) ?? Data("{}".utf8)
        print(String(decoding: data, as: UTF8.self))
    }

    static func failure(_ message: String, json: Bool) -> Int32 {
        if json {
            Output.json(["ok": false, "error": message])
        } else {
            FileHandle.standardError.write(Data((message + "\n").utf8))
        }
        return 1
    }
}

/// 工程摘要：import / info 共用。
func summary(_ project: StoryProject, packageURL: URL? = nil) -> [String: Any] {
    let index = project.makeIndex()
    let cards = project.nodes.filter { $0.status == .draft }
    let ideas = project.nodes.filter { $0.status == .idea }
    let settingCards = project.nodes.filter { $0.status == .setting }
    var payload: [String: Any] = [
        "title": project.title,
        "logline": project.logline,
        "revision": project.revision,
        "counts": [
            "chapters": project.chapters.count,
            "cards": cards.count,
            "ideas": ideas.count,
            "settingCards": settingCards.count,
            "edges": project.edges.count,
            "characters": project.characters.count,
            "places": project.places.count,
            "settings": project.settings.count,
            "library": project.library.count,
            "libraryCategories": project.libraryCategories.count,
            "libraryRecipes": project.libraryRecipes.count,
            "ambient": project.ambientLines.count,
            "threads": project.threads.count,
        ],
        "chapters": project.chapters.map { chapter in
            [
                "id": chapter.id.rawValue.uuidString,
                "title": chapter.title,
                "cards": chapter.order.count,
            ]
        },
        "warnings": ProjectValidator.issues(in: project),
    ]
    if let packageURL {
        payload["package"] = packageURL.path
    }
    _ = index
    return payload
}

/// 每张卡的明细，给 info 用。
func cardDetail(_ project: StoryProject) -> [[String: Any]] {
    let index = project.makeIndex()
    return project.nodes.map { node in
        var item: [String: Any] = [
            "id": node.id.rawValue.uuidString,
            "title": node.title,
            "kind": node.kind.rawValue,
            "status": node.status.rawValue,
            "summary": node.summary,
            "body": node.body,
            "characters": node.characterIDs.compactMap { index.characterByID[$0]?.name },
            "places": node.placeIDs.compactMap { index.placeByID[$0]?.name },
            "settings": project.settings
                .filter { $0.attachedNodeIDs.contains(node.id) }
                .map(\.title),
            "outgoing": (index.outgoing[node.id] ?? []).count,
            "incoming": (index.incoming[node.id] ?? []).count,
        ]
        if let chapterID = node.chapterID, let chapter = index.chapterByID[chapterID] {
            item["chapter"] = chapter.title
        }
        item["ambient"] = ambientDetail(project, card: node.id)
        item["library"] = project.library
            .filter { $0.kind == .item && $0.attachedNodeIDs.contains(node.id) }
            .map { ["id": $0.id.rawValue.uuidString, "name": $0.name, "kind": $0.kind.rawValue] }
        return item
    }
}

func charactersDetail(_ project: StoryProject) -> [[String: Any]] {
    project.characters.map { character in
        [
            "id": character.id.rawValue.uuidString,
            "name": character.name,
            "summary": character.summary,
            "notes": character.notes,
            "protagonist": character.isProtagonist,
        ]
    }
}

func categoriesDetail(_ project: StoryProject) -> [[String: Any]] {
    project.libraryCategories.map { category in
        [
            "id": category.id.rawValue.uuidString,
            "kind": category.kind.rawValue,
            "name": category.name,
            "summary": category.summary,
        ]
    }
}

func recipesDetail(_ project: StoryProject) -> [[String: Any]] {
    let index = project.makeIndex()
    func refName(_ ref: RecipeRef) -> String {
        switch ref.kind {
        case .entry:
            return index.libraryByID[LibraryID(rawValue: ref.id)]?.name ?? ""
        case .category:
            return index.categoryByID[CategoryID(rawValue: ref.id)]?.name ?? ""
        }
    }
    return project.libraryRecipes.map { recipe in
        [
            "id": recipe.id.rawValue.uuidString,
            "kind": recipe.kind.rawValue,
            "inputs": recipe.inputs.map { ["refKind": $0.kind.rawValue, "id": $0.id.uuidString, "name": refName($0), "count": $0.count] },
            "output": ["refKind": recipe.output.kind.rawValue, "id": recipe.output.id.uuidString, "name": refName(recipe.output)],
            "note": recipe.note,
            "enabled": recipe.isEnabled,
        ] as [String: Any]
    }
}

func libraryDetail(_ project: StoryProject) -> [[String: Any]] {
    let index = project.makeIndex()
    return project.library.map { entry in
        var item: [String: Any] = [
            "id": entry.id.rawValue.uuidString,
            "kind": entry.kind.rawValue,
            "name": entry.name,
            "summary": entry.summary,
            "detail": entry.detail,
            "tags": entry.tags,
            "categories": entry.categoryIDs.compactMap { index.categoryByID[$0]?.name },
            "categoryIDs": entry.categoryIDs.map(\.rawValue.uuidString),
            "owners": entry.ownerCharacterIDs.compactMap { index.characterByID[$0]?.name },
            "ownerIDs": entry.ownerCharacterIDs.map(\.rawValue.uuidString),
            "scenes": entry.kind == .item
                ? entry.attachedNodeIDs.compactMap { index.nodeByID[$0]?.title }
                : [],
            "sceneIDs": entry.kind == .item ? entry.attachedNodeIDs.map(\.rawValue.uuidString) : [],
        ]
        if let value = entry.value { item["value"] = value }
        if let maxValue = entry.maxValue { item["maxValue"] = maxValue }
        if let valueText = entry.valueDescription { item["valueText"] = valueText }
        return item
    }
}

func ambientDetail(_ project: StoryProject, card: NodeID? = nil) -> [[String: Any]] {
    let index = project.makeIndex()
    return project.ambientLines
        .filter { card == nil || $0.nodeID == card }
        .map { line in
            [
                "id": line.id.rawValue.uuidString,
                "card": index.nodeByID[line.nodeID]?.title ?? "",
                "cardID": line.nodeID.rawValue.uuidString,
                "kind": line.kind.rawValue,
                "speaker": line.speakerCharacterID.flatMap { index.characterByID[$0]?.name } ?? line.speakerName,
                "speakerID": line.speakerCharacterID?.rawValue.uuidString ?? "",
                "text": line.text,
                "conditions": line.conditions.map { ["dimension": $0.dimension.rawValue, "value": $0.value] },
                "weight": line.weight,
                "enabled": line.isEnabled,
            ]
        }
}

func edgesDetail(_ project: StoryProject) -> [[String: Any]] {
    let index = project.makeIndex()
    return project.edges.map { edge in
        [
            "id": edge.id.rawValue.uuidString,
            "from": index.nodeByID[edge.from]?.title ?? edge.from.rawValue.uuidString,
            "to": index.nodeByID[edge.to]?.title ?? edge.to.rawValue.uuidString,
            "kind": edge.kind.rawValue,
            "label": edge.label,
            "condition": edge.condition,
        ]
    }
}

// MARK: - 子命令

func runImport(_ args: Arguments) -> Int32 {
    guard let input = args.positional.first else {
        return Output.failure(
            "用法：causal import <输入.md> <输出.causal> [--overwrite] [--title 标题] [--format storyboard|prose] [--lang 语言]",
            json: args.wantsJSON
        )
    }
    let outputPath = args.positional.count > 1
        ? args.positional[1]
        : input.replacingOccurrences(of: ".md", with: ".causal")
    let inputURL = URL(fileURLWithPath: input)
    let outputURL = URL(fileURLWithPath: outputPath)

    let text: String
    do {
        text = try String(contentsOf: inputURL, encoding: .utf8)
    } catch {
        return Output.failure(CoreText.format("读不到 %@：%@", inputURL.path, error.localizedDescription), json: args.wantsJSON)
    }

    let fallbackTitle = args.values["title"]
        ?? inputURL.deletingPathExtension().lastPathComponent
            .components(separatedBy: "_")
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

    // 未给 --lang 时按表头推断，再退化到 LANG；显式参数优先。
    CLILanguage.install(explicit: args.values["lang"], text: text)

    let forcedMode: MarkdownImport.Mode?
    if let raw = args.values["format"] {
        guard let mode = MarkdownImport.Mode(rawValue: raw) else {
            return Output.failure(CoreText.format("未知格式：%@（可用 storyboard / prose）", raw), json: args.wantsJSON)
        }
        forcedMode = mode
    } else {
        forcedMode = nil
    }

    do {
        let result = try MarkdownImport.makeProject(
            fromMarkdown: text,
            title: fallbackTitle,
            forcedMode: forcedMode
        )
        let project = result.project
        let report = try ProjectPackage.install(project, at: outputURL, allowingReplacement: args.flags.contains("overwrite"))

        if args.wantsJSON {
            var payload = summary(project, packageURL: outputURL)
            payload["ok"] = true
            payload["command"] = "import"
            payload["mode"] = result.mode.rawValue
            payload["notes"] = result.notes
            payload["metadataBytes"] = report.metadataByteCount
            Output.json(payload)
        } else {
            let counts = summary(project)["counts"] as? [String: Int] ?? [:]
            print(CoreText.format("已写出 %@（%@）", outputURL.path, result.mode.rawValue))
            print(CoreText.format("章节 %lld · 卡 %lld · 灵感 %lld", counts["chapters"] ?? 0, counts["cards"] ?? 0, counts["ideas"] ?? 0)
                + CoreText.format(" · 因果 %lld · 人物 %lld · 地点 %lld · 设定 %lld",
                                  counts["edges"] ?? 0, counts["characters"] ?? 0,
                                  counts["places"] ?? 0, counts["settings"] ?? 0))
            for note in result.notes {
                print("  · \(note)")
            }
            for warning in ProjectValidator.issues(in: project).prefix(8) {
                print("  · \(warning)")
            }
        }
        return 0
    } catch {
        return Output.failure(CoreText.format("导入失败：%@", "\(error)"), json: args.wantsJSON)
    }
}

func loadPackage(_ args: Arguments, command: String) -> (LoadedProject, URL)? {
    guard let path = args.positional.first else {
        _ = Output.failure("用法：causal \(command) <工程包.causal>", json: args.wantsJSON)
        return nil
    }
    let url = URL(fileURLWithPath: path)
    do {
        return (try ProjectPackage.load(from: url), url)
    } catch {
        _ = Output.failure(CoreText.format("打不开 %@：%@", url.path, "\(error)"), json: args.wantsJSON)
        return nil
    }
}

func runInfo(_ args: Arguments) -> Int32 {
    guard let (loaded, url) = loadPackage(args, command: "info") else { return 1 }
    let project = loaded.project

    if args.wantsJSON {
        var payload = summary(project, packageURL: url)
        payload["ok"] = true
        payload["command"] = "info"
        payload["cards"] = cardDetail(project)
        payload["edges"] = edgesDetail(project)
        payload["characters"] = charactersDetail(project)
        payload["library"] = libraryDetail(project)
        payload["libraryCategories"] = categoriesDetail(project)
        payload["libraryRecipes"] = recipesDetail(project)
        payload["ambient"] = ambientDetail(project)
        payload["threads"] = project.threads.map { thread in
            ["id": thread.id.rawValue.uuidString, "name": thread.name, "kind": thread.kind.rawValue, "unpaid": thread.isUnpaid]
        }
        payload["loadWarnings"] = loaded.warnings
        Output.json(payload)
        return 0
    }

    let counts = summary(project)["counts"] as? [String: Int] ?? [:]
    print("\(project.title)")
    if !project.logline.isEmpty { print(project.logline) }
    print(CoreText.format("章节 %lld · 卡 %lld · 灵感 %lld", counts["chapters"] ?? 0, counts["cards"] ?? 0, counts["ideas"] ?? 0)
        + CoreText.format(" · 因果 %lld · 人物 %lld · 地点 %lld · 设定 %lld",
                          counts["edges"] ?? 0, counts["characters"] ?? 0,
                          counts["places"] ?? 0, counts["settings"] ?? 0))
    for chapter in project.chapters {
        print(CoreText.format("【%@】 %lld 张", chapter.title, chapter.order.count))
        for nodeID in chapter.order {
            guard let node = project.node(nodeID) else { continue }
            print("  · \(node.title) — \(node.summary)")
        }
    }
    let ideas = project.nodes.filter { $0.status == .idea }
    if !ideas.isEmpty {
        print(CoreText.format("灵感卡 %lld：", ideas.count))
        for idea in ideas { print("  · \(idea.title)") }
    }
    return 0
}

func runValidate(_ args: Arguments) -> Int32 {
    guard let (loaded, url) = loadPackage(args, command: "validate") else { return 1 }
    let warnings = ProjectValidator.issues(in: loaded.project)
    if args.wantsJSON {
        Output.json([
            "ok": warnings.isEmpty,
            "command": "validate",
            "package": url.path,
            "warnings": warnings,
            "loadWarnings": loaded.warnings,
        ])
    } else if warnings.isEmpty {
        print(CoreText.text("没有问题"))
    } else {
        for warning in warnings { print("· \(warning)") }
    }
    return warnings.isEmpty ? 0 : 1
}

func runOutline(_ args: Arguments) -> Int32 {
    guard let (loaded, url) = loadPackage(args, command: "outline") else { return 1 }
    let project = loaded.project

    // --to 只看通往某个结局的路径
    var route: StoryRoute?
    if let target = args.values["to"] {
        guard let ending = project.nodes.first(where: { $0.title == target || $0.id.rawValue.uuidString == target }) else {
            return Output.failure(CoreText.format("找不到结局「%@」", target), json: args.wantsJSON)
        }
        route = StoryRoute.paths(to: ending.id, in: project)
    }
    if args.wantsJSON {
        let index = project.makeIndex()
        let outlines = OutlineBuilder.build(project: project, index: index, nodes: route?.nodeIDs)
        let payload: [[String: Any]] = outlines.map { outline in
            [
                "chapter": outline.chapterTitle,
                "scenes": outline.sceneCount,
                "revisits": outline.revisitCount,
                "crossChapter": outline.crossChapterCount,
                "detached": outline.detachedCount,
                "rows": outline.rows.map { row in
                    [
                        "title": row.nodeTitle,
                        "indent": row.indent,
                        "role": row.role == .scene ? "scene" : (row.role == .revisit ? "revisit" : "crossChapter"),
                        "incoming": row.incoming?.displayText ?? "",
                    ]
                },
            ]
        }
        Output.json(["ok": true, "command": "outline", "package": url.path, "outlines": payload])
        return 0
    }
    let markdown = route.map { OutlineMarkdown.render(project: project, route: $0) }
        ?? OutlineMarkdown.render(project: project)
    print(markdown, terminator: markdown.hasSuffix("\n") ? "" : "\n")
    return 0
}

func runLibrary(_ args: Arguments) -> Int32 {
    guard let (loaded, url) = loadPackage(args, command: "library") else { return 1 }
    let project = loaded.project
    if args.wantsJSON {
        Output.json([
            "ok": true,
            "command": "library",
            "package": url.path,
            "library": libraryDetail(project),
            "categories": categoriesDetail(project),
            "recipes": recipesDetail(project),
        ])
        return 0
    }
    if project.library.isEmpty {
        print(CoreText.text("还没有物品、技能或属性。"))
        return 0
    }
    for kind in LibraryKind.allCases {
        let entries = project.library.filter { $0.kind == kind }
        guard !entries.isEmpty else { continue }
        print(CoreText.text(kind.displayName))
        for entry in entries {
            let value = entry.valueDescription.map { "（\($0)）" } ?? ""
            print("  · \(entry.name)\(value)")
            if !entry.summary.isEmpty { print("    \(entry.summary)") }
            let names = project.characters
                .filter { entry.ownerCharacterIDs.contains($0.id) }
                .map { character in
                    character.isProtagonist
                        ? String(format: CoreText.text("%@（主人公）"), character.name)
                        : character.name
                }
            if !names.isEmpty { print("    " + CoreText.text("持有：") + names.joined(separator: CoreText.text("、"))) }
            if kind == .item, !entry.attachedNodeIDs.isEmpty {
                let scenes = entry.attachedNodeIDs.compactMap { project.node($0)?.title }
                print("    " + CoreText.text("出现：") + scenes.joined(separator: CoreText.text("、")))
            }
        }
    }
    for kind in LibraryKind.allCases {
        let recipes = project.libraryRecipes.filter { $0.kind == kind }
        guard !recipes.isEmpty else { continue }
        print(CoreText.text(kind.displayName) + " · " + CoreText.text("资料关系"))
        for recipe in recipes {
            let inputs = recipe.inputs.map { ref -> String in
                let name: String
                switch ref.kind {
                case .entry:
                    name = project.libraryEntry(LibraryID(rawValue: ref.id))?.name ?? CoreText.text("已删除")
                case .category:
                    name = project.category(CategoryID(rawValue: ref.id))?.name ?? CoreText.text("已删除")
                }
                return ref.count > 1 ? "\(name) ×\(ref.count)" : name
            }.joined(separator: " + ")
            let output: String
            switch recipe.output.kind {
            case .entry:
                output = project.libraryEntry(LibraryID(rawValue: recipe.output.id))?.name ?? CoreText.text("已删除")
            case .category:
                output = project.category(CategoryID(rawValue: recipe.output.id))?.name ?? CoreText.text("已删除")
            }
            print("  · \(inputs) → \(output)")
        }
    }
    for kind in LibraryKind.allCases {
        let categories = project.libraryCategories.filter { $0.kind == kind }
        guard !categories.isEmpty else { continue }
        print(CoreText.text(kind.displayName) + " · " + CoreText.text("分类") + "：" + categories.map(\.name).joined(separator: CoreText.text("、")))
    }
    return 0
}

func runAmbient(_ args: Arguments) -> Int32 {
    guard let (loaded, url) = loadPackage(args, command: "ambient") else { return 1 }
    let project = loaded.project
    var cardFilter: NodeID?
    if let ref = args.values["card"], !ref.isEmpty {
        if let id = UUID(uuidString: ref), project.node(NodeID(rawValue: id)) != nil {
            cardFilter = NodeID(rawValue: id)
        } else if let node = project.nodes.first(where: { $0.title == ref }) {
            cardFilter = node.id
        } else {
            return Output.failure(CoreText.format("找不到卡片「%@」", ref), json: args.wantsJSON)
        }
    }
    let lines = ambientDetail(project, card: cardFilter)
    if args.wantsJSON {
        Output.json([
            "ok": true,
            "command": "ambient",
            "package": url.path,
            "ambient": lines,
        ])
        return 0
    }
    if lines.isEmpty {
        print(CoreText.text("还没有旁白。"))
        return 0
    }
    let index = project.makeIndex()
    for cardID in project.chapters.flatMap({ $0.order }) where cardFilter == nil || cardFilter == cardID {
        let rows = project.ambientLines
            .filter { $0.nodeID == cardID }
            .sorted { lhs, rhs in
                if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
                return lhs.createdAt < rhs.createdAt
            }
        guard !rows.isEmpty, let node = index.nodeByID[cardID] else { continue }
        print("【\(node.title)】")
        for line in rows {
            let speaker = line.speakerCharacterID.flatMap { index.characterByID[$0]?.name } ?? line.speakerName
            let head = CoreText.text(line.kind.displayName)
                + (speaker.isEmpty ? "" : " · \(speaker)")
                + (ReferenceDigest.conditionText(line.conditions).isEmpty ? "" : "（\(ReferenceDigest.conditionText(line.conditions))）")
            print("  · \(head)：\(line.text)")
        }
    }
    return 0
}

func usage() {
    print("""
    causal — 因果的命令行接口与 MCP 服务器

    用法：
      causal --version
      causal import <输入.md> [输出.causal] [--overwrite] [--title 标题] [--format storyboard|prose] [--lang zh-Hans|en|ja|zh-Hant] [--json]
      causal info <工程包.causal> [--json]
      causal validate <工程包.causal> [--json]
      causal outline <工程包.causal> [--to 结局] [--json]
      causal apply <工程包.causal> [--ops ops.json | --stdin] [--dry-run] [--json]
      causal export <工程包.causal> [--out 文件]
      causal contract <导出.json> [--json]
      causal audit <工程包.causal> [--json] [--all]
      causal play <工程包.causal> [--choices 1,1] [--out 试读稿.md] [--json]
      causal thread <工程包.causal> [--json]
      causal library <工程包.causal> [--json]
      causal ambient <工程包.causal> [--card 卡片] [--json]
      causal branch <工程包.causal> [--to 结局] [--mode segments|per-path] [--json]
      causal reach <工程包.causal> --from <卡片> [--json]
      causal bench [工程包.causal] [--json]
      causal history <工程包.causal> [--json]
      causal undo <工程包.causal> [--steps 1] [--json]
      causal redo <工程包.causal> [--steps 1] [--json]
      causal mcp [--package 工程包.causal] [--transport stdio|http] [--host 127.0.0.1] [--port 8765]
          MCP 服务器；默认 stdio。HTTP 需要 CAUSAL_MCP_TOKEN 或 --token / --token-file
      causal mcp-config [--command 可执行文件路径]
          打印通用 MCP 配置（mcpServers 片段），任何支持 command/args 的客户端都能用

    约定：
      · --lang 可放在子命令前后：zh-Hans | en | ja | zh-Hant；缺省按 LANG 前缀推断。
      · 每条命令成功返回 0，失败返回 1，用法错误返回 2。
      · --json 时输出单个 JSON 对象，字段见 docs/cli.md。
    """)
}

// MARK: - 入口

let extraction = Arguments.splittingLanguage(Array(CommandLine.arguments.dropFirst()))
let raw = extraction.arguments
guard let command = raw.first else {
    usage()
    exit(2)
}
if command == "--version" || command == "-v" || command == "version" {
    print("causal \(CausalityBuild.version) · project schema \(StoryProject.currentSchemaVersion)")
    exit(0)
}
var args = Arguments(Array(raw.dropFirst()))
// 子命令前写下的 --lang 注入到统一参数表；命令自身的输出跟随同一套词条。
if let language = extraction.language, args.values["lang"] == nil {
    args.values["lang"] = language
}
CLILanguage.install(explicit: args.values["lang"])
switch command {
case "import":
    exit(runImport(args))
case "info":
    exit(runInfo(args))
case "validate":
    exit(runValidate(args))
case "outline":
    exit(runOutline(args))
case "apply":
    exit(runApply(args))
case "export":
    exit(runExport(args))
case "contract":
    exit(runContract(args))
case "audit":
    exit(runAudit(args))
case "play":
    exit(runPlay(args))
case "thread":
    exit(runThread(args))
case "library":
    exit(runLibrary(args))
case "ambient":
    exit(runAmbient(args))
case "history":
    exit(runHistory(args))
case "undo":
    exit(runUndo(args))
case "redo":
    exit(runRedo(args))
case "branch":
    exit(runBranch(args))
case "reach":
    exit(runReach(args))
case "bench":
    exit(runBench(args))
case "mcp-config":
    exit(runMCPConfig(args))
case "mcp":
    let transport = args.values["transport"] ?? (args.flags.contains("http") ? "http" : "stdio")
    guard transport == "stdio" || transport == "http" else {
        FileHandle.standardError.write(Data("未知传输：\(transport)（可用 stdio / http）\n".utf8))
        exit(2)
    }
    guard let port = UInt16(args.values["port"] ?? "8765") else {
        FileHandle.standardError.write(Data("端口不正确：\(args.values["port"] ?? "")\n".utf8))
        exit(2)
    }
    var token = args.values["token"]
    if token == nil, let path = args.values["token-file"] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            FileHandle.standardError.write(Data("读不到 token 文件：\(path)\n".utf8))
            exit(2)
        }
        token = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if token == nil {
        token = ProcessInfo.processInfo.environment["CAUSAL_MCP_TOKEN"]
    }
    exit(runMCPServer(
        packagePath: args.values["package"] ?? args.positional.first,
        transport: transport,
        host: args.values["host"] ?? "127.0.0.1",
        port: port,
        token: token
    ))
case "-h", "--help", "help":
    usage()
    exit(0)
default:
    usage()
    exit(2)
}
