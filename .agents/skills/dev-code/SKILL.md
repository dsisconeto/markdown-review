---
name: dev-code
description: Execute ou retome a entrega de um ticket MarkReve aprovado do Markdown Review para macOS, da fila Jira ST ao merge no GitHub. Use quando o usuário pedir implementação de um ticket ou da próxima tarefa aprovada. Para definir escopo ou aprovar uma ideia, use dev-refine.
---

# Entregar uma tarefa do Markdown Review

Inicie somente mediante pedido de execução. Respeite limites como “só testar” ou “até o PR”. Uma entrega completa cobre implementação, validação, PR, merge e fechamento do ticket. Pare após a tarefa selecionada. Se o usuário pedir um lote, processe apenas esse conjunto, uma entrega por vez. Instalação, publicação de release e alteração de versão exigem pedido próprio.

## Coordenar os agentes

Use os perfis em [`.codex/agents`](../../../.codex/agents/) do checkout que contém esta skill. Delegue pelo nome do perfil. Se a sessão ainda não listar o perfil, forneça as instruções do TOML correspondente a um agente independente. Informe o checkout de trabalho, as regras aplicáveis, o ticket, o caminho absoluto do plano e das imagens, os critérios atribuídos, a revisão e o diretório de evidências. Passe também esta skill como referência. Só o coordenador altera Git, Jira e PRs, notifica o usuário e registra os resultados em arquivos separados por papel e rodada.

Acione os especialistas na etapa correspondente, respeitando o limite pedido para a entrega.

1. Na seleção, delegue a `dev-queue-review` a comparação de planos se houver lote, sobreposição ou dúvida de dependência. Passe a ordem e os hashes das tarefas relevantes. Resolva conflitos antes de começar.
2. Atribua a implementação e os testes de regressão em código a `dev-code-implement-macos`. Mantenha um único responsável editando o worktree. Inspecione e faça o commit das alterações da tarefa antes da revisão independente.
3. Delegue a `dev-code-review-macos` a revisão técnica e a `dev-code-test-macos` o aceite no mesmo head integrado. Ambos podem trabalhar em paralelo enquanto a revisão for somente leitura. Reserve builds e uso da interface a um agente por vez. Devolva falhas ao implementador e repita as revisões e testes afetados após cada correção.
4. Use `dev-product-review` para dúvidas de produto ou recuperação com impacto no aceite. Use `dev-code-ux-review-macos` somente para avaliação de UX pedida pelo usuário. Para mudanças que afetem sincronização ou gravação compartilhada de documentos, consulte `dev-sync-review` durante a revisão e exija Cleared sobre os resultados finais. Uma atualização da janela ao vivo por si só não implica sincronização remota.
5. Antes do merge, após os checks e aprovações exigidos, delegue a um novo `dev-code-final-review` a decisão independente. Passe o PR, os hashes do plano, base e head e os relatórios das rodadas. Somente prossiga com Cleared. Em caso de Blocked, resolva cada pendência com o responsável e solicite novo parecer. Mudanças no plano, base ou head invalidam a decisão anterior. Reconfira os dados imediatamente antes do merge.

## Selecionar e retomar

Use o conector Atlassian em `sisconeto.atlassian.net`. O projeto ST é compartilhado. Exija a etiqueta exata `MarkReve`. MacOS também é usada como plataforma e não identifica o produto. Não altere tickets do Digero.

- Para URL, chave ST ou número, consulte o ticket diretamente. Se estiver indisponível, ambíguo ou fora do escopo, explique o impedimento sem substituir a tarefa.
- Para “próxima”, consulte e pagine `project = ST AND labels = "MarkReve" AND status IN (3, 10000) ORDER BY Rank ASC`. Use os IDs de Em andamento (3) e Tarefas pendentes (10000) na consulta, pois os nomes traduzidos podem falhar. Se o fluxo mudar, confirme os IDs nos metadados do projeto. Confira entregas ativas antes de iniciar outra. Retome trabalho da mesma sessão quando aplicável. Evite duplicar uma execução ativa em outra sessão. Selecione a primeira tarefa aprovada elegível por ordem do Jira. Se nenhuma estiver pronta, informe o motivo e pare.
- Leia descrição, histórico relevante, comentários, vínculos e anexos. Verifique se os pré-requisitos entregaram o resultado necessário. Consulte branches, worktrees e PRs abertos ou mesclados. Se já houve merge, confira o resultado e conclua apenas as etapas pendentes de fechamento.
- Para iniciar, exija **Tarefas pendentes**. Para retomar, confira **Em andamento** e o último registro de execução. **Backlog** fica em refinamento. Trabalhe diretamente na História ou Bug do Mac, sem exigir subtarefa técnica.

Identifique a versão aprovada publicada pela [dev-refine](../dev-refine/SKILL.md). Baixe o anexo `approved-<sha256>.md` e compare os bytes com o hash do nome usando `rtk proxy shasum -a 256`. Havendo várias versões, confirme pelo histórico qual foi publicada por último com aprovação válida. Compare o conteúdo com a descrição, descontando apenas formatação e caminhos de mídia. Abra as prévias do Stitch e confira os hashes registrados no plano. Use-as como referência para implementar a interface nativa. Se faltar aprovação verificável ou houver conflito material, preserve o trabalho e encaminhe a decisão ao refinamento antes de codificar.

## Isolar a entrega

