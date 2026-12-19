import Foundation
import Observation
import ReviewCore

@MainActor @Observable
final class SessionSearch {
    enum Scope: Hashable {
        case currentFile
        case allFiles
    }

    struct Result: Equatable {
        let file: String
        let match: RenderedTextSearch.Match
    }

    struct IndexRequest: Equatable {
        let id: UUID
        let paths: [String]
        let documents: [String]
    }

    struct CanvasState: Equatable {
        let matches: [RenderedTextSearch.Match]
        let active: Int?
        let reveal: Int?

        static let empty = Self(matches: [], active: nil, reveal: nil)
    }

    private(set) var isOpen = false
    private(set) var query = ""
    private(set) var scope = Scope.currentFile
    private(set) var focusRequest = 0
    private(set) var indexRequest: IndexRequest?
    private(set) var results: [Result] = []
    private(set) var selection: Int?
    private(set) var indexFailed = false
    private var reveal = 0
    private var revealFile: String?
    private var index: [String: [String]]?

    var selected: Result? { selection.map { results[$0] } }

    func open() {
        isOpen = true
        focusRequest += 1
    }

    func close() {
        isOpen = false
        query = ""
        scope = .currentFile
        revealFile = nil
        results = []
        selection = nil
        indexFailed = false
    }

    func setQuery(_ query: String, session: ReviewSession) {
        self.query = query
        refresh(session, navigation: .first)
    }

    func setScope(_ scope: Scope, session: ReviewSession) {
        self.scope = scope
        refresh(session, navigation: .preserve(selected))
    }

    func activeFileChanged(in session: ReviewSession) {
        guard isOpen, selected?.file != session.activeFile?.id else { return }
        revealFile = nil
        if scope == .currentFile {
            refresh(session, navigation: .displayedFile)
        } else {
            // A file-tree jump keeps its destination and does not scroll to a search result.
            selection = results.firstIndex { $0.file == session.activeFile?.id }
            if indexRequest != nil { pendingNavigation = .displayedFile }
        }
    }

    func documentsChanged(in session: ReviewSession) {
        index = nil
        indexRequest = nil
        indexFailed = false
        revealFile = nil
        refresh(session, navigation: .displayedFile)
    }

    func receiveIndex(_ blocks: [[String]]?, requestID: UUID, session: ReviewSession) {
        guard let request = indexRequest, requestID == request.id else { return }
        indexRequest = nil
        guard let blocks, blocks.count == request.paths.count else {
            indexFailed = isOpen && !query.isEmpty
            return
        }
        index = Dictionary(uniqueKeysWithValues: zip(request.paths, blocks))
        refresh(session, navigation: pendingNavigation)
    }

    func move(_ direction: Int, in session: ReviewSession) {
        guard !results.isEmpty else { return }
        let previous = selection ?? (direction > 0 ? -1 : 0)
        select((previous + direction + results.count) % results.count, in: session)
    }

    func canvas(for file: ReviewFile) -> CanvasState {
        let matches = results.filter { $0.file == file.id }.map(\.match)
        let active = selected.flatMap { $0.file == file.id ? matches.firstIndex(of: $0.match) : nil }
        return CanvasState(matches: matches, active: active, reveal: revealFile == file.id ? reveal : nil)
    }

    func fileLabel(in session: ReviewSession) -> String? {
        guard scope == .allFiles, let selected, let file = session.activeFile, file.id == selected.file else { return nil }
        return session.allFiles.contains { $0.id != file.id && $0.name == file.name } ? file.locationLabel : file.name
    }

    private enum Navigation {
        case first
        case preserve(Result?)
        case displayedFile
    }

    private var pendingNavigation = Navigation.first

    private func refresh(_ session: ReviewSession, navigation: Navigation) {
        revealFile = nil
        results = []
        selection = nil
        indexFailed = false
        guard isOpen, !query.isEmpty else { return }
        guard let index else {
            pendingNavigation = navigation
            if indexRequest == nil {
                let files = session.allFiles
                indexRequest = IndexRequest(id: UUID(), paths: files.map(\.id), documents: files.map(\.document.html))
            }
            return
        }

        let paths = scope == .currentFile
            ? session.activeFile.map { [$0.id] } ?? []
            : session.searchOrder
        results = paths.flatMap { path in
            RenderedTextSearch.matches(query, in: index[path] ?? []).map { Result(file: path, match: $0) }
        }
        guard !results.isEmpty else { return }
        switch navigation {
        case .first:
            select(0, in: session)
        case .preserve(let result):
            select(result.flatMap { results.firstIndex(of: $0) } ?? 0, in: session)
        case .displayedFile:
            selection = results.firstIndex { $0.file == session.activeFile?.id }
        }
    }

    private func select(_ selection: Int, in session: ReviewSession) {
        self.selection = selection
        reveal += 1
        revealFile = selected?.file
        if selected?.file != session.activeFile?.id {
            session.activeFile = session.allFiles.first { $0.id == selected?.file }
        }
    }
}
