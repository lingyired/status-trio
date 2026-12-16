# Versão %VERSION% (Build %BUILD%)

## Novidades e melhorias

### Ícones e anéis

- Adicionada a porcentagem de pressão de memória, que pode ser usada como fonte de dados do marcador superior, do arco superior, do indicador inferior e de «Monitoramento do sistema → Exibição no anel».
- Os anéis de AirPods agora podem usar cores separadas para o fone esquerdo, o direito e o layout de arco único; a página de AirPods agora mostra avisos sobre permissão de Bluetooth e «Mostrar bateria de dispositivos Bluetooth».
- «Carregando» e «Conectado (não carregando)» agora têm cores de status separadas e configuráveis individualmente; as configurações existentes mantêm automaticamente a cor de carregamento anterior.

### Monitoramento do sistema e painel de status

- Os intervalos de atualização do monitoramento de hardware agora podem ser definidos por métrica: uso de CPU, uso de GPU, memória, rede, temperatura e E/S de disco. A lista de apps com uso elevado tem um intervalo próprio. O painel lê os valores mais recentes na cadência configurada enquanto os ícones continuam em tempo real; o antigo intervalo único é migrado automaticamente.
- A lista de consumo de energia dos apps na página de bateria foi melhorada: agora estima a energia usando CPU e GPU, tornando o cálculo mais preciso, e a janela de estatísticas agora é o último minuto.
- O ranking mantém os 10 apps principais, mostra 5 por padrão e pode ser expandido ou recolhido com o estado memorizado; com o monitoramento em segundo plano ativado, o intervalo de amostragem pode chegar a 5 segundos (a página continua atualizando a cada 5 segundos enquanto está aberta).
- As linhas de bateria dos dispositivos Bluetooth agora mostram um raio de carregamento ao lado da porcentagem (separadamente para AirPods esquerdo, direito e estojo).
- O diagrama de fluxo de energia agora mostra a complementação da bateria proporcionalmente em watts quando o adaptador não fornece energia suficiente e a bateria descarrega ao mesmo tempo; o rótulo «Potência do sistema» do painel de status passa a ser «Potência total».

## Correções

- A verificação automática de atualizações não mostra mais aviso nem rouba o foco quando outro app está em tela cheia (por exemplo, um jogo); a verificação é adiada e repetida uma vez ao sair da tela cheia. Verificações manuais não são afetadas.
- Corrigido o corte da primeira linha (número da versão) e a seta de rolagem no menu de contexto da barra de status no macOS 15; o menu agora é ancorado abaixo do item de status.
- Corrigido o modo de alto consumo limitado incorretamente ao macOS 26.4; agora é determinado por Apple Silicon e pela capacidade do `pmset`, com o comando correto no macOS 26 e anteriores.
- Com o sistema no mudo, o número do volume e o arco na parte superior do anel de hardware agora mostram 0 em vez da porcentagem anterior ao mudo.
- Corrigido o retorno da bateria dos AirPods para a do Mac ou o bloqueio no marcador de carregamento após cerca de 60 segundos quando AirPods é escolhido como fonte do arco superior.
- Corrigida a rolagem horizontal do trackpad no painel afetada pela «rolagem natural»; agora é fixa: à direita aumenta, à esquerda diminui.
- Corrigido o IP local do Wi-Fi sendo ocultado também sem permissão de localização; agora continua sendo exibido (Conectado · IP), e apenas o nome do Wi-Fi exige a permissão.
- Corrigidas as páginas de detalhes de hardware abrindo em branco e os dados de disco/memória esperando a próxima atualização; agora um cache dos últimos 5 minutos é restaurado e os dados de disco/memória aparecem imediatamente.
- Corrigido o seletor de cor dos anéis de AirPods não mostrando a cor efetiva atual.
- Corrigido um falso erro DS-R4 em Macs que nunca ativaram «Manter acordado com a tampa fechada»; o interruptor agora mostra o estado inicial correto e funciona no primeiro clique.
