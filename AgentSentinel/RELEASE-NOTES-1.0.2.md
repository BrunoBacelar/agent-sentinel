# Agent Sentinel 1.0.2

Nova opção em Definições → Geral: **Impedir bloqueio automático durante o trabalho**.

- Mantém os ecrãs ativos e adia o bloqueio por inatividade e o protetor de ecrã enquanto existem agentes elegíveis a trabalhar.
- Quando o último agente termina, liberta a proteção adicional e o macOS retoma os tempos habituais.
- O bloqueio manual e o botão «Apagar ecrãs» continuam disponíveis. Apagar os ecrãs suspende esta proteção até os ecrãs voltarem a acordar.
- Respeita pausas e limites de bateria e temperatura, sem alterar as preferências globais do Mac.
- A opção começa desligada e está disponível em português, inglês e espanhol.

Verificação: 37 testes automáticos aprovados. Num ensaio de 13 minutos de trabalho contínuo lançado pelo Codex, foram registados mais de 14 minutos sem entradas, ultrapassando os tempos configurados de 5 minutos para o protetor de ecrã e 10 minutos para os ecrãs. Não houve eventos de bloqueio, protetor de ecrã ou repouso; serviço e proteções permaneceram ativos nas 79 amostras. Este resultado não impede bloqueio manual nem garante todas as configurações de macOS.

Para Macs com Apple Silicon e macOS 14 ou posterior. Distribuição direta, sem notarização Apple: o macOS pode exigir autorização para abrir a app ou voltar a autorizar o serviço em segundo plano e a Localização após a atualização.

Mantêm-se os limites conhecidos: tampa fechada ensaiada com monitor externo e carregador; funcionamento apenas em bateria e recuperação integral da Internet por hotspot ainda não confirmados em todas as condições.
