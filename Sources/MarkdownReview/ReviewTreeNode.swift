import Foundation

struct ReviewTreeNode: Identifiable {
    let id: String
    let name: String
    let file: ReviewFile?
    let children: [ReviewTreeNode]

    private typealias LocatedFile = (file: ReviewFile, components: [String])

    var fileIDs: [String] {
        file == nil ? children.flatMap(\.fileIDs) : [id]
    }

    func contains(fileID: String) -> Bool {
        id == fileID || children.contains { $0.contains(fileID: fileID) }
    }

    @MainActor static func build(_ files: [ReviewFile]) -> [ReviewTreeNode] {
        guard files.count > 1 else { return [] }
        let paths: [LocatedFile] = files.compactMap { file in
            file.sourceURL.map { (file, $0.pathComponents) }
        }
        let inline = files.filter { $0.sourceURL == nil }.map {
            ReviewTreeNode(id: $0.id, name: $0.name, file: $0, children: [])
        }
        guard !paths.isEmpty else { return inline }
        let first = paths[0].components
        let common = first.indices.dropLast().prefix { index in
            paths.allSatisfy { index < $0.components.count - 1 && $0.components[index] == first[index] }
        }.count
        return inline + buildLevel(paths, depth: common)
    }

    @MainActor private static func buildLevel(_ paths: [LocatedFile], depth: Int) -> [ReviewTreeNode] {
        let groups = Dictionary(grouping: paths, by: { $0.components[depth] })
        var folders: [ReviewTreeNode] = []
        var leaves: [ReviewTreeNode] = []
        for (name, group) in groups {
            if group[0].components.count == depth + 1 {
                let file = group[0].file
                leaves.append(ReviewTreeNode(id: file.id, name: name, file: file, children: []))
            } else {
                let path = group[0].components.prefix(depth + 1).joined(separator: "/")
                folders.append(ReviewTreeNode(id: path, name: name, file: nil, children: buildLevel(group, depth: depth + 1)))
            }
        }
        let byName: (ReviewTreeNode, ReviewTreeNode) -> Bool = {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return folders.sorted(by: byName) + leaves.sorted(by: byName)
    }
}
