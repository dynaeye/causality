import AppKit
import CausalityCore

/// PDF 里的旁白与资料库：跟着大纲排，不混进正文，但和场景挨着。
extension OutlinePDFExport {
    /// 章与场景。旁白在这里跟着场景走，正文之后单起一段。
    static func appendOutlines(
        _ outlines: [ChapterOutline],
        project: StoryProject,
        index: ProjectIndex,
        packageURL: URL?,
        language: InterfaceLanguage,
        to body: NSMutableAttributedString
    ) {
        for outline in outlines {
            body.append(paragraph(
                outline.chapterTitle,
                font: bold(15),
                color: NSColor(white: 0.1, alpha: 1),
                before: 12,
                after: 4
            ))
            if !outline.chapterSummary.isEmpty {
                body.append(paragraph(outline.chapterSummary, font: regular(9.5), color: .gray, after: 6))
            }
            for row in outline.rows {
                appendRow(
                    row,
                    project: project,
                    index: index,
                    packageURL: packageURL,
                    language: language,
                    to: body
                )
            }
        }
    }

    private static func appendRow(
        _ row: OutlineRow,
        project: StoryProject,
        index: ProjectIndex,
        packageURL: URL?,
        language: InterfaceLanguage,
        to body: NSMutableAttributedString
    ) {
        let indent = CGFloat(row.indent) * 14
        if row.role == .reference {
            body.append(paragraph(
                "\(language.label(row.nodeStatus.displayName)) · \(row.nodeTitle)",
                font: bold(10.5),
                color: NSColor(white: 0.2, alpha: 1),
                indent: indent,
                before: 4,
                after: 1
            ))
            if let node = index.nodeByID[row.nodeID] {
                if !node.summary.isEmpty {
                    body.append(paragraph(node.summary, font: regular(9.5), color: NSColor(white: 0.32, alpha: 1), indent: indent + 10, after: 1, lineSpacing: 1))
                }
                if !node.body.isEmpty {
                    body.append(paragraph(node.body, font: regular(9), color: NSColor(white: 0.4, alpha: 1), indent: indent + 10, after: 2, lineSpacing: 1))
                }
            }
            return
        }
        if let incoming = row.incoming {
            body.append(paragraph(
                "↳ \(incoming.displayText(localize: language.label))",
                font: regular(9),
                color: NSColor(white: 0.45, alpha: 1),
                indent: indent + 10,
                after: 1
            ))
        }
        let titleColor = NSColor(white: row.role == .scene ? 0.1 : 0.4, alpha: 1)
        body.append(paragraph(
            (row.role == .scene ? "" : "↪ ") + row.nodeTitle,
            font: row.role == .scene ? bold(11.5) : regular(11),
            color: titleColor,
            indent: indent,
            before: 4,
            after: 2
        ))

        guard row.role == .scene, let node = index.nodeByID[row.nodeID] else { return }
        if !node.body.isEmpty {
            body.append(paragraph(
                node.body,
                font: regular(9.5),
                color: NSColor(white: 0.25, alpha: 1),
                indent: indent + 10,
                after: 2,
                lineSpacing: 2
            ))
        }
        let extras = entityLines(index: index, node: node, project: project, language: language)
        if !extras.isEmpty {
            body.append(paragraph(
                extras,
                font: regular(9),
                color: NSColor(white: 0.4, alpha: 1),
                indent: indent + 10,
                after: 3
            ))
        }
        for paragraph in ambientParagraphs(
            nodeID: node.id,
            project: project,
            index: index,
            language: language,
            indent: indent + 10
        ) {
            body.append(paragraph)
        }
        if let packageURL,
           let assetID = node.coverAssetID,
           let asset = project.asset(assetID),
           let image = NSImage(contentsOf: ProjectPackage.assetURL(for: asset, in: packageURL)) {
            body.append(imageParagraph(image))
            if !asset.caption.isEmpty {
                body.append(paragraph(
                    asset.caption,
                    font: regular(8.5),
                    color: NSColor(white: 0.45, alpha: 1),
                    before: 1,
                    after: 9,
                    lineSpacing: 1,
                    align: .center
                ))
            }
        }
    }

    /// 场景上的旁白：条件写在同一行，停用的明确标出来。
    static func ambientParagraphs(
        nodeID: NodeID,
        project: StoryProject,
        index: ProjectIndex,
        language: InterfaceLanguage,
        indent: CGFloat
    ) -> [NSAttributedString] {
        let rows = ReferenceDigest.ambientRows(
            at: nodeID,
            in: project,
            index: index,
            separator: language.listSeparator
        )
        guard !rows.isEmpty else { return [] }
        var result: [NSAttributedString] = [paragraph(
            language.label("旁白"),
            font: bold(9),
            color: NSColor(white: 0.35, alpha: 1),
            indent: indent,
            before: 2,
            after: 1
        )]
        for row in rows {
            var head = language.label(row.kind.displayName)
            if !row.speaker.isEmpty { head += " · \(row.speaker)" }
            let conditions = row.conditionText.isEmpty ? language.label("总是") : row.conditionText
            head += "（\(conditions)）"
            if !row.isEnabled { head += " [\(language.label("已停用"))]" }
            result.append(paragraph(
                "\(head)\(language.labelSeparator)\(row.text)",
                font: regular(9),
                color: NSColor(white: 0.42, alpha: 1),
                indent: indent + 8,
                after: 1,
                lineSpacing: 1
            ))
        }
        return result
    }

