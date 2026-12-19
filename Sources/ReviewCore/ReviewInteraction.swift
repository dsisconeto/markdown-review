import Foundation

public enum InteractionValue: Codable, Equatable {
    case text(String)
    case boolean(Bool)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) { self = .text(value) }
        else { self = .boolean(try container.decode(Bool.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let value): try container.encode(value)
        case .boolean(let value): try container.encode(value)
        }
    }

    public var string: String? {
        if case .text(let value) = self { return value }
        return nil
    }
}

public struct ReviewInteraction: Codable {
    public struct Option: Codable, Identifiable {
        public let id: String
        public let label: String
    }

    public struct Action: Codable, Identifiable {
        public enum Style: String, Codable { case primary, secondary, destructive }

        public let id: String
        public let label: String
        public let style: Style?
        public let requires: [String]?
        public let requireAllFindings: Bool?
    }

    public struct Field: Codable, Identifiable {
        public enum Kind: String, Codable { case text, multiline, choice, toggle }

        public let id: String
        public let label: String
        public let type: Kind
        public let options: [Option]?
        public let defaultValue: InteractionValue?

        public func accepts(_ value: InteractionValue) -> Bool {
            switch (type, value) {
            case (.text, .text), (.multiline, .text), (.toggle, .boolean): true
            case (.choice, .text(let option)): options?.contains { $0.id == option } == true
            default: false
            }
        }
    }

    public struct CommentControls: Codable {
        public let inline: Bool?
        public let general: Bool?
        public let findings: Bool?
    }

    public let title: String?
    public let instructions: String?
    public let actions: [Action]
    public let fields: [Field]
    public let comments: CommentControls?
    public let findingActions: [Option]?
    public let defaultFindingAction: String?

    private enum CodingKeys: String, CodingKey {
        case title, instructions, actions, fields, comments, findingActions, defaultFindingAction
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        instructions = try container.decodeIfPresent(String.self, forKey: .instructions)
        actions = try container.decode([Action].self, forKey: .actions)
        fields = try container.decodeIfPresent([Field].self, forKey: .fields) ?? []
        comments = try container.decodeIfPresent(CommentControls.self, forKey: .comments)
        findingActions = try container.decodeIfPresent([Option].self, forKey: .findingActions)
        defaultFindingAction = try container.decodeIfPresent(String.self, forKey: .defaultFindingAction)
        try validate()
    }

    private func validate() throws {
        try validateLabels(actions.map { ($0.id, $0.label) }, name: "actions", allowsEmpty: false)
        try validateLabels(fields.map { ($0.id, $0.label) }, name: "fields")
        let fieldIDs = Set(fields.map(\.id))
        for action in actions {
            guard (action.requires ?? []).allSatisfy(fieldIDs.contains) else {
                throw InteractionSpecError("A ação \(action.id) exige um campo desconhecido.")
            }
            if action.requireAllFindings == true && findingActions == nil {
                throw InteractionSpecError("requireAllFindings precisa de findingActions.")
            }
        }
        for field in fields {
            if field.type == .choice {
                try validateLabels((field.options ?? []).map { ($0.id, $0.label) },
                                   name: "options de \(field.id)", allowsEmpty: false)
            } else if field.options != nil {
                throw InteractionSpecError("options só se aplica aos campos choice.")
            }
            if let value = field.defaultValue, !field.accepts(value) {
                throw InteractionSpecError("defaultValue inválido para o campo \(field.id).")
            }
        }
        if let findingActions {
            try validateLabels(findingActions.map { ($0.id, $0.label) }, name: "findingActions", allowsEmpty: false)
        }
        if let defaultFindingAction, findingActions?.contains(where: { $0.id == defaultFindingAction }) != true {
            throw InteractionSpecError("defaultFindingAction precisa identificar uma opção de findingActions.")
        }
    }

    private func validateLabels(_ entries: [(id: String, label: String)], name: String,
                                allowsEmpty: Bool = true) throws {
        guard allowsEmpty || !entries.isEmpty else { throw InteractionSpecError("Informe pelo menos uma entrada em \(name).") }
        guard Set(entries.map(\.id)).count == entries.count,
              entries.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  && !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw InteractionSpecError("Use IDs únicos e rótulos preenchidos em \(name).")
        }
    }
}

public struct InteractionInput: Decodable {
    public let interaction: ReviewInteraction
    public let documents: [ReviewInput]?
}

public struct InteractionResult: Encodable {
    public struct Finding: Encodable {
        public let target: ReviewTarget
        public let action: String?
        public let comment: String?

        public init(target: ReviewTarget, action: String?, comment: String?) {
            self.target = target
            self.action = action
            self.comment = comment
        }
    }

    public struct File: Encodable {
        public let source: DocumentIdentity
        public let comments: [ReviewComment]?
        public let items: [Finding]?

        public init(source: DocumentIdentity, comments: [ReviewComment]?, items: [Finding]?) {
            self.source = source
            self.comments = comments
            self.items = items
        }
    }

    public let schemaVersion = 4
    public let mode = "interaction"
    public let status: ReviewResult.Status
    public let action: String?
    public let values: [String: InteractionValue]?
    public let files: [File]?
    public let generalComment: String?

    public init(status: ReviewResult.Status, action: String? = nil, values: [String: InteractionValue]? = nil,
                files: [File]? = nil, generalComment: String? = nil) {
        self.status = status
        self.action = action
        self.values = values
        self.files = files
        self.generalComment = generalComment
    }

    public func json() throws -> Data { try encodeReviewJSON(self) }
}

private struct InteractionSpecError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
