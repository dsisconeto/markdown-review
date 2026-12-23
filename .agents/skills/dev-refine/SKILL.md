---
name: dev-refine
description: Refine ideias, melhorias, bugs e tarefas do Backlog para o Markdown Review no macOS. Prepare o plano, gere prévias de interface no Google Stitch e publique no Backlog após aprovação. Para apenas abrir um documento para comentários, use markdown-review.
---

# Refinar uma mudança no Markdown Review para Mac

Conduza a conversa e escreva o plano em português, salvo preferência do usuário. Se o pedido for exploratório, responda à dúvida e respeite o ponto de parada solicitado. Separe refinamento, publicação e execução.

## Entender o problema

Parta do relato, do rascunho indicado ou do ticket fornecido. Identifique quem precisa da mudança, o que faz hoje e o resultado esperado. Diferencie a experiência de quem revisa no Mac da experiência do agente que inicia a revisão e consome o resultado.

Consulte `rtk proxy backlog --help`, `rtk proxy backlog agent-guide` e `rtk proxy backlog project list`. Identifique o projeto dedicado ao Markdown Review pelo título e confirme seus status com `rtk proxy backlog project statuses KEY`. Não use o projeto Digero nem infira um identificador de projeto inexistente. Se o projeto ainda não existir, crie um projeto dedicado somente quando necessário para publicar uma tarefa e registre sua chave.

Aceite um ID Backlog. Consulte `task inspect`, `task get`, `task comments --all` e `task files`; leia o Markdown e os anexos relevantes. Confirme o projeto e registre o estado inicial para detectar alterações concorrentes. Mantenha a tarefa intacta durante a revisão. Para uma ideia nova, refine localmente até a aprovação. IDs ou URLs antigos do Jira não identificam automaticamente uma tarefa Backlog: procure uma correspondência inequívoca e peça esclarecimento se necessário.

Consulte o README, o Package.swift e os trechos afetados no checkout atual. Distinga mudanças locais da versão instalada. Pergunte em rodadas curtas apenas sobre decisões que alteram o fluxo, o escopo ou o aceite. Apresente uma recomendação com as consequências quando houver alternativas relevantes. Registre as escolhas delegadas.

Para bugs, registre passos mínimos, ambiente, frequência, resultado observado e esperado. Quando viável, reproduza com arquivos fictícios em diretório temporário. Use a CLI e o app do mesmo build e confira o --help correspondente. O build local usa `rtk proxy ./build.sh debug` e substitui os artefatos de build/. Preserve revisões em andamento e mantenha a revisão do plano separada dos testes. Diferencie observação, evidência no código e hipótese.

## Delimitar o impacto

Selecione somente os pontos afetados e derive deles cenários verificáveis.

- **Janela e documento** — Em Sources/MarkdownReview, acompanhe o percurso da ação até o resultado visível. Considere seleção, navegação entre arquivos, comentários pendentes e fechamento quando relevantes. Para uma decisão visual, mostre o estado atual e a proposta com dados fictícios quando isso ajudar a escolher. Identifique simulações.
- **Conteúdo e vínculos** — Em Sources/ReviewCore, verifique como o texto exibido corresponde ao original. Para mudanças de renderização ou seleção, considere trechos repetidos, acentos, emoji e a versão do arquivo associada ao comentário.
- **CLI e agentes** — Compare Sources/ReviewCLI, ReviewCore, README e Packaging/skills/markdown-review/SKILL.md. Para mudanças de contrato, descreva compatibilidade, saída e códigos de término. Confira arquivo único versus múltiplos, comentários gerais e ancorados, aprovação, pedido de mudanças e cancelamento conforme o impacto.
- **Revisão ao vivo** — Se afetada, descreva o que ocorre com feedback em andamento, atualização do arquivo, congelamento, retomada e decisão final. Diferencie feedback intermediário do resultado da sessão.

## Preparar o plano

Retome o caminho indicado preservando edições do usuário. Para um plano novo, crie um arquivo exclusivo em `.tasks/<nome-descritivo>.md` na raiz e confirme com `rtk git check-ignore` que ele está ignorado. Evite sobrescrever outros planos.

Organize o documento para que a pessoa consiga decidir o que será entregue.

