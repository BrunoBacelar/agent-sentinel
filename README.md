# Agent Sentinel — 1.0.7

Free macOS menu bar app to **keep Codex and Claude Code working**, manage sleep protection, turn off displays and configure closed-lid protection and automatic hotspot fallback. **Version 1.0.7 · macOS 14+ · Apple Silicon · EN/PT/ES.**

[Website](https://agent-sentinel-app.pages.dev/) · [Product summary](https://agent-sentinel-app.pages.dev/product.md) · [Product data](https://agent-sentinel-app.pages.dev/product.json)

Closed-lid operation is qualified with an external display and charger. Full hotspot Internet recovery and Cursor task events remain under validation. See product facts for conditions.

## Português

Aplicação de barra de menus para macOS que acompanha o trabalho de agentes, gere a proteção contra repouso e pode usar um hotspot como ligação de reserva. Interface **nativa**, ícone do Olho e suporte para **português de Portugal, inglês e espanhol**.

**Totalmente gratuita:** todas as funcionalidades, sem trial, subscrição, chave de ativação ou limite de Macs. O código-fonte é público no GitHub.

[Descarregar a versão 1.0.7](https://github.com/BrunoBacelar/agent-sentinel-releases/releases/download/v1.0.7/Agent-Sentinel-1.0.7-macos-arm64.zip) · [Releases](https://github.com/BrunoBacelar/agent-sentinel-releases/releases) · [Site](https://agent-sentinel-app.pages.dev/)

## Funcionalidades

- Deteta Codex, Claude Code e Cursor e configura as integrações, preservando as definições existentes. A deteção de trabalho depende dos eventos recebidos, não apenas de a aplicação estar aberta.
- Mantém o Mac acordado durante tarefas válidas e liberta a proteção quando terminam, respeitando pausas, bateria, temperatura e a margem para responder.
- **Apagar ecrãs** diretamente no painel, também disponível sem tarefas. Não altera os modos automático, manual ou em pausa.
- Proteção opcional com a tampa fechada através de um serviço autorizado pelo macOS. O ícone e o painel dizem se podes fechar a tampa e avisam quando há risco.
- **Wi-Fi atual automático:** acompanha a rede à qual o Mac está ligado, em vez de exigir uma rede preferida fixa. Conserva a última rede de origem durante a ligação ao hotspot.
- Hotspot de reserva configurável; palavras-passe guardadas no Porta-chaves.
- Opção para impedir bloqueio por inatividade e protetor de ecrã enquanto os agentes trabalham. O bloqueio manual permanece disponível.

## Compatibilidade e validação

Requer **macOS 14+ e Apple Silicon**. A app tem assinatura local e não está notarizada pela Apple. As permissões de Localização (identificação das redes Wi-Fi) e do serviço de tampa fechada podem precisar de nova confirmação após atualizações com assinatura local.

A 1.0.7 corrige a suspensão indevida de um Mac fechado, ligado a monitor e carregador, quando o último agente acabava ou ao fim de oito horas. O serviço arrancou, manteve a proteção e reconheceu essa condição num Mac. Com esta versão continuam por comprovar o fim do trabalho nessa condição, os monitores desligados só com carregador ou adormecidos, a tampa fechada em bateria e sem monitor, e a troca iniciada pela app para o hotspot. O ensaio de 2 de dezembro, com uma versão anterior, confirmou continuidade de execução com a tampa fechada durante o período registado; a mudança automática para hotspot e a recuperação de Internet de ponta a ponta continuam por comprovar. Não assumir compatibilidade universal em bateria, sem monitor externo ou noutros Macs. Cursor ainda sem teste real de tarefa.

## Estrutura do projeto

- `AgentSentinel/`: aplicação Swift, testes, comando de eventos e scripts de compilação. Ver [README da aplicação](AgentSentinel/README.md).
- `AgentSentinelWeb/`: site público PT/EN/ES no Cloudflare Pages pessoal.
- `AgentSentinelCommerce/`: serviço de atualizações e compatibilidade com versões antigas. Novas compras e avaliações desativadas.
- `agent-sentinel-icons/`: ícone do Olho e variantes.
- `VERSION`: versão de distribuição; atualmente **1.0.7**.

O repositório público `agent-sentinel-releases` contém apenas instaladores, notas de versão e documentação pública. O código está neste repositório público; segredos, registos pessoais e edições privadas não são distribuídos.

## Compilar e verificar

Na pasta `AgentSentinel`:

```sh
swift test
zsh scripts/build-app.sh
```

A compilação gera a app e o ZIP de distribuição em `AgentSentinel/dist/`. O verificador recusa edições privadas. Os **95 testes** passaram na preparação da 1.0.7, juntamente com os testes de arranque PT/EN/ES e o self-test do serviço.

Para gerar o site a partir da versão em `VERSION`:

```sh
node AgentSentinelWeb/build.mjs
node --test AgentSentinelWeb/test/
```

O build local não publica o site. Atualizar o alojamento e o anúncio de nova versão no servidor é uma operação separada da publicação de uma release no GitHub.

Suporte: [bruno_bacelar@outlook.com](mailto:bruno_bacelar@outlook.com).
