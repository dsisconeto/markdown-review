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

func review(paths: [String]) throws -> Int32 {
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
    for path in paths {
        let source = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        let resolved = source.resolvingSymlinksInPath()
        guard (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              files.isReadableFile(atPath: source.path) else {
            throw CLIError("Não foi possível ler \(source.path).")
        }
        if seen.insert(resolved.path).inserted { sources.append(source) }
    }

    let directory = files.temporaryDirectory.appendingPathComponent(ReviewRequest.directoryPrefix + UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false,
                              attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }

    let request = directory.appendingPathComponent(ReviewRequest.filename)
    let response = directory.appendingPathComponent(ReviewRequest.responseFilename)
    let snapshots = try sources.map(ReviewSnapshot.init(url:))
    try JSONEncoder().encode(ReviewRequest(snapshots: snapshots)).write(to: request, options: .atomic)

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

    let description = sources.count == 1 ? sources[0].lastPathComponent : "\(sources.count) arquivos"
    stderr("Aguardando a revisão de \(description)…")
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
    Uso: markdown-review [--] ARQUIVO.md [OUTRO.md ...]
         markdown-review --help

    Solicita revisão humana de um ou mais arquivos Markdown na sessão gráfica atual do macOS.

    Fluxo para agentes
      1. Passe todos os arquivos em um único comando, entre aspas se houver espaços.
         markdown-review -- "docs/spec.md" "docs/tasks/implementacao.md"
      2. Diga ao revisor que a janela foi aberta. Ele pode clicar em
         “Aprovar” sem comentários ou em “Pedir correção” com comentários
         salvos em qualquer arquivo da revisão. Mantenha a mesma execução ativa durante a revisão. Se o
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

    MARKDOWN_REVIEW_APP define o caminho de outro bundle do app.
    """)
    exit(0)
}

let paths = args.first == "--" ? Array(args.dropFirst()) : args
guard !paths.isEmpty, args.first == "--" || paths.allSatisfy({ !$0.hasPrefix("-") }) else {
    stderr("Uso: markdown-review [--] ARQUIVO.md [OUTRO.md ...]. Consulte markdown-review --help.")
    exit(64)
}

do {
    exit(try review(paths: paths))
} catch {
    stderr("markdown-review: \(error.localizedDescription)")
    exit(1)
}
