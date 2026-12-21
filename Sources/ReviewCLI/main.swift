import Darwin
import Foundation
import ReviewCore

struct CLIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct ResponseStatus: Decodable {
    let status: String
    let error: String?
}

struct LiveEvent: Encodable {
    let event: String
    let session: String?
    let feedback: LiveReview.Feedback?
}

func emitLive(_ event: LiveEvent) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    var data = try encoder.encode(event)
    data.append(0x0A)
    try FileHandle.standardOutput.write(contentsOf: data)
}

func publishUpdate(session: String, id: UUID, message: String?) throws {
    let directory = URL(fileURLWithPath: session, isDirectory: true).standardizedFileURL
    let files = FileManager.default
    let prefix = ReviewRequest.directoryPrefix
    guard directory.lastPathComponent.hasPrefix(prefix),
          UUID(uuidString: String(directory.lastPathComponent.dropFirst(prefix.count))) != nil,
          directory.deletingLastPathComponent().resolvingSymlinksInPath() == files.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath()
    else { throw CLIError("Use o caminho de sessão retornado pelo evento ready.") }
    let request = try JSONDecoder().decode(ReviewRequest.self, from: Data(contentsOf:
        directory.appendingPathComponent(ReviewRequest.filename)))
    guard request.live != nil else { throw CLIError("Esta sessão não está no modo ao vivo.") }
    let feedback = try JSONDecoder().decode(LiveReview.Feedback.self, from: Data(contentsOf:
        LiveReview.feedbackURL(in: directory)))
    guard feedback.id == id else { throw CLIError("Este feedback já foi processado.") }
    let target = LiveReview.updateURL(for: id, in: directory)
    let temporary = directory.appendingPathComponent(UUID().uuidString + ".tmp")
    defer { try? files.removeItem(at: temporary) }
    let update = try LiveReview.Update(reloading: request, message: message)
    try JSONEncoder().encode(update).write(to: temporary, options: .atomic)
    try files.linkItem(at: temporary, to: target)
}

func stderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func applicationBundle() throws -> (URL, Bundle) {
    let environment = ProcessInfo.processInfo.environment
    let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
        .resolvingSymlinksInPath()
    let executableDirectory = executable.deletingLastPathComponent()
    let containingBundle = executableDirectory.deletingLastPathComponent().deletingLastPathComponent()
    let defaultApp = containingBundle.pathExtension == "app"
        ? containingBundle
        : executableDirectory.appendingPathComponent("Markdown Review.app")
    let app = environment["MARKDOWN_REVIEW_APP"].map { URL(fileURLWithPath: $0) } ?? defaultApp
    guard let bundle = Bundle(url: app), bundle.executableURL != nil else {
        throw CLIError("App não encontrado em \(app.path). Rode ./build.sh ou defina MARKDOWN_REVIEW_APP.")
    }
    return (app, bundle)
}

