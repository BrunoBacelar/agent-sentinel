# Agent Sentinel — 1.0.7

Aplicação macOS de barra de menus, com interface **nativa**, ícone do Olho e interface PT/EN/ES. Todas as funcionalidades são gratuitas, sem trial, licenças de ativação, subscrição ou limite de Macs.

[Download 1.0.7](https://github.com/BrunoBacelar/agent-sentinel-releases/releases/download/v1.0.7/Agent-Sentinel-1.0.7-macos-arm64.zip) · [Notas da versão](RELEASE-NOTES-1.0.7.md)

## O que mudou desde a 1.0.3

- **Apagar ecrãs** passou a estar disponível diretamente no painel da barra de menus, sem scroll e sem cortar o cabeçalho ou rodapé.
- A ação funciona também sem tarefas detetadas, mantém as opções automático/manual/pausa e já não depende do serviço de tampa fechada. Quando a política pede proteção contra repouso, confirma primeiro que essa proteção está ativa.
- Eventos pendentes são recebidos antes da decisão; avisos antigos de ausência de tarefas não ficam presos na interface.
- **Wi-Fi atual automático:** substitui a rede preferida fixa pela rede à qual o Mac está ligado. A última rede não-hotspot observada é conservada para o regresso; uma interrupção temporária ou o próprio hotspot não a substituem.

## Instalar e usar

1. Descomprimir o ZIP e colocar `Agent Sentinel.app` em **Aplicações** antes de abrir.
2. Abrir o painel pelo ícone do Olho. Em **Agentes**, verificar a deteção e as integrações. Aprovar os hooks no próprio agente quando solicitado; sessões existentes podem precisar de reinício para os carregar.
3. Em **Geral**, ativar a proteção de tampa fechada se necessária e autorizar o serviço em Definições do Sistema → Geral → Elementos de início de sessão e extensões.
4. Em **Ligação**, escolher o hotspot e guardar a palavra-passe no campo protegido. O Wi-Fi atual é acompanhado automaticamente; não é necessário preencher uma rede preferida.
5. Autorizar Localização quando solicitado: o macOS exige-a para identificar redes Wi-Fi. A app não guarda nem transmite a posição.
6. Usar **Apagar ecrãs** no painel. A proteção acompanha tarefas válidas; ao terminarem, o Mac volta a seguir a política normal. O bloqueio manual continua disponível.

A app é assinada localmente, sem notarização Apple. Seguir os passos de instalação do macOS sem desativar as proteções do sistema. Atualizações com assinatura local podem exigir nova confirmação de permissões e do serviço.

## Integrações e privacidade

A configuração automática preserva hooks alheios e cria backups privados. Remover uma integração desliga a configuração automática para evitar reinstalação imediata. Configurações inválidas ou simbólicas são recusadas.

- Codex: `~/.codex/hooks.json`.
- Claude Code: `~/.claude/settings.json`.
- Cursor: `~/.cursor/hooks.json`.

A app recebe eventos locais de atividade. Os eventos dos agentes podem incluir texto do pedido ou de ficheiros; a app usa apenas os metadados e não guarda nem envia esse conteúdo. Não considera uma app aberta como prova de trabalho. Os eventos são eliminados depois de lidos. O estado das sessões (agente, identificador, projeto, estado, horas, número do processo e ferramentas abertas) fica num ficheiro local, `sessions.json`, para ser recuperado se a app reabrir. O histórico de atividade fica só em memória. Preferências são persistidas e palavras-passe ficam no Porta-chaves. O cliente gratuito não lê chaves de licenciamento antigas nem envia pedidos de trial ou ativação.

## Acompanhar comandos

```sh
./dist/bin/agent-sentinel agents --action list
./dist/bin/agent-sentinel run --agent Codex --reason "Build" -- swift build
./dist/bin/agent-sentinel doctor
```

`run` envia sinais de atividade a cada 15 segundos enquanto o comando corre. Os sinais recebidos apenas por hooks valem, enquanto o processo do agente existir, até 90 minutos durante uma ferramenta ou tarefa em segundo plano e até 30 minutos entre ferramentas. Se o processo não puder ser identificado, valem 15 minutos. Chamadas ainda mais longas sem novos eventos podem perder proteção. Envolver uma sessão interativa inteira também protege os períodos de espera dessa sessão, pelo que hooks são preferíveis para distinguir cada turno.

Estados de evento: `working`, `waiting`, `completed`, `interrupted`, `failed`. Não colocar segredos no motivo visível.

## Tampa fechada e limites de segurança

O serviço é autorizado pelo macOS, verifica o cliente por assinatura e renova autorizações de 45 segundos. Usa uma política com limites de bateria, temperatura e duração contínua, e restaura o estado que controla ao libertar a proteção ou recuperar de uma falha.

A definição de repouso é global e pode afetar o repouso explícito enquanto a proteção está ativa. Pausar a app liberta essa proteção. Manter o Mac ventilado, sem o guardar ligado numa mochila.

## Hotspot

Só inicia mudanças de rede enquanto há trabalho protegido, com a opção ligada e sem Ethernet. O hotspot tem de estar visível e ter dados móveis funcionais. A app não ativa remotamente um hotspot invisível.

As tentativas são espaçadas e continuam enquanto houver trabalho. A app só regressa à rede de origem se foi ela a mudar para o hotspot; se o utilizador se ligou, fica nele. O Wi-Fi atual é aprendido automaticamente, incluindo quando não há tarefas protegidas. O teste de Internet usa HTTPS para `captive.apple.com/hotspot-detect.html` e, se esse falhar, para `cp.cloudflare.com/generate_204`. Credenciais empresariais/802.1X não estão qualificadas. Recuperar a rede não garante que um agente retome automaticamente uma tarefa interrompida.

## Validação

Na preparação da 1.0.7 passaram **95 testes**, a compilação de distribuição, verificação de assinatura, teste de arranque nos três idiomas e self-test do serviço sem alterações ao sistema.

Na 1.0.7, o serviço arrancou, manteve a proteção durante o trabalho de agentes e reconheceu como estando em uso um Mac fechado, ligado a monitor e carregador. Ainda não foram comprovados com esta versão o fim do trabalho nessa condição, os monitores desligados só com carregador ou adormecidos, e a tampa fechada em bateria e sem monitor. No ensaio de 2 de dezembro, com uma versão anterior, o registo continuou com a tampa fechada e a proteção foi libertada após eventos de conclusão. Não foi comprovada uma troca para hotspot iniciada pela app, pois esta já não detetava trabalho protegido quando a ligação falhou. Continuam por qualificar a recuperação completa de Internet, compatibilidade noutros Macs, funcionamento universal em bateria/sem monitor externo e tarefas reais do Cursor.

## Desenvolvimento

Requer Xcode com Swift 6.0+; alvo mínimo macOS 14 em Apple Silicon.

```sh
swift test
zsh scripts/build-app.sh
python3 scripts/verify-release.py dist/Agent-Sentinel-1.0.7-macos-arm64.zip
```

`AGENT_SENTINEL_STAGING_DIR` escolhe uma pasta local para assinar e empacotar sem metadados de sincronização. `AGENT_SENTINEL_SIGNING_IDENTITY` escolhe uma identidade disponível; sem ela, usa assinatura ad hoc. O build não instala o serviço nem altera redes.

`AGENT_SENTINEL_EVENT_DIR` isola eventos em testes; `AGENT_SENTINEL_SKIP_SETUP=1` evita configuração automática nesses ensaios. Não usar estes modos para contornar permissões.

## Distribuição

Distribuição direta e gratuita, sem Mac App Store. Os produtos pagos do Polar foram arquivados e as novas avaliações desativadas; o serviço preserva compatibilidade com versões anteriores e anuncia atualizações. O apoio financeiro é opcional e não desbloqueia funcionalidades. Código-fonte público; uma licença de código aberto não é concedida implicitamente.

Antes de remover a app, remover as integrações em **Agentes** e o serviço em **Geral**, preservando configurações de terceiros.
