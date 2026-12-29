# Markdown Review

**Leia e revise código, Markdown e texto no Mac. Use a integração MCP para devolver comentários e uma decisão ao agente.**

Revise uma proposta, confira um trecho de código e consulte os arquivos de contexto na mesma janela. A árvore de documentos mantém o acesso ao material e o resultado liga cada comentário pontual ao conteúdo revisado.

[Página do aplicativo](https://sisconeto.tech/markdown-review/) · [Integração MCP](#integração-mcp-com-o-codex) · [Compilar o projeto](#compilar-o-projeto)

![Plano de lançamento no Markdown Review com um comentário sobre a versão mínima do macOS vinculado à linha 7.](docs/revisao.webp)

## Primeira revisão

O app requer macOS 14 ou posterior. Na edição da Mac App Store, comece pelo Finder ou escolha **Arquivo → Revisar arquivos…**. O agente é opcional. Consulte a [página do aplicativo](https://sisconeto.tech/markdown-review/) para a disponibilidade da edição.

Peça a um agente com acesso ao Terminal do Mac que abra a revisão. Por exemplo:

> Quando terminar o plano, abra `plano.md` no Markdown Review e aguarde minha decisão. Se eu pedir correções, ajuste os trechos comentados e me mostre a nova versão.

1. **Marque o trecho.** Selecione uma frase e clique em **Comentar seleção** (⌘⇧M). Para comentar um bloco inteiro, use o botão **+**. Você também pode clicar em uma imagem ou em um diagrama Mermaid.
2. **Escreva o que precisa mudar.** Clique em **Salvar**. Na barra lateral, clique no comentário para voltar ao trecho ou abra o menu para editar ou excluir a anotação.
3. **Envie a decisão.** Com comentários salvos, clique em **Pedir correção**. Se estiver tudo certo e não houver comentários, clique em **Aprovar**.

O documento fica em modo de leitura. O agente recebe a decisão e pode editar o arquivo conforme suas instruções. Para revisar arquivos sem agente e exportar o resultado em JSON, escolha **Arquivo → Revisar arquivos…**.

Use **Comentário geral da revisão** para enviar uma observação sobre o conjunto de arquivos. O campo é opcional e o JSON devolve seu conteúdo em `generalComment`.

Durante uma revisão, abra **Editar → Buscar…** (⌘F) ou clique na lupa. Use **Neste arquivo** para buscar no documento visível ou **Todos** para incluir os arquivos e as referências carregados. Avance com ⌘G, volte com ⇧⌘G e feche com Esc no campo de busca.

Em uma revisão com vários documentos, a barra de navegação começa com a árvore **Arquivos** ou **Documentos** aberta. Quando o documento tem títulos, clique em qualquer um dos cabeçalhos para alternar entre a árvore e o **Sumário**. Cada lista mantém sua posição de rolagem ao alternar no mesmo documento.

O Markdown abre ocupando a largura disponível. Use **Largura de leitura** no cabeçalho para centralizar o conteúdo e **Largura total** para voltar a ocupar o painel central. A escolha vale para os documentos Markdown da janela atual. Os botões no cabeçalho mostram ou ocultam cada barra lateral. Arraste o divisor ao lado do documento para ajustar a largura da barra. Ao reabri-la, a janela recupera a largura escolhida quando há espaço.

Para examinar uma imagem ou um diagrama renderizado com mais detalhes, clique em **Expandir**. Use **−**, **+** e **Ajustar** para controlar a ampliação; **Fechar** retorna à leitura.

## Ler arquivos e cursos no Mac

Use **Abrir pasta ou arquivo…** no início ou **Arquivo → Abrir…** (⌘O) para abrir um ou mais arquivos Markdown ou escolher a pasta de um curso. A árvore da pasta mostra os módulos em ordem natural e abre primeiro o `README.md`, o `index.md` ou a primeira aula disponível. O sumário acompanha a aula ativa. Use **Voltar** e **Avançar** para retomar a aula e a posição de leitura ao seguir links.

No Finder, clique em um arquivo `.md`, `.markdown` ou `.mdown` com o botão direito e use **Abrir com → Markdown Review**. Para tornar o app padrão daquela extensão, selecione o arquivo, pressione ⌘I, escolha **Markdown Review** em **Abrir com** e clique em **Alterar Tudo…**. Repita para as outras extensões que quiser alterar.

O documento ocupa a largura disponível, com navegação aberta quando há arquivos ou sumário. O botão **Comentários** abre o painel das suas anotações. Use os botões do cabeçalho para fechar e reabrir as barras laterais e arraste os divisores para ajustar a largura. Selecione texto e use **Comentar seleção**, ou use o **+** ao lado de um bloco. O primeiro salvamento cria `.markdown-review.json` na raiz autorizada. Na edição da loja, abra a pasta para autorizar o acesso a referências e salvar as anotações. Ao abrir um arquivo individual pelo Finder, a autorização vale para o próprio arquivo. Reabra a mesma raiz para voltar às anotações do curso. Se compartilhar ou versionar a pasta, esse JSON pode expor as anotações. Os arquivos originais ficam intactos, e as sessões de revisão manual ou pelo agente guardam seus comentários separadamente.

## Revisar Pull Requests do GitHub

Disponível nas edições anteriores distribuídas por DMG e no build local pelo SwiftPM.

Abra **Arquivo → Revisar Pull Request…**, selecione a pasta local do repositório e informe o link do PR. Também é possível abrir pelo Terminal.

```sh
gh auth login
markdown-review --pr https://github.com/owner/repo/pull/123 --project ~/projetos/repo
```

Sem `--project`, o app usa a pasta atual. A CLI retorna após encaminhar a abertura da janela. O app usa Git e a sessão autenticada do GitHub CLI (`gh`) e abre o commit alvo em um worktree temporário separado. Fechar a janela remove essa cópia.

Alterne entre **PR** e **Projeto** na barra lateral e entre **Diff do PR** e **Arquivo completo** no documento. Use o **+** na margem ou **Comentar seleção** no menu **Editar** para adicionar um rascunho. Selecione várias linhas do mesmo lado do diff para comentar um intervalo. Notas em linhas fora do diff entram no comentário geral. Em **Enviar revisão**, escolha salvar uma revisão pendente no GitHub ou publicar agora. O app salva os rascunhos no suporte local do aplicativo por repositório, PR e commit. Se o commit mudar, atualize a sessão e use **Recuperar rascunhos…** para importar os comentários do commit anterior. Confira as linhas na nova versão antes de enviar.

Para navegação semântica em Go, instale Go e `gopls`.

```sh
go install golang.org/x/tools/gopls@latest
```

Quando o servidor estiver pronto, use ⌘+clique para ir à definição e o menu de contexto para referências, implementações, documentação e hierarquia de chamadas. A barra lateral lista os símbolos do arquivo. Use ⌘P para localizar arquivos, ⇧⌘O para símbolos do projeto e ⌘[ / ⌘] para voltar e avançar. O app permite consultar definições na biblioteca padrão ou no cache de módulos Go em modo de leitura.

A integração semântica usa JSON-RPC 2.0 sobre stdio em `ReviewCore`. Para adicionar um provedor, declare seu `LanguageServerSpec` em `LanguageServerRegistry` com a linguagem, extensões, marcadores, comando, ambiente e raízes de biblioteca autorizadas. A janela oferece os recursos que o servidor anuncia na inicialização.

## Aparência

Em **Configurações → Aparência**, escolha **Sistema**, **Claro** ou **Escuro**. **Sistema** acompanha o macOS e é o padrão. A escolha vale imediatamente para todas as janelas e é salva neste Mac para a próxima abertura.

## Integração MCP com o Codex

Na edição da Mac App Store, abra **Configurações → Integração com agentes** e ative o MCP. Use **Copiar configuração** para adicionar o servidor à configuração do Codex. O app mantém o endereço local estável e a configuração usa uma variável de ambiente para a credencial.

```toml
[mcp_servers.markdown_review]
url = "http://127.0.0.1:43120/mcp"
bearer_token_env_var = "MARKDOWN_REVIEW_MCP_TOKEN"
```

Use a ação **Copiar credencial** no fluxo de configuração para fornecer o valor da variável apenas ao processo do Codex. Para iniciar o Codex pelo Terminal sem gravar a credencial no histórico, execute em zsh:

```sh
read -rs 'MARKDOWN_REVIEW_MCP_TOKEN?Cole a credencial e pressione Enter: '
printf '\n'
MARKDOWN_REVIEW_MCP_TOKEN="$MARKDOWN_REVIEW_MCP_TOKEN" codex
unset MARKDOWN_REVIEW_MCP_TOKEN
```

Mantenha o app aberto. Se a conexão falhar, abra o Markdown Review e confira o estado da integração nas Configurações. Use **Tentar novamente** se a porta estiver ocupada. Se você renovou a credencial, forneça a nova e inicie uma nova sessão do Codex. Deixe a credencial fora do chat, dos arquivos de configuração e dos logs.

O agente lê os arquivos autorizados e envia os respectivos snapshots em uma chamada a `review_markdown`. Use um `request_id` novo por revisão. Se a resposta se perder após o envio e o app continuar aberto, repita a chamada com o mesmo ID e conteúdo para recuperar a sessão existente.

```json
{
  "request_id": "1591a183-25d9-458c-ac1e-27f68280bc21",
  "documents": [
    {
      "identity": "plano.md",
      "title": "Plano",
      "text": "# Plano\n\nValide as etapas.",
      "format": "markdown",
      "mode": "review"
    },
    {
      "identity": "referencia.txt",
      "title": "Referência",
      "text": "Contexto para consulta.",
      "format": "text",
      "mode": "reading"
    }
  ]
}
```

Use `review_status` com o `session_id` retornado. A consulta devolve `pending` enquanto a janela espera uma decisão humana. Em `completed`, o campo `review` traz a decisão e os comentários. A lista `snapshots` inclui identidades, hashes e modos de todos os snapshots, inclusive as referências em modo `reading`. Confira o hash do arquivo de trabalho antes de aplicar um comentário.

Um cancelamento devolve `cancelled`. Desativar o MCP interrompe as revisões pendentes, que devolvem `interrupted` após reconectar. Enquanto o app estiver aberto, uma sessão concluída fica disponível por até 24 horas e depois devolve `expired`. Depois de relançar o app, consultar uma sessão antiga devolve `ended`.

## Integração com agentes pela CLI

Estas instruções valem para as edições por DMG e para o build local pelo SwiftPM.

Abra **Configurações** pela engrenagem no início ou pelo menu **Markdown Review → Configurações…** (⌘,) durante a leitura ou a revisão. Escolha **Neste projeto** ou **Globalmente**, use **Copiar prompt** e cole o texto no chat do seu agente.

No Codex com a [skill markdown-review](Packaging/skills/markdown-review/SKILL.md) instalada e a CLI no `PATH`, peça **“Use markdown-review para eu revisar plano.md.”**

Outros agentes podem chamar a CLI diretamente pelo caminho do app. Execute na pasta que contém os documentos, em uma sessão gráfica do macOS.

```sh
cli="/Applications/Markdown Review.app/Contents/MacOS/markdown-review"
"$cli" --help
"$cli" -- "plano.md" "docs/requisitos.md"
```

Passe todos os arquivos na mesma chamada e mantenha o processo aberto até o fim da revisão. A árvore **Arquivos** permite alternar entre documentos sem perder comentários ou rascunhos. A decisão vale para o conjunto.

### Revisão ao vivo com a IA

Peça ao agente **“Abra plano.md em revisão ao vivo e aplique meus comentários conforme eu enviar.”** No documento, use **Enviar à IA** para enviar o comentário salvo junto com o trecho e a versão que você está vendo. O agente atualiza o arquivo e publica a nova versão na janela aberta. Você pode comentar novamente ou aprovar o resultado.

Use **Congelar** para guardar novos comentários e pausar a atualização do documento. **Retomar** volta a mostrar as versões recebidas e envia os comentários pontuais guardados. Um pedido já enviado pode continuar em andamento durante a pausa. Se você concluir com comentários guardados e nenhum pedido em andamento, eles acompanham o resultado final.

```sh
markdown-review --live -- plano.md docs/requisitos.md
markdown-review --live-update "$sessao" "$id_feedback" --message "Atualizei os requisitos."
```

O agente lê cada linha JSON da primeira chamada enquanto a janela estiver aberta. O evento `ready` traz `session`. Cada evento `feedback` traz `feedback.id`, os arquivos com `source` e `comments`, e `generalComment` quando enviado. O agente usa o caminho e o SHA-256 para interpretar o trecho na versão certa, edita o Markdown e chama `--live-update` com o ID daquele feedback. A interface recebe um retorno por vez. O evento `result` contém a decisão final em `review` e encerra a execução. A revisão ao vivo exige arquivos Markdown locais e um agente autorizado a editá-los.

### Arquivos de referência

Links como `[ver código](Sources/Review.swift#L12-L18)` e caminhos como `Sources/Review.swift:12` abrem arquivos de texto locais na própria janela. A árvore inclui os arquivos encontrados. O app exibe código com numeração de linhas e destaca o intervalo quando o caminho o indica. Arquivos Markdown também abrem com a formatação original.

O app procura os caminhos a partir da pasta do documento e da raiz do repositório Git. Para relatórios fora do repositório, use `markdown-review --source-root /caminho/do/projeto -- achados.md`. Arquivos abertos como referência ficam disponíveis para consulta durante a revisão.

### Texto sem arquivo

No app, copie o conteúdo e escolha **Revisar texto copiado** ou **Ler texto copiado** no menu **Arquivo**. Pela CLI, envie o texto pela entrada padrão.

```sh
printf '# Proposta\n\nTexto para revisar.\n' | markdown-review --stdin "Proposta"
printf '# Contexto\n\nTexto informativo.\n' | markdown-review --read-only --stdin "Contexto"
```

Para combinar textos e arquivos na mesma janela, envie uma lista pela entrada padrão com `markdown-review --documents-json`.

```json
[
  {"title": "Proposta", "text": "Texto para revisar", "mode": "review"},
  {"title": "Contexto", "text": "Texto informativo", "mode": "reading"},
  {"path": "docs/referencia.md", "mode": "reading"}
]
```

Os comentários de textos em revisão retornam com o título, um identificador `inline:UUID` e o hash do conteúdo. Entradas informativas aparecem na árvore para leitura. Uma sessão só de leitura termina em **Concluir leitura**.

### Revisão de código e texto simples

Passe arquivos como `Sources/Review.swift` e `notes.txt` junto com seus documentos Markdown. A CLI reconhece linguagens conhecidas pela extensão. O código aparece com destaque de sintaxe, numeração e preservação da indentação. Selecione um trecho ou clique em **+** na linha para comentar. **Comentário geral da revisão** vale para o conjunto.

```sh
printf 'func total() -> Int { 42 }\n' |
  markdown-review --language swift --first-line 30 --stdin "Cálculo do total"
```

Use `--format text` para manter o texto literal ou `--format code` para um trecho de código. Também é possível usar **Revisar código copiado…** no menu **Arquivo**. Em `--documents-json`, `format` aceita `markdown`, `text` ou `code`. Use `language` para escolher a gramática e `firstLine` para manter a numeração original de um trecho. Uma sessão com `--code-review` pode combinar um relatório de achados com arquivos de código comentáveis.

### Revisão de achados de código

Abra o relatório com `markdown-review --code-review -- achados.md`. Use um item de lista de nível superior por achado e coloque os detalhes em subitens ou parágrafos indentados.

Cada achado abre com um campo de comentário opcional. Você pode aprovar ou dispensar itens individualmente ou clicar em **Aprovar todos**. Ao concluir, os itens pendentes são aprovados. O resultado (`schemaVersion: 3`) devolve `files[].items` com o trecho do relatório, a decisão por achado (`approved` ou `dismissed`) e o comentário, se preenchido. Use os achados aprovados para preparar os comentários do PR.

### Interface configurada pelo agente

Use `markdown-review --interaction-json` e envie um objeto JSON pela entrada padrão. O agente define os rótulos dos botões, os campos e o material exibido. `documents` é opcional e usa o mesmo formato de `--documents-json`.

```json
{
  "documents": [{"title": "Proposta", "text": "Alterar a ordem das etapas."}],
  "interaction": {
    "title": "Decisão sobre a proposta",
    "instructions": "Leia a proposta e escolha o que fazer.",
    "actions": [
      {"id": "approve", "label": "Aprovar", "style": "primary"},
      {"id": "discard", "label": "Descartar", "style": "destructive", "requires": ["reason"]}
    ],
    "fields": [{"id": "reason", "label": "Motivo", "type": "multiline"}],
    "comments": {"inline": true, "general": true}
  }
}
```

- `actions` define os botões. `style` aceita `primary`, `secondary` ou `destructive`. `requires` lista os campos necessários para aquela ação. Um campo `toggle` exigido precisa estar marcado.
- `fields` admite `text`, `multiline`, `choice` e `toggle`. Um campo `choice` recebe `options` com `id` e `label`. `defaultValue` pode ser um texto, o ID de uma escolha ou um booleano, conforme o tipo.
- `comments.inline`, `comments.general` e `comments.findings` habilitam comentários no documento, na sessão e por item. Cada opção começa desativada.
- `findingActions` define opções com `id` e `label` para os itens de listas Markdown em revisão. `defaultFindingAction` pode preencher decisões pendentes. Um botão com `requireAllFindings: true` exige uma escolha explícita em cada item.

O JSON de uma interação concluída usa `schemaVersion: 4`, `mode: "interaction"` e `action` com o ID do botão escolhido. `values` associa cada campo respondido ao seu valor, como `{"reason":"O escopo ainda precisa de ajustes."}`. Escolhas retornam o ID da opção e interruptores retornam booleanos. `files[].comments` contém comentários pontuais e `files[].items` contém respostas por item, incluindo o trecho original. O comentário geral aparece em `generalComment` quando preenchido. O aplicativo devolve a escolha ao agente.

| Código de saída | O que o agente recebe |
| --- | --- |
| `0` | JSON em `stdout`. Leia `decision` para distinguir `approved` de `changes_requested`. |
| `2` | Revisão cancelada. A saída padrão fica vazia. |
| `1` | Falha com detalhes em `stderr`. |
| `64` | Argumentos inválidos. Consulte `--help`. |

### Como localizar cada comentário

- **Um arquivo** (`schemaVersion: 1`) traz `source` e `comments` na raiz.
- **Vários arquivos** (`schemaVersion: 2`) trazem `files` na ordem da chamada. Cada item inclui `source` e `comments`, mesmo quando a lista está vazia.

Antes de aplicar uma correção, compare o SHA-256 do arquivo em `source.path` com `source.sha256`. Cada comentário contém o texto em `body` e os trechos em `targets`. Cada alvo inclui o Markdown original em `sourceExcerpt` e a posição em `sourceRange`. Para seleções de texto, `selection.quote` contém a passagem marcada.

## Compilar o projeto

### Edição da Mac App Store

Abra `Packaging/AppStore/MarkdownReview.xcodeproj` no Xcode e escolha o esquema **Markdown Review Store**. O alvo usa o mesmo código Swift do build local. O produto contém o app sandboxado com os recursos para leitura, revisão manual e MCP.

```sh
xcodebuild -project Packaging/AppStore/MarkdownReview.xcodeproj \
  -scheme "Markdown Review Store" -destination "generic/platform=macOS" \
  -archivePath build/MarkdownReview.xcarchive archive
```

Para distribuição, selecione no Xcode a equipe autorizada para o registro `tech.sisconeto.markdownreview` e confira a versão e o número de compilação no App Store Connect antes de arquivar. O teste local pode usar um identificador de bundle exclusivo para preservar os dados de uma instalação existente. Os passos de assinatura, TestFlight e aceite estão em [Distribuição pela Mac App Store](Packaging/AppStore/Distribution.md).

### Build local pelo SwiftPM

Em um Mac com macOS 14 ou posterior, Swift 6 e as ferramentas de linha de comando da Apple, execute na raiz do repositório:

```sh
./build.sh
./build/markdown-review -- Examples/spec.md
```

O primeiro comando gera o app com assinatura ad hoc e a CLI em `build/`. O segundo abre o [documento de exemplo](Examples/spec.md) para testar uma revisão completa.

Os diagramas são renderizados localmente com [Mermaid 11.17.2](Sources/MarkdownReview/Resources/Mermaid-LICENSE.txt). Se um diagrama for inválido, o app mostra o código-fonte para revisão. O destaque de sintaxe usa [Highlight.js 11.12.0](Sources/MarkdownReview/Resources/Highlight-LICENSE.txt) e roda localmente.

## Privacidade da edição da Mac App Store

O Markdown Review processa documentos e comentários no seu Mac. A edição da loja não envia esses dados ao desenvolvedor nem usa publicidade, rastreamento ou análise de uso.

O app lê os arquivos que você abre e as referências locais nas pastas autorizadas. Anotações de uma pasta são gravadas separadamente nessa pasta. Uma revisão manual pode ser exportada ao destino que você escolher.

O MCP é opcional. O app guarda a credencial nas Chaves do macOS e aceita conexões autenticadas somente neste Mac. O cliente envia snapshots e recebe os resultados da revisão. O agente pode tratar esses dados segundo as próprias políticas e configurações.

O navegador do Mac processa os links externos que você abre. Por padrão, a edição da loja carrega somente imagens locais autorizadas. Para dúvidas, acesse a [página do Markdown Review](https://sisconeto.tech/markdown-review/). A política também pode ser aberta nas Configurações do app.
