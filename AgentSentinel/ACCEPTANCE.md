# Qualificação física — Agent Sentinel 0.2.0

Esta lista destina-se ao proprietário no Mac de teste. Os ensaios de tampa fechada e hotspot ainda não foram executados. Não dependem de uma nova compra ou de publicação. A autorização do serviço é apresentada pelo próprio macOS.

## Preparar

- Confirmar instalação estável, assinatura adequada e que o macOS aceita o serviço sem contornar proteções.
- Usar tarefa de teste descartável; guardar o trabalho existente.
- Confirmar acesso à app para pausar/libertar proteção e alimentação disponível.
- Anotar o estado inicial de `pmset -g` e presença de outras ferramentas de energia.
- Confirmar que não há bloqueio global de outra ferramenta.

## Agentes

1. Abrir a app e verificar descoberta dos agentes instalados.
2. Confirmar presença dos novos hooks sem remoção dos anteriores.
3. Autorizar confiança no Codex por `/hooks`, quando solicitado.
4. Iniciar uma tarefa curta em cada agente e observar início/fim na app.
5. Provocar pedido de autorização; verificar margem de espera e retoma.
6. Executar duas sessões simultâneas e confirmar que terminar uma não liberta a outra.
7. Remover uma integração e verificar que os hooks alheios continuam presentes.

## Serviço e tampa

1. Ativar tampa fechada e autorizar nas Definições do Sistema.
2. Iniciar tarefa de teste e confirmar que o estado do serviço fica ativo.
3. Verificar aquisição de `SleepDisabled` apenas enquanto a tarefa está protegida.
4. Fechar a tampa por um intervalo curto e verificar, ao reabrir, que a tarefa continuou.
5. Repetir com bateria, sem monitor externo, no equipamento alvo.
6. Terminar a tarefa e confirmar que a definição global volta ao estado inicial.
7. Pausar a app e confirmar libertação.
8. Em ensaio controlado, terminar a app e verificar libertação por perda da ligação ou expiração em até 45 segundos mais o intervalo de watchdog.
9. Qualificar reinício/falha do serviço e recuperação pelo diário, sem interferência de outras ferramentas.
10. Remover o serviço pelo botão da app e confirmar remoção no macOS e ausência de proteção residual.

Não baixar a bateria real a valores críticos nem sobreaquecer deliberadamente o Mac; os caminhos de política são testados de forma controlada. Os testes reais adicionais precisam de instrumentação adequada.

## Hotspot

1. Selecionar rede principal e hotspot reais e disponíveis; guardar credenciais no Keychain.
2. Autorizar identificação de redes quando pedido.
3. Com tarefa de teste ativa, provocar perda da ligação principal num momento em que não prejudique trabalho real.
4. Confirmar tentativa e associação ao hotspot, sem ciclos contínuos.
5. Restaurar a rede principal e verificar regresso após estabilidade e intervalo mínimo.
6. Escolher manualmente uma terceira rede e verificar suspensão da automação.
7. Desativar a opção e confirmar que não são iniciadas novas mudanças.
8. Testar hotspot ausente, credencial errada, VPN e bloqueio do endpoint de conectividade.
9. Confirmar se o agente recupera a ligação ou precisa de intervenção; documentar por agente.

## Registar resultados

Guardar modelo do Mac, macOS, tipo de alimentação, assinatura/canal, versões dos agentes, resultado e limitações. Só anunciar qualificação de tampa fechada/hotspot nos cenários que tenham passado. Os testes automáticos de política não substituem estes resultados.