func openPullRequest(_ launch: PullRequestLaunch) throws {
    let (app, bundle) = try applicationBundle()
    guard bundle.object(forInfoDictionaryKey: "MarkdownReviewPullRequest") as? Bool == true else {
        throw CLIError("Atualize o app Markdown Review para usar --pr.")
    }
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(PullRequestLaunch.directoryPrefix + UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    do {
        let request = directory.appendingPathComponent(PullRequestLaunch.filename)
        try JSONEncoder().encode(launch).write(to: request, options: .atomic)
        let opener = Process()
        opener.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        opener.arguments = ["-a", app.path, request.path]
        opener.standardOutput = FileHandle.standardError
        try opener.run()
        opener.waitUntilExit()
        guard opener.terminationStatus == 0 else {
            throw CLIError("O macOS não conseguiu abrir a janela de revisão do Pull Request.")
        }
    } catch {
        try? files.removeItem(at: directory)
        throw error
    }
}

func review(paths: [String], codeReview: Bool, sourceRoot: String?, stdinTitle: String?,
            readOnly: Bool, documentsJSON: Bool, interactionJSON: Bool, format: ReviewInput.Format?,
            language: String?, firstLine: Int?, live: Bool) throws -> Int32 {
    let files = FileManager.default
    let (app, bundle) = try applicationBundle()
    if live, bundle.object(forInfoDictionaryKey: "MarkdownReviewLive") as? Bool != true {
        throw CLIError("Este bundle do Markdown Review precisa ser atualizado para usar --live.")
    }

    var seen = Set<String>()
    var sources: [URL] = []
    let root = sourceRoot.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL }
    if let root, (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
        throw CLIError("Pasta de referência inválida: \(root.path).")
    }
    for path in paths {
        let source = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        let resolved = source.resolvingSymlinksInPath()
        guard (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              files.isReadableFile(atPath: source.path) else {
            throw CLIError("Não foi possível ler \(source.path).")
        }
        if seen.insert(resolved.path).inserted { sources.append(source) }
    }

    let documents: [ReviewInput]
    let interaction: ReviewInteraction?
    if interactionJSON {
        let payload = try FileHandle.standardInput.readToEnd() ?? Data()
        let input = try JSONDecoder().decode(InteractionInput.self, from: payload)
        documents = input.documents ?? []
        interaction = input.interaction
    } else if documentsJSON {
        let payload = try FileHandle.standardInput.readToEnd() ?? Data()
        documents = try JSONDecoder().decode([ReviewInput].self, from: payload)
        interaction = nil
    } else {
        let mode: ReviewInput.Mode = readOnly ? .reading : .review
        var entries = sources.map { ReviewInput(url: $0, mode: mode, format: format, language: language) }
        if let stdinTitle {
            let payload = try FileHandle.standardInput.readToEnd() ?? Data()
            guard let text = String(data: payload, encoding: .utf8) else {
                throw CLIError("O texto da entrada padrão precisa estar em UTF-8.")
            }
            entries.append(try ReviewInput(text: text, title: stdinTitle, mode: mode, format: format,
                                           language: language, firstLine: firstLine))
        }
        documents = entries
        interaction = nil
    }
    let reviewRequest = try ReviewRequest(documents: documents, codeReview: codeReview, sourceRoot: root,
                                          interaction: interaction, live: live ? .init(sourceRoot: root) : nil)
    let directory = files.temporaryDirectory.appendingPathComponent(ReviewRequest.directoryPrefix + UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false,
                              attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }

    let request = directory.appendingPathComponent(ReviewRequest.filename)
    let response = directory.appendingPathComponent(ReviewRequest.responseFilename)
    try JSONEncoder().encode(reviewRequest)
        .write(to: request, options: .atomic)

    let interrupts = [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let handler = DispatchSource.makeSignalSource(signal: number, queue: .global())
        handler.setEventHandler {
            try? FileManager.default.removeItem(at: directory)
            Darwin.exit(128 + number)
        }
        handler.resume()
        return handler
    }
    defer { interrupts.forEach { $0.cancel() } }

    let opener = Process()
    opener.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    opener.arguments = ["-a", app.path, request.path]
    opener.standardOutput = FileHandle.standardError
    try opener.run()
    opener.waitUntilExit()
    guard opener.terminationStatus == 0 else {
        throw CLIError("O macOS não conseguiu abrir a janela de revisão.")
    }

    let count = documents.count
    if interaction != nil {
        stderr("Aguardando a resposta da interação…")
    } else {
        stderr(reviewRequest.snapshots.isEmpty
               ? "Aguardando a leitura de \(count) documento(s)…"
               : "Aguardando a revisão de \(count) documento(s)…")
    }
    if live { try emitLive(.init(event: "ready", session: directory.path, feedback: nil)) }
    let feedbackURL = LiveReview.feedbackURL(in: directory)
    var lastFeedback: UUID?
    while !files.fileExists(atPath: response.path) {
        if live, let data = try? Data(contentsOf: feedbackURL) {
            let feedback = try JSONDecoder().decode(LiveReview.Feedback.self, from: data)
            if lastFeedback != feedback.id {
                try emitLive(.init(event: "feedback", session: nil, feedback: feedback))
                lastFeedback = feedback.id
            }
        }
        Thread.sleep(forTimeInterval: 0.2)
    }

    let data = try Data(contentsOf: response)
    let result = try JSONDecoder().decode(ResponseStatus.self, from: data)
    switch result.status {
    case "completed":
        if live {
            let review = try JSONSerialization.jsonObject(with: data)
            var line = try JSONSerialization.data(withJSONObject: ["event": "result", "review": review])
            line.append(0x0A)
            try FileHandle.standardOutput.write(contentsOf: line)
        } else {
            try FileHandle.standardOutput.write(contentsOf: data)
        }
        return 0
    case "cancelled":
        if live { try emitLive(.init(event: "cancelled", session: nil, feedback: nil)) }
        stderr("Revisão cancelada.")
        return 2
    default:
        throw CLIError(result.error ?? "O app retornou uma resposta de revisão inválida.")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args == ["--help"] || args == ["-h"] {
    print("""
    Uso: markdown-review [--code-review | --read-only] [--source-root PASTA] [--] ARQUIVO [OUTRO ...]
         markdown-review [--read-only] [--format FORMATO] [--language LINGUAGEM] --stdin TÍTULO
         markdown-review [--code-review] [--source-root PASTA] --documents-json
         markdown-review [--source-root PASTA] --interaction-json
         markdown-review --live [--source-root PASTA] -- ARQUIVO.md [OUTRO.md ...]
         markdown-review --live-update SESSÃO ID [--message MENSAGEM]
         markdown-review --pr URL [--project PASTA]
         markdown-review --help

    Solicita revisão humana de código, texto ou Markdown na sessão gráfica atual do macOS.

    Revisão manual de Pull Request do GitHub
      markdown-review --pr https://github.com/owner/repo/pull/123 --project ~/projetos/repo
      Sem --project, usa a pasta atual. Use gh auth login para autenticar.
      O comando abre a janela e retorna. O envio da revisão é feito na janela.

    Fluxo para agentes
      1. Passe todos os arquivos em um único comando, entre aspas se houver espaços.
         markdown-review -- "docs/spec.md" "docs/tasks/implementacao.md"
      2. Diga ao revisor que a janela foi aberta. Ele pode clicar em
         “Aprovar” sem comentários ou em “Pedir correção” com comentários
         no texto ou no campo de comentário geral. Mantenha a mesma execução ativa durante a revisão. Se o
         executor devolver uma sessão pendente, aguarde essa sessão.
      3. Leia o status de saída e, no sucesso, interprete o JSON.

    Saída
      0   Revisão concluída. stdout contém um objeto JSON, inclusive
          quando comments está vazio.
      2   Revisão cancelada. stdout fica vazio.
      1   Falha. Leia a mensagem em stderr.
      64  Uso inválido. Consulte --help.
      As mensagens de andamento vão para stderr.

    JSON da revisão
      status é "completed". Use decision para saber o que o revisor enviou:
        "approved"           Aprovação explícita, sem comentários.
        "changes_requested"  Pedido de correção com comentários.
      Os dois resultados saem com código 0 e decision vale para o conjunto.
      Um arquivo (schemaVersion 1) tem source e comments no objeto principal.
      Vários arquivos (schemaVersion 2) têm files, com source e comments por
      arquivo, inclusive para arquivos sem comentários. A ordem é a da chamada.
      source.path identifica o arquivo e source.sha256 identifica a versão
      revisada. Compare o SHA-256 antes de aplicar comentários.
      Cada item em comments tem body e targets. Em cada alvo, sourceExcerpt
      contém o Markdown original e sourceRange localiza o elemento. Linhas e
      colunas começam em 1, colunas contam bytes UTF-8 e o fim é exclusivo.
      Quando houver seleção de texto, selection.quote contém o trecho e
      startUTF16 e endUTF16 são índices no texto renderizado do bloco.
      Use os comentários conforme a solicitação do usuário. A CLI só coleta
      feedback.

    Comentário geral
      O campo opcional vale para a revisão inteira e aparece no JSON na
      propriedade generalComment quando preenchido.

    Revisão ao vivo
      Abra arquivos Markdown com --live quando autorizado a editá-los.
      Leia stdout linha a linha. O evento ready entrega session. Cada
      feedback entrega feedback.id, feedback.files (com source e comments)
      e, quando houver, feedback.generalComment. Compare source.sha256 antes
      de usar as âncoras. Se o arquivo mudou, localize o trecho pelo conteúdo.
      Edite os arquivos revisados e execute --live-update SESSÃO ID para
      publicar a versão atual. Use --message para explicar o resultado,
      inclusive quando o comentário não tiver gerado uma alteração.
      Continue lendo a mesma execução até result (com o JSON em review)
      ou cancelled. A aprovação só vale para as versões que o app exibiu.
      Congelar segura novos envios e a exibição de versões. Se o revisor
      concluir com feedback congelado, ele chega no resultado final.

    Texto sem arquivo
      Passe texto UTF-8 na entrada padrão com --stdin TÍTULO. Use --read-only
      para abrir apenas para leitura, inclusive quando passar arquivos.
      Com --documents-json, envie uma lista JSON na entrada padrão. Cada entrada
      tem text e title, ou path para um arquivo. O campo mode pode ser "review"
      (padrão) ou "reading". O resultado inclui apenas entradas em revisão.
      Textos aparecem com source.path no formato "inline:UUID", source.title
      e source.sha256 dos bytes recebidos. Uma sessão apenas de leitura retorna
      status "completed", mode "reading" e files vazio.

    Código e texto simples
      Abra arquivos de código pela extensão. Para enviar um trecho direto:
        printf '%s' 'let total = 42' | markdown-review --language swift --first-line 30 --stdin "Trecho"
      --format aceita markdown, text ou code. --language escolhe a gramática
      de código e --first-line define a numeração inicial de um trecho.
      Com --documents-json, use format, language e firstLine em cada entrada.
      Comentários de código podem apontar para uma linha ou seleção de linhas.

    Arquivos de referência
      Use um link Markdown, um caminho entre crases ou no texto. Exemplos:
        [Código](Sources/Review.swift#L12-L18)
        `Sources/Review.swift:12`
      Arquivos de texto locais disponíveis aparecem na árvore. A resolução
      começa na pasta do Markdown e também procura a partir da raiz do Git.
      Use --source-root PASTA se o relatório estiver fora do repositório.

    Revisão de achados de código
      markdown-review --code-review -- achados.md
      Use um item de lista Markdown de nível superior por achado. Os subitens
      fazem parte do mesmo achado. O revisor pode comentar, aprovar ou dispensar
      qualquer item. Ao concluir, itens pendentes são aprovados.
      O JSON tem schemaVersion 3, mode "code_review" e files com source e items.
      Cada item traz target, decision ("approved" ou "dismissed") e comment
      quando preenchido. Use os itens aprovados ao preparar comentários para
      um PR e mantenha os dispensados fora da publicação.
      Comentários pontuais de arquivos sem achados aparecem em files[].comments.

    Interface configurada pelo agente
      Envie um objeto JSON com interaction e, opcionalmente, documents.
      interaction.actions define os botões de conclusão por id e label.
      Use style primary, secondary ou destructive e requires para indicar campos
      exigidos por um botão. O app só registra qual ação a pessoa escolheu.
      interaction.fields aceita controles text, multiline, choice e toggle.
      Use comments.inline, comments.general ou comments.findings para mostrar
      caixas de comentário. findingActions define as opções por item de lista.
      O retorno usa schemaVersion 4, mode "interaction", action, values e files.
      Consulte o README para um exemplo com os campos e a resposta.

    MARKDOWN_REVIEW_APP define o caminho de outro bundle do app.
    """)
    exit(0)
}

func usage() -> Never {
    stderr("Uso: markdown-review com arquivos, --stdin TÍTULO, --documents-json ou --interaction-json. Consulte markdown-review --help.")
    exit(64)
}

if args.first == "--live-update" {
    guard args.count == 3 || (args.count == 5 && args[3] == "--message"),
          let id = UUID(uuidString: args[2]) else { usage() }
    do {
        try publishUpdate(session: args[1], id: id, message: args.count == 5 ? args[4] : nil)
        exit(0)
    } catch {
        stderr("markdown-review: \(error.localizedDescription)")
        exit(1)
    }
}

if args.first == "--pr" {
    guard args.count == 2 || (args.count == 4 && args[2] == "--project"), !args[1].hasPrefix("--") else { usage() }
    let launch: PullRequestLaunch
    do {
        let folder = args.count == 4 ? (args[3] as NSString).expandingTildeInPath : FileManager.default.currentDirectoryPath
        launch = try PullRequestLaunch(link: args[1], folder: URL(fileURLWithPath: folder, isDirectory: true))
    } catch {
        stderr("markdown-review: \(error.localizedDescription)")
        exit(64)
    }
    do {
        try openPullRequest(launch)
        exit(0)
    } catch {
        stderr("markdown-review: \(error.localizedDescription)")
        exit(1)
    }
}

var codeReview = false
var sourceRoot: String?
var stdinTitle: String?
var readOnly = false
var documentsJSON = false
var interactionJSON = false
var format: ReviewInput.Format?
var language: String?
var firstLine: Int?
var live = false
var operands = args[...]
while let option = operands.first, option.hasPrefix("--"), option != "--" {
    operands = operands.dropFirst()
    switch option {
    case "--code-review" where !codeReview:
        codeReview = true
    case "--source-root" where sourceRoot == nil:
        guard let root = operands.first, !root.isEmpty, !root.hasPrefix("-") else { usage() }
        sourceRoot = root
        operands = operands.dropFirst()
    case "--stdin" where stdinTitle == nil:
        guard let title = operands.first, !title.hasPrefix("--") else { usage() }
        stdinTitle = title
        operands = operands.dropFirst()
    case "--read-only" where !readOnly:
        readOnly = true
    case "--live" where !live:
        live = true
    case "--documents-json" where !documentsJSON:
        documentsJSON = true
    case "--interaction-json" where !interactionJSON:
        interactionJSON = true
    case "--format" where format == nil:
        guard let value = operands.first, let parsed = ReviewInput.Format(rawValue: value) else { usage() }
        format = parsed
        operands = operands.dropFirst()
    case "--language" where language == nil:
        guard let value = operands.first, !value.isEmpty, !value.hasPrefix("-") else { usage() }
        language = value
        operands = operands.dropFirst()
    case "--first-line" where firstLine == nil:
        guard let value = operands.first, let parsed = Int(value), (1...1_000_000_000).contains(parsed) else { usage() }
        firstLine = parsed
        operands = operands.dropFirst()
    default:
        usage()
    }
}
let paths = operands.first == "--" ? Array(operands.dropFirst()) : Array(operands)
guard !paths.isEmpty || stdinTitle != nil || documentsJSON || interactionJSON,
      operands.first == "--" || paths.allSatisfy({ !$0.hasPrefix("-") }),
      !(documentsJSON || interactionJSON) || (paths.isEmpty && stdinTitle == nil && !readOnly
                                             && format == nil && language == nil && firstLine == nil),
      !interactionJSON || (!documentsJSON && !codeReview),
      language == nil || format == nil || format == .code,
      firstLine == nil || (stdinTitle != nil && (format == .code || format == .text || language != nil)),
      !readOnly || !codeReview,
      !live || (!codeReview && !readOnly && !documentsJSON && !interactionJSON && stdinTitle == nil
                && language == nil && (format == nil || format == .markdown)
                && paths.allSatisfy { ["md", "mdown", "markdown"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) })
else { usage() }

do {
    exit(try review(paths: paths, codeReview: codeReview, sourceRoot: sourceRoot, stdinTitle: stdinTitle,
                    readOnly: readOnly, documentsJSON: documentsJSON, interactionJSON: interactionJSON, format: format,
                    language: language, firstLine: firstLine, live: live))
} catch {
    stderr("markdown-review: \(error.localizedDescription)")
    exit(1)
}
