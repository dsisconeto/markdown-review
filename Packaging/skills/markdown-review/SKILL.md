---
name: markdown-review
description: Use o app Markdown Review no macOS para enviar código, Markdown, arquivos de texto ou trechos à revisão humana e receber comentários ancorados. Ative quando o usuário pedir Markdown Review ou para abrir conteúdo no app para revisão.
---

Se o Codex expuser o servidor MCP `markdown_review`, use-o para a edição da Mac App Store.

1. Leia os arquivos autorizados no workspace como texto UTF-8. Chame `review_markdown` uma vez com todos os snapshots, um UUID novo em `request_id` e a lista `documents`. Cada entrada inclui `identity`, `title`, `text`, `format` (`markdown`, `text` ou `code`) e `mode` (`review` ou `reading`). Use `reading` para referências. Identifique o original com um caminho relativo ao workspace e forneça o conteúdo explicitamente.
2. Guarde o `session_id` e consulte `review_status` enquanto o usuário revisa, respeitando `poll_after_seconds`. Se perder a resposta da abertura e o app continuar aberto, repita com o mesmo `request_id` e os mesmos snapshots. Se perder a conexão depois de receber o ID, consulte a mesma sessão depois de reconectar.
3. Leia `review.decision` e `review.generalComment`. Os comentários ancorados ficam em `review.comments` ou `review.files[].comments`. Confira `source.sha256` contra o documento atual antes de interpretar os trechos. Para `cancelled`, `interrupted`, `expired` ou `ended`, informe o estado e aguarde instruções antes de abrir outra sessão.

Se a edição da loja estiver indisponível, peça que o usuário abra o app e confira **Configurações → Integração com agentes**. Use a configuração fornecida pelo app. A credencial deve ser fornecida ao processo do Codex pela variável de ambiente indicada, fora do chat. A revisão ao vivo, a revisão de PR, a revisão estruturada de achados e as interações com campos personalizados exigem uma edição com a CLI.

Quando o usuário estiver em uma edição com CLI, siga o fluxo abaixo.

Abra `markdown-review --help` para consultar o protocolo da CLI instalada. Passe todos os arquivos da mesma revisão em uma única chamada. Em uma revisão com vários arquivos, associe cada comentário ao caminho do item correspondente de `files`. A janela é para o usuário comentar, e o agente recebe os comentários ao término.

Quando o resultado incluir `generalComment`, aplique esse comentário à revisão inteira.

Ao citar código ou arquivos locais, use links Markdown com caminhos relativos à raiz do repositório e linhas como `[ver trecho](Sources/Review.swift#L12-L18)`. Se o relatório estiver fora do repositório, passe `--source-root /caminho/do/projeto`. Os arquivos de referência aparecem na árvore para consulta.

Para revisar um texto sem criar um arquivo, envie Markdown UTF-8 pela entrada padrão com `markdown-review --stdin "Título"`. Use `--read-only` para leitura ou `--documents-json` para misturar várias entradas na mesma janela. Cada objeto JSON tem `title` e `text` ou um `path`, com `mode` igual a `review` ou `reading`. Quando `source.path` começar com `inline:`, associe o retorno pelo título e pelo hash do texto enviado.

Envie arquivos de código pelo caminho ou um trecho pela entrada padrão com `--language swift --stdin "Título"`, ajustando a linguagem ao conteúdo. Use `--first-line` para manter a numeração original de um trecho. Em `--documents-json`, use os campos `format`, `language` e `firstLine`. Leia os comentários pontuais de código em `comments` e aplique-os ao conteúdo identificado por `source`. Numa revisão de achados, `files[].comments` pode acompanhar `files[].items` se houver arquivos para revisão direta.

Se a pessoa precisar de botões ou campos próprios, envie `--interaction-json` com um objeto `interaction` e, opcionalmente, `documents`. Defina `actions` com IDs estáveis e rótulos legíveis, `fields` para coletar valores, `comments` para habilitar comentários e `findingActions` para decisões por item de lista. Leia `action`, `values` e os comentários do JSON com `mode: interaction`. Interprete o ID escolhido segundo o propósito informado à pessoa.

Para revisão de achados de código antes de um PR, use `markdown-review --code-review -- achados.md`. Organize o relatório com um achado por item de lista de nível superior e mantenha os detalhes em subitens ou parágrafos indentados. Leia `files[].items` no resultado. Prepare para o PR apenas os achados com `decision: approved` e incorpore o comentário opcional conforme o pedido. A publicação exige autorização do usuário.

Se o usuário pedir para abrir uma revisão manual de Pull Request, use `markdown-review --pr URL --project PASTA` com a pasta local do repositório. A CLI retorna após encaminhar a abertura. A pessoa usa **Enviar revisão** na janela para salvar no GitHub como pendente ou publicar.

Mantenha a execução aberta enquanto o usuário revisa. Use a sessão do comando para coletar o resultado assim que ele concluir, sem relançar a janela nem confundir cancelamento com uma revisão sem comentários. Se o pedido foi apenas abrir para revisão, devolva os comentários ou informe que a revisão terminou. Faça alterações na spec quando isso fizer parte do pedido do usuário.

Se o usuário pedir revisão ao vivo e autorizar alterações, abra os arquivos Markdown com `markdown-review --live -- ARQUIVO.md [OUTRO.md ...]`. Acompanhe a saída incremental da mesma execução; se o executor agrupar a saída, redirecione stdout para um arquivo temporário privado e leia novas linhas enquanto a CLI estiver aberta. Guarde `session` do evento `ready`. Para cada evento `feedback`, processe `feedback.id` uma vez e associe os comentários à versão indicada em `source.sha256`. Se a versão tiver mudado, confira o trecho na fonte atual antes de editar. Publique o retorno com `markdown-review --live-update SESSÃO ID --message "Resumo da alteração"`, incluindo uma explicação também quando não houver alteração. Volte a acompanhar a mesma execução até `result` ou `cancelled`. O evento `result` traz o JSON da revisão em `review` e pode conter comentários que ficaram guardados durante a pausa. Valide o hash da fonte antes de tratar a decisão como aprovação da versão atual.
