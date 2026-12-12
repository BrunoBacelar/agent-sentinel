# Agent Sentinel 1.0.1

- Painel mais compacto, com os agentes numa sublista acessível ao clicar no estado do Mac.
- Correções nas áreas clicáveis e na apresentação dos cantos do painel.
- Estado da ligação ao hotspot visível no painel e recuperação das tentativas após um período de espera.
- A consulta da palavra-passe do hotspot deixa de bloquear os controlos e a atualização da proteção enquanto o macOS pede autorização.
- Uma tentativa cancelada ou desativada durante o pedido de autorização deixa de iniciar uma ligação posteriormente.
- Removida uma pausa automática que podia suspender a reconexão após uma notificação de repouso.
- Mantidos o ícone do Olho e os idiomas português, inglês e espanhol.

## Compatibilidade e limites

Para Macs com Apple Silicon. A distribuição é direta, sem notarização Apple; o macOS pode pedir autorização na instalação ou atualização. A atualização pode exigir nova confirmação das permissões de Localização e do serviço em segundo plano.

A continuidade com a tampa fechada foi ensaiada com alimentação externa e monitor externo. O funcionamento apenas com bateria e a reconexão ao hotspot em todas as condições de rede ainda não estão confirmados. As proteções de bateria, temperatura e duração máxima continuam a ter prioridade.

## Verificação

36 testes automáticos aprovados, verificação do arquivo público, assinatura local, carregamento dos três idiomas e teste isolado do serviço de proteção, sem alterar as definições do sistema.
