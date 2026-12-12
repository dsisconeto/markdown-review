import Foundation

struct ReviewTreeNode: Identifiable {
    let id: String
    let name: String
    let file: ReviewFile?
    let children: [ReviewTreeNode]

    private typealias LocatedFile = (file: ReviewFile, components: [String])

    @MainActor static func build(_ files: [ReviewFile]) -> [ReviewTreeNode] {
        guard files.count > 1 else { return [] }
        let paths: [LocatedFile] = files.map { ($0, $0.sourceURL.pathComponents) }
        let first = paths[0].components
        let common = first.indices.dropLast().prefix { index in
            paths.allSatisfy { index < $0.components.count - 1 && $0.components[index] == first[index] }
        }.count
        return buildLevel(paths, depth: common)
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
