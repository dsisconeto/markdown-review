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

func stderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func review(paths: [String], codeReview: Bool, sourceRoot: String?, stdinTitle: String?,
            readOnly: Bool, documentsJSON: Bool, interactionJSON: Bool, format: ReviewInput.Format?,
            language: String?, firstLine: Int?) throws -> Int32 {
    let files = FileManager.default
    let environment = ProcessInfo.processInfo.environment
    let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
        .resolvingSymlinksInPath()
    let executableDirectory = executable.deletingLastPathComponent()
    let containingBundle = executableDirectory.deletingLastPathComponent().deletingLastPathComponent()
    let defaultApp = containingBundle.pathExtension == "app"
        ? containingBundle
        : executableDirectory.appendingPathComponent("Markdown Review.app")
    let app = environment["MARKDOWN_REVIEW_APP"].map { URL(fileURLWithPath: $0) } ?? defaultApp
    guard Bundle(url: app)?.executableURL != nil else {
        throw CLIError("App não encontrado em \(app.path). Rode ./build.sh ou defina MARKDOWN_REVIEW_APP.")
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
                                          interaction: interaction)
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
    while !files.fileExists(atPath: response.path) {
        Thread.sleep(forTimeInterval: 0.2)
    }

    let data = try Data(contentsOf: response)
    let result = try JSONDecoder().decode(ResponseStatus.self, from: data)
    switch result.status {
    case "completed":
        try FileHandle.standardOutput.write(contentsOf: data)
        return 0
    case "cancelled":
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
         markdown-review --help

    Solicita revisão humana de código, texto ou Markdown na sessão gráfica atual do macOS.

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

var codeReview = false
var sourceRoot: String?
var stdinTitle: String?
var readOnly = false
var documentsJSON = false
var interactionJSON = false
var format: ReviewInput.Format?
var language: String?
var firstLine: Int?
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
      !readOnly || !codeReview else { usage() }

do {
    exit(try review(paths: paths, codeReview: codeReview, sourceRoot: sourceRoot, stdinTitle: stdinTitle,
                    readOnly: readOnly, documentsJSON: documentsJSON, interactionJSON: interactionJSON, format: format,
                    language: language, firstLine: firstLine))
} catch {
    stderr("markdown-review: \(error.localizedDescription)")
    exit(1)
}