    /// 线索与资料库。单路线导出时只留这条路上用得到的。
    static func referenceSections(
        project: StoryProject,
        allowedNodes: Set<NodeID>?,
        language: InterfaceLanguage
    ) -> [NSAttributedString] {
        threadParagraphs(project: project, allowedNodes: allowedNodes, language: language)
            + libraryParagraphs(project: project, allowedNodes: allowedNodes, language: language)
    }

    private static func threadParagraphs(
        project: StoryProject,
        allowedNodes: Set<NodeID>?,
        language: InterfaceLanguage
    ) -> [NSAttributedString] {
        let threads = allowedNodes.map { allowed in
            project.threads.filter { $0.entries.contains { allowed.contains($0.nodeID) } }
        } ?? project.threads
        guard !threads.isEmpty else { return [] }

        var result: [NSAttributedString] = [
            paragraph(language.label("线索"), font: bold(13), color: NSColor(white: 0.1, alpha: 1), before: 14, after: 4),
        ]
        for thread in threads {
            result.append(paragraph(
                "\(language.label(thread.kind.displayName)) · \(thread.name)",
                font: bold(10.5),
                color: NSColor(white: 0.15, alpha: 1),
                before: 6,
                after: 2
            ))
            for point in ThreadSpine.points(for: thread, in: project) {
                if let allowedNodes, !allowedNodes.contains(point.entry.nodeID) { continue }
                let separator = language.labelSeparator
                let text = point.entry.text.isEmpty ? "" : "\(separator)\(point.entry.text)"
                result.append(paragraph(
                    "\(language.label(point.entry.role.displayName))\(separator)\(point.chapterTitle) · \(point.node.title)\(text)",
                    font: regular(9.5),
                    color: NSColor(white: 0.3, alpha: 1),
                    indent: 10,
                    after: 1
                ))
            }
        }
        return result
    }

    private static func libraryParagraphs(
        project: StoryProject,
        allowedNodes: Set<NodeID>?,
        language: InterfaceLanguage
    ) -> [NSAttributedString] {
        let groups = ReferenceDigest.libraryGroups(project: project, allowedNodeIDs: allowedNodes, label: language.label)
        guard groups.contains(where: { !$0.rows.isEmpty }) else { return [] }

        var result: [NSAttributedString] = [
            paragraph(language.label("资料库"), font: bold(13), color: NSColor(white: 0.1, alpha: 1), before: 14, after: 4),
        ]
        for group in groups where !group.rows.isEmpty {
            result.append(paragraph(
                language.label(group.kind.displayName),
                font: bold(11),
                color: NSColor(white: 0.15, alpha: 1),
                before: 8,
                after: 2
            ))
            for row in group.rows {
                result.append(contentsOf: libraryRow(row, language: language))
            }
            let recipes = ReferenceDigest.recipeRows(project: project, label: language.label)
                .filter { $0.kind == group.kind }
            if !recipes.isEmpty {
                result.append(paragraph(
                    language.label("资料关系"),
                    font: bold(10),
                    color: NSColor(white: 0.25, alpha: 1),
                    before: 6,
                    after: 1
                ))
                for recipe in recipes {
                    let disabled = recipe.isEnabled ? "" : " [\(language.label("停用"))]"
                    let note = recipe.note.isEmpty ? "" : "\(language.labelSeparator)\(recipe.note)"
                    result.append(paragraph(
                        "\(recipe.inputs.joined(separator: " + ")) → \(recipe.output)\(note)\(disabled)",
                        font: regular(9),
                        color: NSColor(white: 0.38, alpha: 1),
                        indent: 10,
                        after: 1,
                        lineSpacing: 1
                    ))
                }
            }
        }
        return result
    }

    private static func libraryRow(
        _ row: ReferenceDigest.LibraryRow,
        language: InterfaceLanguage
    ) -> [NSAttributedString] {
        var result: [NSAttributedString] = [
            paragraph(row.name, font: bold(10), color: NSColor(white: 0.2, alpha: 1), before: 5, after: 1),
        ]
        if let value = row.valueDescription {
            result.append(paragraph(language.label("数值") + language.labelSeparator + value, font: regular(9), color: NSColor(white: 0.38, alpha: 1), indent: 10, after: 1))
        }
        if !row.summary.isEmpty {
            result.append(paragraph(row.summary, font: regular(9.5), color: NSColor(white: 0.3, alpha: 1), indent: 10, after: 1, lineSpacing: 1))
        }
        if !row.detail.isEmpty {
            result.append(paragraph(row.detail, font: regular(9), color: NSColor(white: 0.38, alpha: 1), indent: 10, after: 1, lineSpacing: 1))
        }
        var meta: [String] = []
        if !row.categoryNames.isEmpty {
            meta.append(language.label("分类") + language.labelSeparator + row.categoryNames.joined(separator: language.listSeparator))
        }
        if !row.ownerNames.isEmpty {
            meta.append(language.label("持有") + language.labelSeparator + row.ownerNames.joined(separator: language.listSeparator))
        }
        if !row.sceneNames.isEmpty {
            meta.append(language.label("出现") + language.labelSeparator + row.sceneNames.joined(separator: language.listSeparator))
        }
        if !row.tags.isEmpty {
            meta.append(language.label("标签") + language.labelSeparator + row.tags.joined(separator: language.listSeparator))
        }
        if !meta.isEmpty {
            result.append(paragraph(
                meta.joined(separator: language.columnSeparator),
                font: regular(8.5),
                color: NSColor(white: 0.45, alpha: 1),
                indent: 10,
                after: 2
            ))
        }
        return result
    }
}
