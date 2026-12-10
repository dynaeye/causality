import Foundation

/// 资料库与旁白卡的落地实现。撤销与 AI 采纳都走同一条机械路径。
extension EditOperation {
    func applyLibraryEntryChange(to project: inout StoryProject) throws {
        switch self {
        case let .insertLibraryEntry(value, index):
            guard !project.library.contains(where: { $0.id == value.id }) else {
                throw EditError.duplicateID("资料 \(value.id)")
            }
            project.library.insert(value, at: clamped(index, project.library.count))

        case let .deleteLibraryEntry(value, _):
            guard let position = project.library.firstIndex(where: { $0.id == value.id }) else {
                throw EditError.invalidOperation("资料不存在：\(value.id)")
            }
            project.library.remove(at: position)

        case let .replaceLibraryEntry(before, after):
            guard let position = project.library.firstIndex(where: { $0.id == before.id }) else {
                throw EditError.invalidOperation("资料不存在：\(before.id)")
            }
            project.library[position] = after

        default:
            throw EditError.invalidOperation("资料操作收到 \(self)")
        }
    }

    func applyAmbientLineChange(to project: inout StoryProject) throws {
        switch self {
        case let .insertAmbientLine(value, index):
            guard !project.ambientLines.contains(where: { $0.id == value.id }) else {
                throw EditError.duplicateID("旁白 \(value.id)")
            }
            project.ambientLines.insert(value, at: clamped(index, project.ambientLines.count))

        case let .deleteAmbientLine(value, _):
            guard let position = project.ambientLines.firstIndex(where: { $0.id == value.id }) else {
                throw EditError.invalidOperation("旁白不存在：\(value.id)")
            }
            project.ambientLines.remove(at: position)

        case let .replaceAmbientLine(before, after):
            guard let position = project.ambientLines.firstIndex(where: { $0.id == before.id }) else {
                throw EditError.invalidOperation("旁白不存在：\(before.id)")
            }
            project.ambientLines[position] = after

        default:
            throw EditError.invalidOperation("旁白操作收到 \(self)")
        }
    }
}

extension EditOperation {
    func applyCategoryChange(to project: inout StoryProject) throws {
        switch self {
        case let .insertCategory(value, index):
            guard !project.libraryCategories.contains(where: { $0.id == value.id }) else {
                throw EditError.duplicateID("分类 \(value.id)")
            }
            project.libraryCategories.insert(value, at: clamped(index, project.libraryCategories.count))

        case let .deleteCategory(value, _):
            guard let position = project.libraryCategories.firstIndex(where: { $0.id == value.id }) else {
                throw EditError.invalidOperation("分类不存在：\(value.id)")
            }
            project.libraryCategories.remove(at: position)

        case let .replaceCategory(before, after):
            guard let position = project.libraryCategories.firstIndex(where: { $0.id == before.id }) else {
                throw EditError.invalidOperation("分类不存在：\(before.id)")
            }
            project.libraryCategories[position] = after

        default:
            throw EditError.invalidOperation("分类操作收到 \(self)")
        }
    }

    func applyRecipeChange(to project: inout StoryProject) throws {
        switch self {
        case let .insertRecipe(value, index):
            guard !project.libraryRecipes.contains(where: { $0.id == value.id }) else {
                throw EditError.duplicateID("配方 \(value.id)")
            }
            project.libraryRecipes.insert(value, at: clamped(index, project.libraryRecipes.count))

        case let .deleteRecipe(value, _):
            guard let position = project.libraryRecipes.firstIndex(where: { $0.id == value.id }) else {
                throw EditError.invalidOperation("配方不存在：\(value.id)")
            }
            project.libraryRecipes.remove(at: position)

        case let .replaceRecipe(before, after):
            guard let position = project.libraryRecipes.firstIndex(where: { $0.id == before.id }) else {
                throw EditError.invalidOperation("配方不存在：\(before.id)")
            }
            project.libraryRecipes[position] = after

        default:
            throw EditError.invalidOperation("配方操作收到 \(self)")
        }
    }
}