1. Dê um título que descreva o resultado. Explique o problema e o impacto. Inclua a reprodução para bugs ou o fluxo atual para melhorias.
2. Descreva o comportamento proposto no Mac, o escopo incluído e as exclusões. Registre decisões, dependências confirmadas e riscos que mudem a experiência ou a compatibilidade.
3. Escreva critérios de aceite com estado inicial, ação e resultado observável. Inclua o caminho principal e a regressão mais relevante. Indique como verificar cada um, por exemplo com `rtk proxy swift test` para regras cobertas, uma sessão da CLI para o JSON ou uma interação real na janela para comportamento visual. Diferencie testes propostos dos já realizados. Inclua verificações manuais de VoiceOver, navegação e acionamento por teclado, e nomes acessíveis de controles somente se o usuário pedir esses testes.

Confira se o plano resolve o relato original e se cada critério pode ser verificado. Por exemplo, se a mudança envolve trocar de arquivo com um comentário pendente, detalhe o que permanece visível ao voltar e a qual arquivo o comentário pertence no JSON final.

## Mostrar a proposta no Google Stitch

Para qualquer mudança gráfica, inclusive correções, textos visíveis, remoções e estados de interação, gere a prévia antes da aprovação. Dispense essa etapa para mudanças sem efeito na interface, como uma alteração restrita à saída da CLI.

1. Use o MCP do Stitch. Localize com `list_projects` um projeto do Markdown Review ou crie um dedicado com `create_project` se necessário. Mantenha telas e estilos separados dos do Digero.
2. Use a janela atual como referência, com dados fictícios. Descreva controles nativos, proporções, tema, textos e partes preservadas. Gere com `generate_screen_from_text` ou ajuste com `edit_screens` em `DESKTOP`. Mostre os estados necessários para decidir. Após timeout, confira `list_screens` antes de repetir.
3. Obtenha cada tela com `get_screen`, exporte a captura com `download_file` para uma pasta ignorada ao lado do plano e inspecione o resultado. Corrija divergências no Stitch. Incorpore as imagens ao Markdown por caminhos relativos, identificando estado, arquivo e SHA-256. Se a prévia não estiver disponível ou fiel, avance no restante do plano e mantenha a aprovação visual pendente.

## Obter aprovação

Resuma a proposta no chat com o link do plano. Use a skill `markdown-review` e abra todos os Markdown da mesma revisão em uma chamada. Explique que concluir sem comentários aprova a versão apresentada. Avise no chat que a revisão está pronta e aguarde na mesma sessão.

- Confirme a conclusão, a decisão `approved`, a ausência de comentários gerais ou por arquivo e os caminhos e SHA-256 da versão revisada. Leia `source` na raiz para um arquivo ou em cada item de `files` para vários. Em modo ao vivo, use a decisão final de `result.review`.
- Com feedback, confira a versão antes de aplicar cada ajuste. Resolva divergências, atualize o mesmo plano e reapresente a versão alterada. Cancelamento, falha ou versão divergente deixam a aprovação pendente. Preserve o rascunho.
- Se o feedback mudar a interface, atualize as prévias no Stitch e seus hashes antes de reabrir a revisão. Confirme que o usuário teve acesso às imagens exatas da proposta.

## Publicar no Backlog e encerrar

Se o pedido se limitar ao rascunho ou à revisão local, encerre com o caminho do plano. Nos demais casos, publique no Backlog após aprovação.

1. Confira novamente os hashes do plano e das imagens. Releia a tarefa e concilie mudanças desde a leitura inicial. Se o escopo ou o material aprovado mudou, reapresente a versão atual antes de publicar.
2. Identifique o projeto dedicado e seus status. Atualize a tarefa original ou crie uma única tarefa em `backlog` com `rtk proxy backlog task create KEY "Título" backlog`. Registre o ID imediatamente; não crie subtarefas para outras plataformas.
3. Publique o plano e imagens relativas com `rtk proxy backlog task set-markdown ID PLANO [IMAGEM ...]`. Registre a aprovação exata com `rtk proxy backlog approval record ID PLANO SHA256 APPROVER [IMAGEM ...]`, usando os arquivos e hash efetivamente aprovados. Consulte `approval show ID`, `approval files ID`, `task get ID` e `task inspect ID`; leia o plano armazenado e confira os hashes e imagens. Preserve os caminhos relativos e não substitua o material aprovado por uma versão editada.
4. Só após verificar publicação e aprovação, mova a tarefa refinada de `backlog` para `todo` com `rtk proxy backlog task status ID todo`, se estes forem os IDs configurados. Preserve tarefas já iniciadas. Em falha parcial, mantenha o plano e ID, confira o que já existe e retome sem duplicar. Se a criação tiver resultado incerto, liste e confira as tarefas antes de repetir.
5. Informe o ID, o estado verificado e pendências. Encerre sem iniciar implementação ou release.
