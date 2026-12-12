# Markdown Review

**Seu agente de IA abre o Markdown no Mac. Você comenta no documento e o agente recebe cada pedido junto com o trecho exato.**

Quando o agente escreve um plano longo, explicar no chat qual parágrafo precisa mudar dá trabalho. Com o Markdown Review, você marca a passagem enquanto lê, pede uma correção ou aprova a versão que acabou de revisar.

[Baixar para Mac](https://sisconeto.tech/markdown-review/) · [Ver a revisão em quatro etapas](https://sisconeto.tech/markdown-review/#revisao-em-imagens) · [Compilar o projeto](#compilar-o-projeto)

![Plano de lançamento no Markdown Review com um comentário sobre a versão mínima do macOS vinculado à linha 7.](docs/revisao.webp)

## Primeira revisão

Baixe o DMG mais recente pela página do aplicativo e arraste o **Markdown Review** para **Aplicativos**. A versão distribuída requer um Mac com Apple Silicon e macOS 14 ou posterior.

Peça a um agente com acesso ao Terminal do Mac que abra a revisão. Por exemplo:

> Quando terminar o plano, abra `plano.md` no Markdown Review e aguarde minha decisão. Se eu pedir correções, ajuste os trechos comentados e me mostre a nova versão.

1. **Marque o trecho.** Selecione uma frase e clique em **Comentar seleção** (⌘⇧M). Para comentar um bloco inteiro, use o botão **+**. Você também pode clicar em uma imagem ou em um diagrama Mermaid.
2. **Escreva o que precisa mudar.** Clique em **Salvar**. Na barra lateral, clique no comentário para voltar ao trecho ou abra o menu para editar ou excluir a anotação.
3. **Envie a decisão.** Com comentários salvos, clique em **Pedir correção**. Se estiver tudo certo e não houver comentários, clique em **Aprovar**.

O documento fica em modo de leitura. O agente recebe a decisão e pode editar o arquivo conforme suas instruções. Se você abrir o documento manualmente, o app permite salvar o resultado em JSON.

## Integração com agentes

No Codex com a [skill markdown-review](Packaging/skills/markdown-review/SKILL.md) instalada e a CLI no `PATH`, peça **“Use markdown-review para eu revisar plano.md.”**

Outros agentes podem chamar a CLI diretamente pelo caminho do app. Execute na pasta que contém os documentos, em uma sessão gráfica do macOS.

```sh
cli="/Applications/Markdown Review.app/Contents/MacOS/markdown-review"
"$cli" --help
"$cli" -- "plano.md" "docs/requisitos.md"
```

Passe todos os arquivos na mesma chamada e mantenha o processo aberto até o fim da revisão. A árvore **Arquivos** permite alternar entre documentos sem perder comentários ou rascunhos. A decisão vale para o conjunto.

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

Em um Mac com macOS 14 ou posterior, Swift 6 e as ferramentas de linha de comando da Apple, execute na raiz do repositório:

```sh
./build.sh
./build/markdown-review -- Examples/spec.md
```

O primeiro comando gera o app com assinatura ad hoc e a CLI em `build/`. O segundo abre o [documento de exemplo](Examples/spec.md) para testar uma revisão completa.

Os diagramas são renderizados localmente com [Mermaid 11.17.2](Sources/MarkdownReview/Resources/Mermaid-LICENSE.txt). Se um diagrama for inválido, o app mostra o código-fonte para revisão.