1. Confira as instruções aplicáveis, o remoto `dsisconeto/markdown-review`, a branch padrão (normalmente `main`), `rtk git status -sb` e `rtk git worktree list`. Atualize as referências remotas. Compare a base remota com commits locais e mudanças pendentes. Identifique dependências locais sem incorporar trabalho alheio.
2. Reutilize a branch e o worktree da entrega, verificando o vínculo com o ticket. Para uma nova entrega, crie `codex/ST-N` em worktree separado a partir da base remota atual. Confira se outro processo já está trabalhando ali. Preserve o checkout do usuário. Vincule o worktree ao chat quando possível ou informe o caminho absoluto.
3. Mantenha o plano, imagens, logs e resultados por rodada em diretório local fora do worktree descartável, por exemplo `.tasks/deliveries/ST-N/<sha256>/` no checkout original se ignorado pelo Git. Registre caminho do worktree, branch, base, revisão, critérios e PR para retomada. Mantenha esses arquivos fora do índice.
4. Reconfirme o ticket e a versão antes de iniciar. Use a transição disponível para **Em andamento** e confira o estado. Mantenha-o durante implementação, revisão e aceite.

## Implementar e verificar no Mac

Mapeie os critérios a alterações e verificações. Para defeitos, reproduza com dados fictícios e acrescente uma regressão automatizada quando viável. Confira os consumidores de ReviewCore no app e na CLI. Atualize README, ajuda, exemplos e Packaging/skills/markdown-review/SKILL.md quando a mudança afetar o uso documentado. Preserve compatibilidade e arquivos originais conforme o plano.

Escolha as verificações pelo impacto. Execute no worktree da entrega.

Omita as verificações manuais de VoiceOver, navegação e acionamento por teclado, e nomes acessíveis de controles no aceite padrão. Execute essas verificações somente quando o usuário pedir explicitamente. A omissão desses testes manuais não bloqueia o aceite. Rode as suítes automatizadas pertinentes normalmente.

- **Swift e regras de domínio** — Rode testes focados e `rtk proxy swift test` para mudanças Swift. Confira se os testes esperados rodaram. Para intervalos de texto, confira UTF-8, trechos repetidos, seleção renderizada e associação ao arquivo e snapshot corretos.
- **App e CLI** — Para validar a integração, use `rtk proxy ./build.sh debug` e confira `rtk proxy ./build/markdown-review --help`. Inicie uma sessão de teste com `rtk proxy env MARKDOWN_REVIEW_APP="$PWD/build/Markdown Review.app" ./build/markdown-review -- Examples/spec.md` ou fixtures temporárias. Confirme qual executável abriu a janela. Preserve sessões pessoais e feche apenas recursos do teste.
- **Interface** — Interaja com a janela real e confira os estados do plano e das prévias aprovadas. Para mudanças de navegação, verifique o destino de comentários pendentes ao trocar de documento. Capture evidência sem dados pessoais. Um build bem-sucedido não comprova interação.
- **Protocolo** — Quando afetado, valide stdout, stderr e código de saída. Em revisão comum, diferencie conclusão com aprovação ou ajustes (0), cancelamento sem JSON (2), falha (1) e argumentos inválidos (64). Confira `source` e `comments` na raiz para um arquivo e em `files` para vários. Para revisão ao vivo, verifique a sequência ready, feedback, live-update e result, os IDs e as versões envolvidas. Teste congelamento e retomada se afetados.
- **Somente documentação ou workflow** — Verifique os comandos, links e contratos alterados. Para skills, rode o validador do skill-creator. Evite builds sem relação com o pedido.

Registre comandos, códigos de saída, contagens reais, evidência por critério e lacunas na revisão testada. Preserve a saída completa de comandos longos antes de resumir. Revise o diff integrado contra a base e o plano, incluindo riscos de perda de comentários, regressões e alterações fora de escopo. Corrija falhas e repita verificações afetadas. Mantenha critérios sem evidência em aberto.

## Publicar e fechar

- Inspecione o índice e faça commits só da entrega. Publique a branch e crie ou atualize um único PR em rascunho para a base confirmada. Inclua chave e link do Jira, resultado, mudanças relevantes, validação e pendências. Use o modelo do repositório quando houver. Vincule o PR ao chat quando disponível.
- Antes de marcar pronto, confira o conjunto de critérios, a revisão do diff e as evidências. Antes de mesclar, releia a aprovação no Jira, compare os hashes e confirme base, head publicado e revisão testada. Reavalie alterações intervenientes e repita verificações afetadas. Aguarde checks e aprovações exigidos, resolva impedimentos e respeite as proteções da branch. Faça o merge pelo PR com o head verificado quando suportado.
- Confirme o merge no GitHub e a presença do commit resultante na base remota. Registre uma única síntese em português no Jira com PR, commit, versão do plano e resultados. Reutilize o registro em retomadas. Mova para **Concluído** e releia o estado. Se o fechamento falhar, retome desse ponto.
- Encerre processos próprios e remova apenas o worktree temporário criado para a entrega, após confirmar que está limpo e sem trabalho pendente. Informe o que ficou preservado. Responda em português com resultado, links do ticket e PR, merge, testes e pendências.

## Pausas

Resolva falhas recuperáveis e avance nas verificações independentes. Quando precisar do usuário, registre o ponto de retomada, tentativas, revisão, evidências e decisão necessária. Preserve branch, worktree e PR. Mudanças materiais de comportamento ou arquitetura voltam à dev-refine. Na retomada, confira Jira, Git e PR antes de reutilizar resultados. Use o Massacote somente para ação necessária do usuário ou conclusão verificada, conforme as instruções vigentes.
