# Distribuição pela Mac App Store

## Arquivar e conferir

Abra o esquema **Markdown Review Store**. Confirme o registro do aplicativo na conta do titular e selecione a equipe correspondente em **Signing & Capabilities**. A edição da loja usa `tech.sisconeto.markdownreview`, seguindo o domínio Sisconeto Tech. Mantenha macOS 14 como alvo e confirme as plataformas e arquiteturas no arquivo gerado.

A edição por DMG usa `dev.markdownreview.app`. No teste de coexistência, o TestFlight instalou a edição da loja como `/Applications/Markdown Review 2.app` ao lado de `/Applications/Markdown Review.app`, a edição por DMG. Use **Abrir com** no Finder para escolher a instalação. Para ajustar a associação de um tipo de arquivo, use **Obter Informações → Abrir com → Alterar Tudo…**. Reabra a pasta do curso na edição da loja para autorizar o acesso às anotações existentes. Os rascunhos de PR ficam em `~/Library/Application Support/Markdown Review/Pull Request Drafts`.

Arquive com **Product → Archive** e distribua pelo Organizer com o método **App Store Connect**. Antes de enviar, confira assinatura, identificador, versão e perfil do app no arquivo. O produto inclui somente o app e seus recursos. Confira o manifesto de privacidade e confirme os entitlements de sandbox, arquivos selecionados com leitura e escrita e rede de entrada e saída na assinatura final. A rede de entrada permite o listener MCP em loopback. A de saída é necessária ao WebKit no build sandboxado validado.

```sh
app="build/MarkdownReview.xcarchive/Products/Applications/Markdown Review.app"
codesign --verify --deep --strict "$app"
codesign -dv --verbose=4 "$app"
codesign -d --entitlements :- "$app"
plutil -p "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Resources/PrivacyInfo.xcprivacy"
```

## Aceite no TestFlight

Execute estes cenários com conteúdo fictício e guarde a compilação, o commit e os resultados.

1. Em um usuário de teste do macOS, instale pelo TestFlight. Abra um Markdown pelo Finder, use **Abrir pasta ou arquivo…** para ler um curso e abra uma revisão manual com vários arquivos. Confirme renderização, anotações existentes, exportação e originais intactos. Uma referência que sai da pasta autorizada deve ficar indisponível.
2. Ative o MCP pelas Configurações. Use a configuração e a credencial fornecidas pelo app em uma sessão real do Codex. Aprove um arquivo. Em nova revisão de vários arquivos, leia a referência e peça correção com um comentário ancorado e um geral. Compare identidade, SHA-256, decisão e comentários retornados.
3. Abra duas revisões. Interrompa e restabeleça a conexão de uma, conclua a outra e cancele a primeira. Confirme que os resultados seguem os IDs corretos, a janela em andamento pode ser retomada e o prazo de consulta é informado.
4. Verifique autorização, renovação de credencial, erro de porta ocupada, desativação e relançamento. Feche a janela de uma revisão concluída e confirme que o resultado pode ser consultado enquanto o app está aberto.
5. Repita a instalação no usuário de teste com uma cópia da edição por DMG, um rascunho fictício de PR e um curso anotado. Confira identidade e associação no Finder, leitura das anotações e integração no TestFlight. Compare o rascunho antigo antes e depois.
6. Confirme as capturas reais e os metadados contra o mesmo build. Submeta à App Review após o aceite.

## Informações para o App Store Connect

- Nome proposto **Markdown Review**.
- Categoria **Produtividade**.
- Descrição curta **Leia e revise Markdown, código e textos no Mac.**
- Descrição **Abra arquivos e pastas pelo Finder ou pelo app. Navegue pelo sumário, adicione comentários a trechos ou à revisão inteira e exporte a decisão em JSON. Conecte o Codex opcionalmente pelo MCP local para revisar snapshots e devolver os comentários ao agente.**
- Suporte [Página do Markdown Review](https://sisconeto.tech/markdown-review/).
- Privacidade [Política da edição da Mac App Store](https://github.com/dsisconeto/markdown-review#privacidade-da-edição-da-mac-app-store). Confira o link público na revisão a submeter. O arquivo `privacy.html` também é incluído no app.
- Capturas de tela da compilação testada com conteúdo fictício. Mostre uma revisão de documentos com um comentário ancorado e as configurações do MCP ativo, sem a credencial.
- Preencha classificação etária, práticas de privacidade e declaração de exportação com base nas funcionalidades da compilação final.

### Notas para a App Review

O app pode ser avaliado sem conta, conexão com agente ou Terminal. Abra um arquivo Markdown do Finder com **Abrir com → Markdown Review**. No app, escolha **Arquivo → Revisar arquivos…** para selecionar um ou mais arquivos, adicione um comentário a um trecho e exporte a decisão em JSON.

A integração opcional com o Codex usa MCP Streamable HTTP em loopback. Abra **Configurações → Integração com agentes**, ative a integração e copie a configuração e a credencial pelas respectivas ações. Use o procedimento [Integração MCP com o Codex](https://github.com/dsisconeto/markdown-review#integração-mcp-com-o-codex) com um documento fictício. Mantenha o app aberto e consulte o resultado pelo ID da sessão.
