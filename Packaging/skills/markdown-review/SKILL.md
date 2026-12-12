---
name: markdown-review
description: Use o app Markdown Review no macOS para enviar um ou mais arquivos Markdown à revisão humana e receber comentários ancorados. Ative quando o usuário pedir markdown-review, Markdown Review ou para abrir um arquivo no app para revisão.
---

Abra `markdown-review --help` para consultar o protocolo da CLI instalada. Passe todos os arquivos da mesma revisão em uma única chamada. Em uma revisão com vários arquivos, associe cada comentário ao caminho do item correspondente de `files`. A janela é para o usuário comentar, e o agente recebe os comentários ao término.

Mantenha a execução aberta enquanto o usuário revisa. Use a sessão do comando para coletar o resultado assim que ele concluir, sem relançar a janela nem confundir cancelamento com uma revisão sem comentários. Se o pedido foi apenas abrir para revisão, devolva os comentários ou informe que a revisão terminou. Faça alterações na spec quando isso fizer parte do pedido do usuário.
